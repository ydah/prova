# frozen_string_literal: true

require "json"

module Prova
  class BrowserServer
    attr_reader :started_endpoint

    def initialize(config)
      @config = config
      @path = File.join(config.artifacts_dir, "browser.json")
    end

    def endpoint
      File.open(@path) do |file|
        return if file.flock(File::LOCK_SH | File::LOCK_NB)

        record = JSON.parse(file.read)
        return unless record.is_a?(Hash) && record["endpoint"].is_a?(String)
        return unless record["browser"] == @config.browser.to_s && record["options"] == fingerprint

        record["endpoint"] if %r{\Aws://127\.0\.0\.1:\d+/\w+\z}.match?(record["endpoint"])
      end
    rescue Errno::ENOENT, JSON::ParserError
      nil
    end

    def start
      FileUtils.mkdir_p(@config.artifacts_dir)
      synchronize do
        File.open(@path, File::RDWR | File::CREAT | File::NOFOLLOW, 0o600) do |file|
          unless file.flock(File::LOCK_EX | File::LOCK_NB)
            return endpoint || raise(Error, "Run prova browser stop before changing browser options")
          end
          file.truncate(0)
          @started_endpoint = launch(file)
        end
      end
    end

    def stop
      return unless File.exist?(@path)

      synchronize do
        File.open(@path) do |file|
          File.unlink(@path)
          file.flock(File::LOCK_SH)
        end
      end
    rescue Errno::ENOENT
      nil
    end

    private

    def fingerprint = Digest::SHA256.hexdigest(JSON.generate(@config.launch_options))

    def synchronize
      File.open("#{@path}.lock", File::RDWR | File::CREAT | File::NOFOLLOW, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      end
    end

    def launch(file)
      script = File.expand_path("browser_server.js", __dir__)
      IO.pipe do |reader, writer|
        pid = Process.spawn("node", script, @config.browser.to_s, JSON.generate(@config.launch_options),
                            in: File::NULL, out: writer, err: File::NULL, 3 => file, pgroup: true)
        Process.detach(pid)
        writer.close
        response = reader.gets
        raise Error, "Playwright browser server failed to start" unless response

        info = JSON.parse(response)
        raise Error, info["error"] if info["error"]

        file.write(JSON.generate(pid: pid, browser: @config.browser, options: fingerprint, endpoint: info.fetch("endpoint")))
        info.fetch("endpoint")
      end
    rescue StandardError
      FileUtils.rm_f(@path)
      raise
    end
  end
end
