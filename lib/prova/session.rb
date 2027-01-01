# frozen_string_literal: true

require "playwright"
require "timeout"
require_relative "javascript_regex"
require_relative "matchers"

module Prova
  class Session
    # The client dismisses a dialog without a listener on the thread that reads from the browser.
    # That thread then waits forever for an answer that only it can read.
    Playwright::ChannelOwners::BrowserContext.prepend(Module.new do
      private def on_dialog(dialog)
        Thread.new do
          super
          Thread.current[:prova_handlers]&.each(&:wait)
        rescue Playwright::Error
          # The page closed the dialog first.
        ensure
          emit("prova_dialog", dialog)
        end
      end
    end)
    # The client runs the handlers of the page on other threads.
    Playwright::ChannelOwners::Page.prepend(Module.new do
      private def perform_event_emitter_callback(event, callback, args)
        super.tap do |future|
          next unless future.is_a?(Concurrent::Promises::Future)

          (Thread.current[:prova_handlers] ||= []) << future if event == "dialog"
          emit("prova_handler", future)
        end
      end
    end)

    # The last listener can go away after the client finds it and before another thread calls it.
    Playwright::EventEmitterProxy.prepend(Module.new do
      def emit(event, *args)
        super.tap { |heard| @impl.emit("prova_unheard", *args) if event == "dialog" && !heard }
      end
    end)

    HARNESS_PATH = "/__prova__/harness"
    ROOT = "#prova-root"
    RUNTIME_JS = File.read(File.expand_path("runtime.js", __dir__))
    # Console messages about a problem that affects every test. The second is from stimulus-loading.
    APP_WARNINGS = /\A(\[prova\] (?:Turbo dropped|The page did not load)|Failed to (register|autoload) controller: )/
    # innerHTML leaves out shadow roots.
    DOM_JS = <<~JS
      () => {
        const shadows = (tree) => [...tree.querySelectorAll("*")].flatMap(({ shadowRoot }) => (shadowRoot ? [shadowRoot, ...shadows(shadowRoot)] : []))
        const root = document.querySelector("#prova-root")
        return root ? root.getHTML({ shadowRoots: shadows(root) }) : document.documentElement.outerHTML
      }
    JS
    # Page and context methods whose effects outlive a reload.
    STICKY_METHODS = %i[
      add_init_script add_locator_handler clock default_navigation_timeout= default_timeout=
      extra_http_headers= geolocation= grant_permissions offline=
      route_from_har route_web_socket set_default_navigation_timeout set_default_timeout set_extra_http_headers set_geolocation
      set_offline set_storage_state storage_state=
    ].freeze
    VIEWPORT_METHODS = %i[set_viewport_size viewport_size=].freeze
    # The browser only puts off the rest of the resizes. Chromium and Firefox do not report this.
    HARMLESS = /\AResizeObserver loop /
    # Firefox and WebKit report requests that end because the page reloads or closes.
    INTERRUPTED = /NetworkError when attempting|due to access control checks|Load failed|aborted/
    # In seconds. An endless loop, or a dialog that opens during a navigation, can block a page for good.
    RESET_TIMEOUT = 10
    # For a page or browser that already failed to respond.
    CLOSE_TIMEOUT = 2
    BROWSER_CLOSE_TIMEOUT = 0.5
    LOADS_PER_CONTEXT = 100
    # The values of a new context. Without them, a browser follows the operating system.
    MEDIA = { colorScheme: "light", contrast: "no-preference", forcedColors: "none", reducedMotion: "no-preference" }.freeze

    Result = Struct.new(:js_errors, :server_errors, :artifacts, :notes, keyword_init: true) do
      def lines = [*notes, *artifacts].map { |line| "[prova] #{line}" }

      def failed?(config)
        server_errors.any? || (config.fail_on_js_errors && js_errors.any?)
      end

      # The location of the test takes the place of a line in Prova.
      def raise_if_failed!(js_error_class, location)
        return unless failed?(Prova.config)

        raise server_errors.first if server_errors.any?

        raise js_error_class, "JavaScript errors on the page:\n#{js_errors.uniq.join("\n")}", [location.join(":")]
      end
    end

    attr_reader :config, :server, :timings, :counts, :last_html

    def initialize(config)
      @config = config
      @timings = Hash.new(0.0)
      @counts = Hash.new(0)
      @page_errors = []
      @console = []
      @lock = Mutex.new
      @popups = 0
    end

    def start
      return self if @started

      unless Rails.application.middleware.include?(Middleware)
        raise Error, "Rails started without Prova. Remove `require: false` from Prova in the Gemfile, and run the tests with RAILS_ENV=test"
      end

      measure(:server_start) { @server = Server.new(Rails.application, host: config.server_host).start }
      # Rendering would use up a pending sign-in.
      warm_up = Thread.new { render_harness unless WardenSession.pending? }
      begin
        measure(:browser_launch) { launch_browser }
      ensure
        warm_up.join
      end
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

    def mount(html, navigate: false, layout: nil, contents: {})
      raise ArgumentError, "mount uses layout only with navigate: true" unless layout.nil? || navigate

      @mounted_early = true unless @testing
      @left_out = navigate ? [] : contents.select { |_name, content| content.match?(/<(?:script|link|style)\b/i) }.keys
      if navigate
        token = MountRegistry.register(html, layout: layout.nil? ? config.layout : layout, contents: contents)
        measure(:navigate) do
          page.goto("/__prova__/mounts/#{token}")
          settle
        end
      else
        measure(:mount) do
          ensure_on_harness
          MountRegistry.current = html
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

    # What a test adds to the options of the configuration. A browser only takes them for a new context.
    def context_options=(options)
      options = { **config.context_options, **options.to_h }
      return if options == context_options

      @context_options = options
      replace_context if @started
    rescue Playwright::Error
      stop
      raise
    end

    # Settings changed from here on are discarded after the test.
    def track_changes
      @testing = true
    end

    def begin_test(name, unit: nil, isolation: nil)
      raise Error, "Prova runs one test at a time in a process. Run parallel tests in processes instead of threads" if @test && @thread != Thread.current

      @thread = Thread.current
      @test_name = name
      @test = Object.new
      @layout_failed = false
      @left_out = []
      test_adapter&.then { |adapter| [adapter.enqueued_jobs, adapter.performed_jobs].each(&:clear) }
      if @mounted_early
        warn "[prova] A component mounted outside of a test, such as in before(:all), does not stay on the page. Mount it in each test"
        @mounted_early = false
      end
      start
      previous = @isolation
      @isolation = config.validate_isolation(isolation || config.isolation)
      # What this test left in an earlier run looks like a failure of this one.
      FileUtils.rm_rf(@artifact_dir = artifact_path(name, unit))
      replace_context if @context_stale && previous == :none && @isolation != :none
      isolate(unit, previous)
      @context.tracing.start_chunk(title: name) if tracing?
      @popups = 0
      @server.take_refusals
      track_changes
    end

    def finish_test(failed:)
      result = Result.new(js_errors: [], server_errors: [], artifacts: [], notes: [])
      return result unless @started

      Timeout.timeout(3 * RESET_TIMEOUT) { finish(result, failed) }
      result
    rescue Timeout::Error
      # A handler can block the thread that reads from the browser.
      warn "[prova] The browser did not respond after #{@test_name.inspect}. The next test connects again."
      collect_errors(result)
      stop(timeout: CLOSE_TIMEOUT)
      result
    rescue Playwright::TargetClosedError
      # Browser#connected? stays true after a remote browser exits.
      warn "[prova] The browser closed. The next test connects again."
      collect_errors(result)
      stop
      result
    ensure
      @testing = @finishing = @resetting = false
      @test = nil
      @lock.synchronize { @console.clear }
      MountRegistry.clear
    end

    def stop(timeout: RESET_TIMEOUT)
      steps = [-> { @context&.close }, -> { close_browser(@browser) }, -> { @execution&.stop }, -> { @server&.stop }]
      steps.each do |step|
        within(timeout, &step)
      rescue StandardError => e
        warn "[prova] #{e.message}"
      end
      @server = @source_map = @execution = @browser = @context = @page = nil
      @started = false
    end

    private

    def context_options = @context_options || config.context_options

    def finish(result, failed)
      # A dialog that the test did not answer blocks the page. More can open from here on.
      @finishing = true
      @dialogs.each { |dialog| release(dialog) }
      @dialogs = []
      close_page if @page&.closed?
      finish_handlers
      collect_errors(result)
      if @test && (failed || result.failed?(config))
        result.notes.concat(@server.take_refusals.first(3))
        waiting = test_adapter&.enqueued_jobs.to_a.map { |job| job[:job] }.uniq
        result.notes << "Jobs that did not run: #{waiting.join(", ")}. Call perform_enqueued_jobs to run them" if waiting.any?
        result.notes << "The last mount rendered nothing. A ViewComponent does so if render? returns false" if MountRegistry.current&.blank?
        if @left_out.any?
          result.notes << "The last mount left out the scripts or styles that the component gave to content_for " \
                          "(#{@left_out.map(&:inspect).join(", ")}). To add them to the layout, use navigate: true"
        end
        if @layout_failed
          result.notes << "Prova renders layouts/application without your controllers. If it needs a signed-in user or their helpers, " \
                          "run bin/rails generate prova:install --layout to create a layout for tests"
        end
        result.artifacts.concat(capture_failure(result.notes))
      end

      reset_page(result)
      collect_errors(result)
      stop_trace(result, failed: failed) if tracing? && @test
      if @context_stale && @isolation != :none
        measure(:isolate) { replace_context }
        collect_errors(result)
      end
    end

    # The default in the test environment. It keeps the jobs of earlier tests.
    def test_adapter
      return unless defined?(ActiveJob::Base)

      ActiveJob::Base.queue_adapter.then { |adapter| adapter if adapter.is_a?(ActiveJob::QueueAdapters::TestAdapter) }
    end

    def collect_errors(result)
      result.server_errors.concat(@server.take_errors)
      errors = name_sources(@lock.synchronize { @page_errors.slice!(0..) })
      result.js_errors.concat(errors.grep_v(Regexp.union(*config.ignore_js_errors)))
    end

    def name_sources(lines)
      # The maps stay for later failures, because a large one takes a while to read.
      @source_map ||= SourceMap.new(@server.base_url, Rails.application) if lines.any?
      lines.map { |line| @source_map.resolve(line) }
    end

    def reset_page(result)
      measure(:reset) do
        (@context.pages - [@page]).each(&:close)
        clear_page
        (@context.pages - [@page]).each(&:close)
        @context.clear_cookies
      end
      # Disconnect callbacks can issue requests before the test transaction rolls back.
      unless @server.wait_for_pending_requests
        result.server_errors << ServerError.new("Timed out waiting for pending requests")
      end
      @server.close_streams
    end

    # An event can arrive after the step that caused it.
    def flush_events
      within(config.settle_timeout / 1000.0) { @page&.evaluate("() => window.__prova__?.flush()") }
    rescue Playwright::Error
      # The reset deals with a page that navigates.
    rescue Timeout::Error
      # The reset also deals with a page that does not respond, but not with a browser that does not.
      within(RESET_TIMEOUT / 2.0) { @context.cookies }
    end

    # Timeout.timeout in finish_test can expire at the same time, and nested ones can then raise too late.
    def within(seconds, &block)
      thread = Thread.new(&block)
      thread.report_on_exception = false
      thread.join(seconds) ? thread.value : raise(Timeout::Error, "Timed out after #{seconds} seconds")
    end

    def clear_page
      # Storage on another origin is out of reach here.
      @context_stale = true if @page && !@page.url.start_with?(@server.base_url)
      hovered, opened, state = within(RESET_TIMEOUT) { @page&.evaluate(<<~JS) }
        async () => [document.documentElement.matches(":hover"), window.__prova__?.opened(), await window.__prova__?.reset()]
      JS
      # A window that is still opening would run in the next test. It closes with its context.
      @context_stale = true if opened.to_i > @popups
      if hovered && !%w[leaving leftovers].include?(state)
        # The next component would start with :hover. Waiting for the answer takes a frame.
        channel = @page.instance_variable_get(:@impl).instance_variable_get(:@channel)
        channel.async_send_message_to_server("mouseMove", { x: -1, y: -1 })
      end
      @resetting = true
      case state || ("changed" if @resized || @media_changed || @personal || @page&.workers&.any?)
      when "leaving" then close_page
      when "leftovers" then @context_stale = true
      when "changed" then @isolation == :none ? @context_stale = true : reload_page
      end
    rescue Timeout::Error
      warn "[prova] The page did not respond after #{@test_name.inspect}. The next test opens another."
      within(CLOSE_TIMEOUT) { close_page }
    rescue Playwright::Error
      # The navigation committed before the reset finished.
      close_page
    end

    # The reset takes away what the handlers of the test work with.
    def finish_handlers
      flush_events if @listeners.any? || @context_stale
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + (config.settle_timeout / 1000.0)
      wait = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline && sleep(0.005) }
      # A page can keep sending requests, so wait only for the handlers of the events so far.
      futures = @futures.dup
      nil while futures.any?(&:pending?) && wait.call
      @listeners.each { |target, event, handler| target.off(event, handler) unless target.is_a?(Playwright::Page) && target.closed? }
      @listeners = []
      nil while (@running.any? || @futures.any?(&:pending?)) && wait.call
      @futures.clear
      @answering.clear
      if @running.any?(&:first)
        warn "[prova] A handler is still running after #{@test_name.inspect}. The next test opens another page, without earlier listeners."
        @context_stale = true
      end
      @running.clear
    end

    # Much faster than opening a page in a new context.
    def reload_page
      return if @context_stale

      # Do not render the harness for the user of this test.
      @context.clear_cookies
      @page.viewport_size = config.viewport if @resized
      @page.emulate_media(media: "null", **MEDIA, **context_options.slice(*MEDIA.keys).compact) if @media_changed
      @resized = @media_changed = false
      @server.close_cable { load_harness(@page) }
    end

    # Chromium sometimes takes 10 seconds to close on a busy computer. The driver stops a browser at once
    # if it ends while the browser closes, so do not wait for that.
    def close_browser(browser)
      thread = Thread.new { browser&.close }
      thread.report_on_exception = false
      thread.join(BROWSER_CLOSE_TIMEOUT)
    end

    def close_page
      @page.close
      @page = nil
      @context_stale = true
    end

    # Load the layout and its helpers while the browser process starts.
    def render_harness
      # Devise defines the helpers of the layout with the routes.
      Rails.application.reload_routes_unless_loaded
      Rack::MockRequest.new(Rails.application).get("#{@server.base_url}#{HARNESS_PATH}")
    rescue Exception
      # The browser requests the same page next and reports the error.
    end

    def launch_browser
      endpoint = config.ws_endpoint || BrowserServer.new(config).endpoint
      if endpoint
        @browser = Playwright.connect_to_browser_server(endpoint, browser_type: config.browser.to_s).browser
      else
        check_driver_version
        @execution = Playwright.create(playwright_cli_executable_path: config.playwright_cli)
        @browser = @execution.playwright.public_send(config.browser).launch(**config.launch_options)
      end
    rescue StandardError => e
      hint = endpoint ? version_hint(e) : setup_hint(e)
      raise hint ? Error.new(hint) : e
    end

    # A client that is newer than the npm package fails later without a clear reason.
    def check_driver_version
      expected = Playwright::COMPATIBLE_PLAYWRIGHT_VERSION
      installed = JSON.parse(File.read(File.join(File.dirname(File.realpath(config.playwright_cli)), "package.json")))["version"].to_s
      return if installed.split(".").first(2) == expected.split(".").first(2)

      warn "[prova] The npm package playwright is #{installed}, but playwright-ruby-client expects #{expected}. " \
           "Run npm install --save-dev --save-exact playwright@#{expected}"
    rescue SystemCallError, JSON::ParserError
      # Starting the driver reports a missing file.
    end

    # Playwright answers with this status if the client has another version.
    def version_hint(error)
      return unless error.message.include?("Unexpected response code: 428")

      "The browser server runs another version of Playwright. Start it again with playwright@#{Playwright::COMPATIBLE_PLAYWRIGHT_VERSION}"
    end

    def setup_hint(error)
      if error.is_a?(Errno::ENOENT)
        "Cannot find #{config.playwright_cli}. Run npm install, or bin/rails generate prova:install if package.json does not list playwright"
      elsif error.message.include?("Executable doesn't exist") && !config.executable_path && !config.channel
        "The browser is not installed. Run npx playwright install #{config.browser}"
      elsif system("node", "--version", out: File::NULL, err: File::NULL).nil?
        "Playwright needs Node.js. Install it, and make sure that `node` is in the PATH"
      end
    end

    def open_context
      @context = @browser.new_context(baseURL: @server.base_url, viewport: config.viewport, **context_options)
      @context.add_init_script(script: RUNTIME_JS)
      @context.set_default_timeout(config.action_timeout)
      @context.tracing.start(screenshots: true, snapshots: true) if tracing?
      @context.on("weberror", lambda do |event|
        message = event.error.message
        record(@page_errors, describe_error(event.error)) unless message.match?(HARMLESS) || (@resetting && message.match?(INTERRUPTED))
      end)
      @context.on("console", lambda do |message|
        next if message.text.empty?

        # Stimulus logs errors with a format, which a browser puts before the values.
        record(@console, "[#{message.type}] #{message.text.sub(/\A%s(?:\s+%o)* /, "")}#{origin(message)}")
        # Firefox does not describe the error.
        text = message.text.lines.first.chomp.delete_suffix(" JSHandle@object")
        next if !text.match?(APP_WARNINGS) || (@warned ||= []).include?(text)

        @warned << text
        warn "[prova] #{text.delete_prefix("[prova] ")}"
      end)
      @context.on("prova_dialog", lambda do |dialog|
        @dialogs += [dialog]
        release(dialog) if @finishing
      end)
      @context.on("page", lambda do |page|
        @popups += 1 if @testing
        %w[websocket worker].each { |event| page.on(event, method(:watch_events)) }
        page.on("prova_handler", ->(future) { @futures << future })
        page.on("prova_unheard", method(:release))
        watch_handlers(page)
      end)
      watch_settings(@context)
      watch_handlers(@context)
      watch = lambda do |cdp|
        @context_stale = true if @testing
        watch_events(cdp)
      end
      @context.define_singleton_method(:new_cdp_session) { |page| super(page).tap(&watch) }
      @page = nil
      @listeners = []
      @dialogs = []
      @running = []
      @futures = []
      @answering = Hash.new(0).compare_by_identity
      @resized = @media_changed = false
      @loads = 0
      # A reset clears the cookies and storage that came with the context.
      @context_stale = context_options.key?(:storageState)
    end

    def replace_context
      @server.close_cable { @context.close }
      open_context
    end

    # keyboard and mouse return a new object for every call.
    def watch_held_inputs(page)
      watch = ->(input) { watch_settings(input, %i[down]) }
      %i[keyboard mouse].each do |name|
        page.define_singleton_method(name) { super().tap(&watch) }
      end
    end

    def watch_settings(target, names = STICKY_METHODS, mark: -> { @context_stale = true if @testing })
      names.select { |name| target.respond_to?(name) }.each do |name|
        target.define_singleton_method(name) do |*args, **options, &block|
          mark.call
          super(*args, **options, &block)
        end
      end
    end

    # Playwright only prints an error from a route handler and leaves the request open.
    def watch_handlers(target)
      # Playwright finds a route by an equal handler, and the handler of an event by its identity.
      reporting = Hash.new { |handlers, handler| handlers[handler] = report_errors(handler) }
      mark = -> { @context_stale = true if @testing }
      target.define_singleton_method(:route) do |url, handler, **options|
        mark.call
        super(url, reporting[handler], **options)
      end
      target.define_singleton_method(:unroute) do |url, handler: nil|
        super(url, handler: handler && reporting[handler])
      end
      watch_events(target, removable: true)
      exposing = method(:report_failures)
      %i[expose_function expose_binding].each do |name|
        target.define_singleton_method(name) do |function, handler|
          mark.call
          super(function, exposing.call(handler))
        end
      end
    end

    # An error in an event handler ends the thread that reads from the browser.
    def watch_events(target, removable: false)
      reporting = {}
      mark = -> { @context_stale = true if @testing }
      remember = lambda do |*listener|
        next mark.call unless removable && @isolation != :none

        @listeners += [listener] if @testing
      end
      reports = method(:report_errors)
      target.define_singleton_method(:on) do |event, handler|
        key = [event.to_s, handler.object_id]
        # The client ignores a handler that it already has, too.
        next self if reporting.key?(key)

        remember.call(self, event, handler)
        super(event, reporting[key] = reports.call(handler))
      end
      # The Ruby client keeps the listener after the first event, so a second dialog would stay open.
      target.define_singleton_method(:once) do |event, handler|
        pending = [handler]
        first = lambda do |*args|
          off(event, first)
          pending.shift&.call(*args)
        end
        on(event, first)
      end
      target.define_singleton_method(:off) { |event, handler| super(event, reporting.delete([event.to_s, handler.object_id]) || handler) }
      # The wait raises the error, so the test does not need a report.
      guarding = ->(value) { value.is_a?(Proc) ? report_failures(value, record: false) : value }
      target.methods.grep(/\A(expect_|wait_for_event\z)/).each do |name|
        target.define_singleton_method(name) do |*args, **options, &block|
          super(*args.map(&guarding), **options.transform_values(&guarding), &block)
        end
      end
    end

    def report_errors(handler)
      owner = handler_owner
      lambda do |*args|
        test = owner || @test
        @answering[args.first] += 1 if args.first.is_a?(Playwright::Dialog)
        run_handler(owner) { handler.call(*args) }
      rescue Playwright::TargetClosedError, Playwright::AlreadyDisposedError
        # The test ended first.
      rescue Exception => e # Failed expectations are not StandardErrors.
        # The reset can take away what the handler works with, and another handler can answer the dialog first.
        interrupted = e.is_a?(Playwright::Error) && (@resetting || (@answering[args.first] > 1 && e.message.include?("already handled")))
        @server&.record_error(e) if test && test.equal?(@test) && !interrupted
        # The thread that reads from the browser can run the handler, so it must not wait for an answer.
        Thread.new { release(args.first) }
      end
    end

    # A handler can start after the test that added it, but it does not belong to the next one.
    def handler_owner = (@test if @testing && @isolation != :none)

    def run_handler(owner)
      running = @running
      running << (call = [owner])
      yield
    ensure
      running.delete_if { |other| other.equal?(call) }
    end

    # The page waits for an answer to these.
    def release(subject)
      case subject
      when Playwright::Route then subject.abort
      when Playwright::Dialog then subject.dismiss
      end
    rescue Playwright::Error, RuntimeError
      # The handler had already answered.
    end

    # Playwright rejects the promise in the page, or the wait, for a StandardError. A test can want the former.
    def report_failures(handler, record: true)
      owner = handler_owner
      lambda do |*args|
        test = owner || @test
        run_handler(owner) { handler.call(*args) }
      rescue StandardError
        raise
      rescue Exception => e
        @server&.record_error(e) if record && test && test.equal?(@test)
        raise e.message
      end
    end

    def mark_resized
      # Firefox does not restore window.screen, and context options can set a size of their own.
      restorable = config.browser != :firefox && config.viewport && !context_options.keys.intersect?(%i[noViewport screen viewport])
      restorable ? @resized = true : @context_stale = true
    end

    def record(list, entry) = @lock.synchronize { list << entry }

    def describe_error(error)
      # The stack repeats the message.
      stack = error.stack.to_s.lines(chomp: true) - error.message.lines(chomp: true)
      [error.message, *stack.grep(/\A\s+at (?!.*web-inspector:)/).first(5)].join("\n")
    end

    def open_page
      page = @context.new_page
      @popups = 0
      watch_settings(page)
      watch_settings(page, VIEWPORT_METHODS, mark: -> { mark_resized if @testing })
      watch_settings(page, %i[emulate_media], mark: -> { @media_changed = true if @testing })
      watch_held_inputs(page)
      load_harness(page)
      page
    end

    def isolate(unit, previous)
      # A test with a page of its own does not share it with the next test either.
      changed = unit != @unit || %i[test context].include?(previous)
      @unit = unit
      return unless @page

      @lock.synchronize { @page_errors.clear } if changed || %i[test context].include?(@isolation)
      case @isolation
      when :context
        measure(:isolate) { replace_context }
      when :test, :file
        measure(:isolate) { load_harness(@page) } if changed || @isolation == :test
      end
    end

    def ensure_on_harness
      return if page.url == "#{server.base_url}#{HARNESS_PATH}"

      load_harness(page)
    end

    def load_harness(page)
      MountRegistry.current = nil
      # The layout can show the user of this test.
      @personal = @context.cookies.any? || WardenSession.pending?
      # Chromium takes longer to prepare each page for the first locator, until it starts another process.
      @loads += 1
      @context_stale = true if @loads >= LOADS_PER_CONTEXT && config.browser == :chromium
      response = page.goto(HARNESS_PATH)
      raise Error, "The app redirected to #{response.url} instead of showing #{HARNESS_PATH}" unless response.url.end_with?(HARNESS_PATH)
      return wait_for_size(page) if response.status < 400

      # Do not cause the error again after the test.
      @context_stale = true
      raise harness_error(response.status) if response.status >= 500

      raise Error, "The app answered #{response.status} for #{HARNESS_PATH}. If you set config.hosts, add #{server.host.inspect} for the test environment"
    rescue Playwright::Error => e
      raise Error, "Set config.force_ssl = false for the test environment. Prova serves the app over HTTP" if Rails.application.config.force_ssl
      # A navigation of the test can interrupt the reset, which opens another page then.
      raise if @resetting || !config.ws_endpoint

      raise Error, "#{e.message}\nIf the browser runs in another container, set PROVA_SERVER_HOST to the address of this one"
    end

    # Firefox gives a window its size a moment after it opens, or after the full screen. On a slow computer, a test can start first.
    def wait_for_size(page)
      return unless config.browser == :firefox && (size = page.viewport_size)

      50.times { page.evaluate("[innerWidth, innerHeight]") == size.values_at(:width, :height) ? break : sleep(0.01) }
    end

    def harness_error(status)
      error = @server.take_errors.last
      @layout_failed = config.layout == "application" && error.is_a?(ActionView::Template::Error) && error.cause.is_a?(NameError)
      return error || Error.new("The app answered #{status} for #{HARNESS_PATH}. See log/test.log") unless error.is_a?(ActionView::MissingTemplate)

      Error.new("The app has no #{[*error.prefixes, error.path].join("/")}. Run bin/rails generate prova:install --layout to create one " \
                "for tests. For a layout written in Phlex, set config.layout = -> { AppLayout } in config/initializers/prova.rb")
    end

    def tracing? = config.trace != :off

    def stop_trace(result, failed:)
      if config.trace == :on || failed || result.failed?(config)
        path = File.join(@artifact_dir, "trace.zip")
        FileUtils.mkdir_p(File.dirname(path))
      end
      @context.tracing.stop_chunk(path: path)
      result.artifacts << path if path
    rescue StandardError => e
      warn "[prova] Could not save trace: #{e.message}"
    end

    def capture_failure(notes)
      dir = @artifact_dir
      artifacts = save_console(dir, notes)
      return artifacts unless @page

      notes.concat(@page.evaluate("() => window.__prova__?.notes() ?? []"))
      FileUtils.mkdir_p(dir)
      shot = File.join(dir, "failure.png")
      dom = File.join(dir, "dom.html")
      @page.screenshot(path: shot)
      File.write(dom, @page.evaluate(DOM_JS))
      [shot, dom, *artifacts]
    rescue StandardError => e
      warn "[prova] Could not save failure artifacts: #{e.class}: #{e.message}"
      artifacts || []
    end

    # Lines and columns start at 0. Both are 0 for a file that did not load.
    def origin(message)
      url, line, column = message.location&.values_at("url", "line", "column")
      return unless url&.start_with?("http")

      line.zero? && column.zero? ? " (#{url})" : " (#{url}:#{line + 1}:#{column + 1})"
    end

    def save_console(dir, notes)
      lines = name_sources(@lock.synchronize { @console.dup })
      return [] if lines.empty?

      FileUtils.mkdir_p(dir)
      path = File.join(dir, "console.log")
      File.write(path, "#{lines.join("\n")}\n")
      # Such as a request that got a 404. The file has the rest.
      notes.concat(lines.filter_map { |line| line[/\A\[error\] (.+)/, 1] }.uniq.first(3).map { |line| "Console error: #{line}" })
      [path]
    end

    def artifact_path(name, unit)
      slug = name.to_s.gsub(/[^\p{Alnum}_-]+/, "_")[0, 60]
      path = File.join(config.artifacts_dir, "#{slug}-#{Digest::SHA256.hexdigest("#{unit} #{name}")[0, 10]}")
      # Tests in one file can have the same name, such as those of a shared group.
      count = (@artifact_counts ||= Hash.new(0))[path] += 1
      count == 1 ? path : "#{path}-#{count}"
    end

    def warn_unsettled(reason)
      if reason == "window.Stimulus"
        warn "[prova] Cannot check controller connections without window.Stimulus" unless @warned_stimulus
        @warned_stimulus = true
      elsif reason&.start_with?("frame:")
        id, src = reason.delete_prefix("frame:").split(" ", 2)
        warn "[prova] Turbo Frame #{id.inspect} did not load #{src}"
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
