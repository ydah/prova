# frozen_string_literal: true

require_relative "prova/version"
require "securerandom"
require "fileutils"
require "digest"
require "playwright"
require "rails"

module Prova
  class Error < StandardError; end
  class JavaScriptError < Error; end
  class ServerError < Error; end
end

require_relative "prova/configuration"
require_relative "prova/browser_server"
require_relative "prova/server"
require_relative "prova/harness"
require_relative "prova/renderer"
require_relative "prova/session"
require_relative "prova/screenshot"
require_relative "prova/dsl"
require_relative "prova/matchers"
require_relative "prova/railtie"

module Prova
  class << self
    def config = (@config ||= Configuration.new)

    def configure = yield(config)

    def session
      if @session.nil? || @session_pid != Process.pid
        @session_pid = Process.pid
        @session = Session.new(config)
        at_exit { Prova.shutdown }
      end
      @session
    end

    def shutdown
      return unless @session && @session_pid == Process.pid

      session = @session
      @session = nil
      report(session) if ENV["PROVA_STATS"]
      session.stop
    end

    private

    def report(session)
      lines = session.timings.map do |key, seconds|
        count = session.counts[key]
        format("  %-15s %8.1f ms  (%d calls, average %.1f ms)", key, seconds * 1000, count, seconds * 1000 / count)
      end
      warn "\n[prova] Timings\n#{lines.join("\n")}"
    end
  end
end
