# frozen_string_literal: true

module Prova
  class Configuration
    BROWSERS = %i[chromium firefox webkit].freeze
    TRACES = %i[off on retain_on_failure].freeze
    ISOLATIONS = %i[none file test context].freeze

    attr_accessor :headless, :channel, :executable_path, :playwright_cli,
                  :ws_endpoint, :viewport, :layout, :parent_controller, :render_controller,
                  :expect_timeout, :action_timeout, :settle_timeout, :fail_on_js_errors,
                  :artifacts_dir, :launch_args, :context_options, :axe_path
    attr_reader :isolation, :browser, :trace

    def initialize
      self.browser = ENV.fetch("PROVA_BROWSER", "chromium")
      @headless = ENV["HEADED"] != "1"
      @channel = ENV["PROVA_CHANNEL"]
      @executable_path = ENV["PROVA_EXECUTABLE_PATH"]
      @playwright_cli = ENV.fetch("PLAYWRIGHT_CLI", "./node_modules/.bin/playwright")
      @ws_endpoint = ENV["PROVA_WS_ENDPOINT"]
      @viewport = { width: 1280, height: 720 }
      @layout = "application"
      @parent_controller = "ActionController::Base"
      @render_controller = "ApplicationController"
      self.isolation = ENV.fetch("PROVA_ISOLATION", "file")
      @expect_timeout = 5_000
      @action_timeout = 5_000
      @settle_timeout = 2_000
      @fail_on_js_errors = true
      @artifacts_dir = "tmp/prova"
      self.trace = ENV.fetch("PROVA_TRACE", "off")
      @launch_args = []
      @context_options = {}
      @axe_path = "node_modules/axe-core/axe.min.js"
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
      # Playwright compares two frames before each click. In Chromium, a shorter interval lets it click a moving element.
      options[:firefoxUserPrefs] = { "layout.frame_rate" => 240 } if browser == :firefox
      options[:channel] = channel if channel
      options[:executablePath] = executable_path if executable_path
      options
    end

    private

    def validate(name, value, choices)
      key = value.to_s.to_sym
      return key if choices.include?(key)

      raise ArgumentError, "invalid #{name} #{value.inspect}, expected one of #{choices.inspect}"
    end
  end
end
