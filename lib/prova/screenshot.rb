# frozen_string_literal: true

require "active_support/core_ext/file/atomic"
require "chunky_png"

module Prova
  class Screenshot
    CAPTURE = { animations: "disabled", caret: "hide", scale: "css" }.freeze
    CHANGED = ChunkyPNG::Color.rgb(255, 0, 0)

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

      update = ENV["PROVA_UPDATE_SCREENSHOTS"] == "1"
      if update || !File.exist?(@path)
        FileUtils.mkdir_p(File.dirname(@path))
        File.atomic_write(@path) { |file| file.write(image) }
        @failure_message = "Created #{@path}. Review the baseline and rerun the test."
        return update
      end

      baseline = File.binread(@path)
      return true if image == baseline

      difference, diff = compare(ChunkyPNG::Image.from_blob(baseline), ChunkyPNG::Image.from_blob(image))
      return true unless difference

      @differs = true
      actual = File.join(Prova.config.artifacts_dir, File.expand_path(@path).delete_prefix(Dir.pwd))
      FileUtils.mkdir_p(File.dirname(actual))
      File.binwrite(actual, image)
      @failure_message = "Screenshot differs from #{@path} (#{difference}). Actual image saved to #{actual}"
      if diff
        diff_path = actual.delete_suffix(".png") + "-diff.png"
        diff.save(diff_path)
        @failure_message += ". Changed pixels are red in #{diff_path}"
      end
      false
    end

    private

    # Returns a description of the difference and an image that marks it, or nil if the images match.
    def compare(baseline, image)
      sizes = [baseline, image].map { |png| "#{png.width}x#{png.height}" }
      return ["size changed from #{sizes.join(' to ')}"] if sizes.uniq.length > 1

      changed = 0
      pixels = baseline.pixels.zip(image.pixels).map do |before, after|
        next ChunkyPNG::Color.fade(before, 64) if before == after

        changed += 1
        CHANGED
      end
      return if changed <= @max_diff_pixels

      ["#{changed} pixels changed", ChunkyPNG::Image.new(baseline.width, baseline.height, pixels)]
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
