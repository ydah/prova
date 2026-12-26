# frozen_string_literal: true

require "active_support/core_ext/file/atomic"

module Prova
  class Screenshot
    CAPTURE = { animations: "disabled", caret: "hide", scale: "css" }.freeze
    # The browser reads and writes a PNG much faster than Ruby. A Content Security Policy does not apply to this.
    COMPARE_JS = <<~JS
      async ([images, limit]) => {
        const [before, after] = await Promise.all(images.map(async (base64) => {
          const bytes = Uint8Array.from(atob(base64), (char) => char.charCodeAt(0));
          const bitmap = await createImageBitmap(new Blob([bytes], { type: "image/png" }));
          const canvas = Object.assign(document.createElement("canvas"), { width: bitmap.width, height: bitmap.height });
          const context = canvas.getContext("2d", { willReadFrequently: true });
          context.drawImage(bitmap, 0, 0);
          return { canvas, context, data: context.getImageData(0, 0, canvas.width, canvas.height), size: `${canvas.width}x${canvas.height}` };
        }));
        if (before.size !== after.size) return [`size changed from ${before.size} to ${after.size}`];
        const [pixels, others] = [before, after].map(({ data }) => new Uint32Array(data.data.buffer));
        let changed = 0;
        for (let i = 0; i < pixels.length; i++) {
          const same = pixels[i] === others[i];
          if (!same) changed += 1;
          // The bytes are alpha, blue, green and red. Fade what did not change.
          pixels[i] = same ? (pixels[i] & 0xffffff) | (64 << 24) : 0xff0000ff;
        }
        if (changed <= limit) return null;
        before.context.putImageData(before.data, 0, 0);
        return [`${changed} pixels changed`, before.canvas.toDataURL("image/png").split(",")[1]];
      }
    JS

    attr_reader :failure_message

    # Other options, such as mask and style, go to Playwright's screenshot method.
    def initialize(name, file, timeout, max_diff_pixels: 0, **capture)
      unless /\A[\p{Alnum}_-]+\z/.match?(name)
        raise ArgumentError, "Use only letters, digits, - and _ in the name of a screenshot: #{name.inspect}"
      end

      @name = name
      filename = "#{File.basename(file, '.rb')}-#{name}-#{Prova.config.browser}-#{Gem::Platform.local.os}.png"
      @path = File.join(File.dirname(file), "__screenshots__", filename)
      @timeout = timeout
      @max_diff_pixels = max_diff_pixels
      @capture = CAPTURE.merge(capture)
    end

    def description = "match screenshot #{@name.inspect}"
    def failure_message_when_negated = @failure_message || "Expected the screenshot not to match #{@path}"

    # A new baseline or an unstable image is not a difference.
    def does_not_match?(locator) = !matches?(locator) && @differs

    def matches?(locator)
      image = stable_image(locator)
      unless image
        @failure_message = "Screenshot did not stabilize within #{@timeout}ms"
        return false
      end

      actual = File.join(Prova.config.artifacts_dir, File.expand_path(@path).delete_prefix(Dir.pwd))
      update = ENV["PROVA_UPDATE_SCREENSHOTS"] == "1"
      if update || !File.exist?(@path)
        FileUtils.mkdir_p(File.dirname(@path))
        File.atomic_write(@path) { |file| file.write(image) }
        return true if update

        save(actual, image)
        @failure_message = "Created #{@path}. Review the baseline and rerun the test. A copy is in #{actual}"
        return false
      end

      baseline = File.binread(@path)
      return true if image == baseline

      # A description of the difference and an image that marks it, or nil if the images match.
      page = locator.respond_to?(:page) ? locator.page : locator
      difference, diff = page.evaluate(COMPARE_JS, arg: [[baseline, image].map { |png| [png].pack("m0") }, @max_diff_pixels])
      return true unless difference

      @differs = true
      save(actual, image)
      @failure_message = "Screenshot differs from #{@path} (#{difference}). Actual image saved to #{actual}"
      if diff
        diff_path = actual.delete_suffix(".png") + "-diff.png"
        save(diff_path, diff.unpack1("m0"))
        @failure_message += ". Changed pixels are red in #{diff_path}"
      end
      false
    end

    private

    def save(path, image)
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, image)
    end

    def stable_image(locator)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) + @timeout
      previous = nil
      loop do
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
        return if remaining <= 0

        current = locator.screenshot(**@capture, timeout: remaining)
        return current if previous == current

        previous = current
      end
    end
  end
end
