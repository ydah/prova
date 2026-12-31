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

    # An image looks stable before it loads. Load a lazy one now, unless a screenshot of the page leaves it out.
    LOADING_JS = <<~JS
      (el, fullPage) => {
        const within = (node) => [node, ...node.querySelectorAll("*")].flatMap((child) => [child, ...(child.shadowRoot ? within(child.shadowRoot) : [])]);
        return within(el ?? document).filter((img) => {
          if (img.localName !== "img" || img.complete) return false;
          const { top, bottom } = img.getBoundingClientRect();
          if (el || fullPage || (top < innerHeight && bottom > 0)) img.loading = "eager";
          return img.loading !== "lazy";
        }).length > 0;
      }
    JS

    # In milliseconds. A chart moves so little before it stops that images look the same. Other animations never end.
    ANIMATION = 500

    attr_reader :failure_message

    # Other options, such as mask and style, go to Playwright's screenshot method.
    def initialize(name, file, timeout, max_diff_pixels: 0, **capture)
      unless /\A[\p{Alnum}_-]+\z/.match?(name)
        raise ArgumentError, "Use only letters, digits, - and _ in the name of a screenshot: #{name.inspect}"
      end

      @name = name
      filename = "#{File.basename(file, '.rb')}-#{name}-#{Prova.config.browser}-#{Gem::Platform.local.os}.png"
      @path = File.join(File.dirname(file), "__screenshots__", filename)
      @timeout = Configuration.milliseconds(timeout)
      @max_diff_pixels = max_diff_pixels
      @capture = CAPTURE.merge(capture)
    end

    def description = "match screenshot #{@name.inspect}"
    def failure_message_when_negated = @failure_message || "Expected the screenshot not to match #{@path}"

    # A new baseline or an unstable image is not a difference.
    def does_not_match?(locator) = !matches?(locator) && @differs

    def matches?(locator)
      FileUtils.rm_f([artifact, diff_artifact])
      update = %w[1 true].include?(ENV["PROVA_UPDATE_SCREENSHOTS"])
      baseline = File.binread(@path) if !update && File.exist?(@path)
      stable, image, previous = capture(locator, baseline)
      unless stable
        @failure_message = "Screenshot did not stabilize within #{@timeout}ms"
        if previous
          difference, diff = compare(locator, previous, image, 0)
          @failure_message += " (#{difference} between the last two images). #{save_images(image, diff)}"
        end
        return false
      end

      unless baseline
        save(@path, image)
        return true if update

        save(artifact, image)
        @failure_message = "Created #{@path}. Review the baseline and rerun the test. A copy is in #{artifact}"
        return false
      end
      return true if image == baseline

      difference, diff = compare(locator, baseline, image, @max_diff_pixels)
      return true unless difference

      @differs = true
      @failure_message = "Screenshot differs from #{@path} (#{difference}). #{save_images(image, diff)}"
      false
    end

    private

    def artifact = File.join(Prova.config.artifacts_dir, File.expand_path(@path).delete_prefix(Dir.pwd))

    def diff_artifact = "#{artifact.delete_suffix(".png")}-diff.png"

    def save(path, image)
      FileUtils.mkdir_p(File.dirname(path))
      File.atomic_write(path) { |file| file.write(image) }
    end

    # Returns where the images are.
    def save_images(image, diff)
      save(artifact, image)
      return "Actual image saved to #{artifact}" unless diff

      save(diff_artifact, diff.unpack1("m0"))
      "Actual image saved to #{artifact}. Changed pixels are red in #{diff_artifact}"
    end

    # Returns a description of the difference and an image that marks it, or nil if the images match.
    def compare(locator, before, after, limit)
      page = locator.respond_to?(:page) ? locator.page : locator
      page.evaluate(COMPARE_JS, arg: [[before, after].map { |png| [png].pack("m0") }, limit])
    end

    def loading?(locator)
      return locator.evaluate(LOADING_JS) if locator.respond_to?(:page)

      locator.evaluate("(fullPage) => (#{LOADING_JS})(null, fullPage)", arg: !!@capture[:fullPage])
    end

    def animating?(locator)
      page = locator.respond_to?(:page) ? locator.page : locator
      page.evaluate("() => !!window.__prova__?.animating()")
    end

    # Returns whether the image is the baseline or stopped changing, and the last two images.
    def capture(locator, baseline)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) + @timeout
      image = previous = loaded = calm = same_until = nil
      loop do
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
        return [image && image == previous, image, previous] if remaining <= 0

        current = locator.screenshot(**@capture, timeout: remaining)
        return [true, current] if current == baseline || (current == image && loaded && (calm || remaining <= same_until))

        # Ask before the next image, because loading or an animation can end right after this one.
        loaded ||= !loading?(locator)
        calm = !animating?(locator)
        same_until = remaining - ANIMATION if current != image
        previous = image
        image = current
      end
    rescue Playwright::TimeoutError
      raise unless image

      [image == previous, image, previous]
    end
  end
end
