# frozen_string_literal: true

module Prova
  class Configuration
    BROWSERS = %i[chromium firefox webkit].freeze
    TRACES = %i[off on retain_on_failure].freeze
    ISOLATIONS = %i[none file test context].freeze

    attr_accessor :headless, :channel, :executable_path, :playwright_cli,
                  :ws_endpoint, :server_host, :viewport, :layout, :parent_controller, :render_controller,
                  :fail_on_js_errors, :ignore_js_errors,
                  :artifacts_dir, :launch_args, :context_options, :axe_path
    attr_reader :isolation, :browser, :trace, :expect_timeout, :action_timeout, :settle_timeout

    # Takes 5.seconds, which Rails apps use, as well as milliseconds.
    def self.milliseconds(time) = defined?(ActiveSupport::Duration) && time.is_a?(ActiveSupport::Duration) ? time.in_milliseconds.round : time

    def initialize
      self.browser = env("PROVA_BROWSER") || "chromium"
      @headless = !%w[1 true].include?(ENV["HEADED"])
      @channel = env("PROVA_CHANNEL")
      @executable_path = env("PROVA_EXECUTABLE_PATH")
      @playwright_cli = env("PLAYWRIGHT_CLI") || "./node_modules/.bin/playwright"
      @ws_endpoint = env("PROVA_WS_ENDPOINT")
      @server_host = env("PROVA_SERVER_HOST") || "127.0.0.1"
      @viewport = { width: 1280, height: 720 }
      @layout = "application"
      @parent_controller = "ActionController::Base"
      @render_controller = "ApplicationController"
      self.isolation = env("PROVA_ISOLATION") || "file"
      @expect_timeout = 5_000
      @action_timeout = 5_000
      @settle_timeout = 2_000
      @fail_on_js_errors = true
      @ignore_js_errors = []
      @artifacts_dir = "tmp/prova"
      self.trace = env("PROVA_TRACE") || "off"
      @launch_args = []
      @context_options = {}
      @axe_path = "node_modules/axe-core/axe.min.js"
    end

    def expect_timeout=(time)
      @expect_timeout = self.class.milliseconds(time)
    end

    def action_timeout=(time)
      @action_timeout = self.class.milliseconds(time)
    end

    def settle_timeout=(time)
      @settle_timeout = self.class.milliseconds(time)
    end

    def browser=(value)
      @browser = validate(:browser, value, BROWSERS)
    end

    def trace=(value)
      @trace = validate(:trace, value, TRACES)
    end

    def isolation=(value)
      @isolation = validate_isolation(value)
    end

    def validate_isolation(value)
      validate(:isolation, value, ISOLATIONS)
    end

    def launch_options
      options = { headless: headless, args: launch_args }
      options[:channel] = channel if channel
      options[:executablePath] = executable_path if executable_path
      options
    end

    private

    # CI passes an empty string for a variable that is not set.
    def env(name) = ENV[name].presence

    def validate(name, value, choices)
      key = value.to_s.to_sym
      return key if choices.include?(key)

      raise ArgumentError, "invalid #{name} #{value.inspect}, expected one of #{choices.inspect}"
    end
  end
end
