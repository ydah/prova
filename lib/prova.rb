# frozen_string_literal: true

require_relative "prova/version"
require "securerandom"
require "fileutils"
require "digest"
require "rails"

module Prova
  class Error < StandardError; end
  class JavaScriptError < Error; end
  class ServerError < Error; end

  # Bundler requires Prova for every test run. Load Playwright and Puma only for browser tests.
  autoload :Accessibility, "prova/accessibility"
  autoload :BrowserServer, "prova/browser_server"
  autoload :CapybaraHint, "prova/capybara_hint"
  autoload :Cookies, "prova/cookies"
  autoload :Matchers, "prova/matchers"
  autoload :Renderer, "prova/renderer"
  autoload :Screenshot, "prova/screenshot"
  autoload :Server, "prova/server"
  autoload :Session, "prova/session"
  autoload :SourceMap, "prova/source_map"
  autoload :ViewComponentRenderer, "prova/view_component_renderer"
  autoload :WardenSession, "prova/warden_session"
end

require_relative "prova/configuration"
require_relative "prova/harness"
require_relative "prova/dsl"
require_relative "prova/railtie"

module Prova
  class << self
    def config = (@config ||= Configuration.new)

    def configure = yield(config)

    def session
      if @session.nil? || @session_pid != Process.pid
        # On macOS the child reuses a file descriptor of the parent's server, and collecting that server closes it.
        (@inherited ||= []) << @session if @session
        @session_pid = Process.pid
        @session = Session.new(config)
        at_exit { Prova.shutdown }
      end
      @session
    end

    def record_server_error(error) = @session&.server&.record_error(error)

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
