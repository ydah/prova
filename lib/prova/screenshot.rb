# frozen_string_literal: true

require "active_support/core_ext/file/atomic"

module Prova
  class Screenshot
    attr_reader :failure_message

    def initialize(name, file, timeout)
      raise ArgumentError, "Use a screenshot name without path separators" unless /\A[\p{Alnum}_-]+\z/.match?(name)

      filename = "#{File.basename(file, '.rb')}-#{name}-#{Prova.config.browser}-#{Gem::Platform.local.os}.png"
      @path = File.join(File.dirname(file), "__screenshots__", filename)
      @timeout = timeout
    end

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

      require "chunky_png"
      return true if ChunkyPNG::Image.from_blob(image) == ChunkyPNG::Image.from_blob(baseline)

      actual = File.join(Prova.config.artifacts_dir, File.basename(@path))
      FileUtils.mkdir_p(File.dirname(actual))
      File.binwrite(actual, image)
      @failure_message = "Screenshot differs from #{@path}. Actual image saved to #{actual}"
      false
    end

    private

    def stable_image(locator)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) + @timeout
      previous = nil
      loop do
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
        return if remaining <= 0

        current = locator.screenshot(animations: "disabled", caret: "hide", scale: "css", timeout: remaining)
        return current if previous == current

        previous = current
      end
    end
  end
end
