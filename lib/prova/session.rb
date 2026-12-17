# frozen_string_literal: true

module Prova
  class Session
    HARNESS_PATH = "/__prova__/harness"
    ROOT = "#prova-root"
    RUNTIME_JS = File.read(File.expand_path("runtime.js", __dir__))

    Result = Struct.new(:js_errors, :server_errors, :artifacts, keyword_init: true) do
      def failed?(config)
        server_errors.any? || (config.fail_on_js_errors && js_errors.any?)
      end

      def raise_if_failed!(js_error_class)
        return unless failed?(Prova.config)

        raise server_errors.first if server_errors.any?

        raise js_error_class, "ページで JavaScript エラーが発生しました:\n#{js_errors.join("\n")}"
      end
    end

    attr_reader :config, :server, :timings, :counts, :last_html

    def initialize(config)
      @config = config
      @timings = Hash.new(0.0)
      @counts = Hash.new(0)
      @page_errors = []
      @lock = Mutex.new
    end

    def start
      return self if @started

      measure(:server_start) { @server = Server.new(Rails.application).start }
      measure(:browser_launch) { launch_browser }
      measure(:context_open) { open_context }
      @started = true
      self
    rescue StandardError
      stop
      raise
    end

    def page
      start
      @page ||= measure(:harness_load) { open_page }
    end

    def mount(html, navigate: false, layout: nil)
      @last_html = html
      if navigate
        token = MountRegistry.register(html, layout: layout.nil? ? config.layout : layout)
        measure(:navigate) do
          page.goto("/__prova__/mounts/#{token}")
          settle
        end
      else
        measure(:mount) do
          ensure_on_harness
          warn_unsettled page.evaluate(
            "([html, timeout]) => window.__prova__.mount(html, { timeout })",
            arg: [html, config.settle_timeout]
          )
        end
      end
      page.locator(ROOT)
    end

    def settle
      warn_unsettled page.evaluate("(timeout) => window.__prova__.settle(timeout)", arg: config.settle_timeout)
    end

    def render_stream(html)
      warn_unsettled page.evaluate(
        "([html, timeout]) => window.__prova__.renderStream(html, timeout)",
        arg: [html, config.settle_timeout]
      )
    end

    def begin_test(name, unit: nil, isolation: nil)
      @test_name = name
      start
      isolate(unit, config.validate_isolation(isolation || config.isolation))
      @context.tracing.start_chunk(title: name) if tracing?
    end

    def finish_test(failed:)
      result = Result.new(js_errors: [], server_errors: [], artifacts: [])
      return result unless @started

      @page = nil if @page&.closed?
      collect_errors(result)
      result.artifacts.concat(capture_failure(@test_name)) if failed || result.failed?(config)

      reset_page(result)
      collect_errors(result)
      stop_trace(result, failed: failed) if tracing?
      result
    ensure
      MountRegistry.clear
    end

    def stop
      steps = [-> { @context&.close }, -> { @browser&.close }, -> { @execution&.stop }, -> { @server&.stop }]
      steps.each do |step|
        step.call
      rescue StandardError => e
        warn "[prova] #{e.message}"
      end
      @server = @execution = @browser = @context = @page = nil
      @started = false
    end

    private

    def collect_errors(result)
      result.server_errors.concat(@server.take_errors)
      result.js_errors.concat(@lock.synchronize { @page_errors.slice!(0..) })
    end

    def reset_page(result)
      measure(:reset) do
        @page&.evaluate("() => window.__prova__?.reset()")
        @context.clear_cookies
      end
      # Disconnect callbacks can issue requests before the test transaction rolls back.
      unless @server.wait_for_pending_requests
        result.server_errors << ServerError.new("Timed out waiting for pending requests")
      end
    end

    def launch_browser
      endpoint = config.ws_endpoint || BrowserServer.new(config).endpoint
      if endpoint
        @browser = Playwright.connect_to_browser_server(endpoint, browser_type: config.browser.to_s).browser
      else
        @execution = Playwright.create(playwright_cli_executable_path: config.playwright_cli)
        @browser = @execution.playwright.public_send(config.browser).launch(**config.launch_options)
      end
    end

    def open_context
      @context = @browser.new_context(baseURL: @server.base_url, viewport: config.viewport)
      @context.add_init_script(script: RUNTIME_JS)
      @context.set_default_timeout(config.action_timeout)
      @context.tracing.start(screenshots: true, snapshots: true) if tracing?
      @page = nil
    end

    def open_page
      page = @context.new_page
      page.on("pageerror", ->(error) { @lock.synchronize { @page_errors << error.message.to_s } })
      page.goto(HARNESS_PATH)
      page
    end

    def isolate(unit, isolation)
      changed = unit != @unit
      @unit = unit
      return unless @page

      case isolation
      when :context
        measure(:isolate) do
          @context.close
          open_context
        end
      when :test, :file
        measure(:isolate) { @page.goto(HARNESS_PATH) } if changed || isolation == :test
      end
    end

    def ensure_on_harness
      return if page.url == "#{server.base_url}#{HARNESS_PATH}"

      page.goto(HARNESS_PATH)
    end

    def tracing? = config.trace != :off

    def stop_trace(result, failed:)
      if config.trace == :on || failed || result.failed?(config)
        path = File.join(artifact_dir(@test_name), "trace.zip")
        FileUtils.mkdir_p(File.dirname(path))
      end
      @context.tracing.stop_chunk(path: path)
      result.artifacts << path if path
    rescue StandardError => e
      warn "[prova] Could not save trace: #{e.message}"
    end

    def capture_failure(name)
      return [] unless @page

      dir = artifact_dir(name)
      FileUtils.mkdir_p(dir)
      shot = File.join(dir, "failure.png")
      dom = File.join(dir, "dom.html")
      @page.screenshot(path: shot)
      File.write(dom, @page.evaluate("() => document.querySelector('#prova-root')?.innerHTML ?? document.documentElement.outerHTML"))
      [shot, dom]
    rescue StandardError => e
      warn "[prova] 失敗時の記録を保存できませんでした: #{e.class}: #{e.message}"
      []
    end

    def artifact_dir(name)
      slug = name.to_s.gsub(/[^\p{Alnum}_-]+/, "_")[0, 60]
      File.join(config.artifacts_dir, "#{slug}-#{Digest::SHA256.hexdigest(name)[0, 10]}")
    end

    def warn_unsettled(reason)
      if reason == "window.Stimulus"
        warn "[prova] Cannot check controller connections without window.Stimulus"
      elsif reason
        warn "[prova] Timed out after #{config.settle_timeout}ms waiting for #{reason}"
      end
    end

    def measure(key)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      yield
    ensure
      @timings[key] += Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      @counts[key] += 1
    end
  end
end
