# frozen_string_literal: true

require "rails_helper"
require "tmpdir"

RSpec.describe Prova::Session do
  include Warden::Test::Helpers

  before(:all) do
    @browser_dir = Dir.mktmpdir
    config = Prova::Configuration.new.tap { |c| c.artifacts_dir = @browser_dir }
    @browser_server = Prova::BrowserServer.new(config)
    @endpoint = @browser_server.start
  end

  after(:all) do
    @browser_server.stop
    FileUtils.rm_rf(@browser_dir)
  end

  let(:config) do
    Prova::Configuration.new.tap do |config|
      config.ws_endpoint = @endpoint
      # The names of the tests here repeat, also in other processes.
      config.artifacts_dir = @browser_dir
    end
  end
  let(:session) { described_class.new(config) }

  after { session.stop }

  def run_test(name = "test", unit: "file", failed: false, **options)
    session.begin_test(name, unit: unit, **options)
    yield session.page
    session.finish_test(failed: failed)
  end

  {
    "viewport" => [->(page) { page.viewport_size = { width: 300, height: 300 } }, "innerWidth", 1280],
    "media" => [->(page) { page.emulate_media(colorScheme: "dark") }, "matchMedia('(prefers-color-scheme: dark)').matches", false],
    "routes" => [->(page) { page.route("**/up", ->(route, _) { route.fulfill(body: "fake") }) },
                 "fetch('/up').then(response => response.text()).then(text => text === 'fake')", false],
    "init scripts" => [->(page) { page.context.add_init_script(script: "window.leaked = true") }, "window.leaked", nil],
    "CDP overrides" => [lambda do |page|
      cdp = page.context.new_cdp_session(page)
      cdp.send_message("Emulation.setTimezoneOverride", params: { timezoneId: "Pacific/Kiritimati" })
    end, "Intl.DateTimeFormat().resolvedOptions().timeZone === 'Pacific/Kiritimati'", false],
    "clock" => [->(page) { page.clock.install(time: Time.at(0)) }, "Date.now() < 1e12", false],
    "IndexedDB" => [->(page) { page.evaluate(<<~JS) }, "indexedDB.databases().then(list => list.length)", 0],
      new Promise(resolve => { indexedDB.open("db").onsuccess = () => resolve() })
    JS
    "cached responses" => [->(page) { page.evaluate("caches.open('v1').then(() => null)") }, "caches.has('v1')", false],
    "popups" => [->(page) { page.expect_popup { page.evaluate("void window.open('/up')") } }, "window.closed", false]
  }.each do |name, (change, expression, expected)|
    it "does not leak #{name} into the next file" do
      skip "CDP needs Chromium" if name.start_with?("CDP") && config.browser != :chromium
      run_test { |page| change.call(page) }
      run_test(unit: "another file") do |page|
        expect(page.evaluate(expression)).to eq(expected)
        expect(page.context.pages.length).to eq(1)
      end
    end
  end

  it "discards settings kept by isolation none when the next test asks for isolation" do
    run_test(isolation: :none) { |page| page.viewport_size = { width: 300, height: 300 } }
    run_test { |page| expect(page.evaluate("innerWidth")).to eq(1280) }
  end

  it "keeps a listener from a test with isolation none until the next test that asks for isolation" do
    texts = []
    log = ->(page) { page.expect_console_message { page.evaluate("console.log('hello')") } }
    run_test(isolation: :none) { |page| page.on("console", ->(message) { texts << message.text }) }
    run_test(isolation: :none, &log)
    2.times { run_test(&log) }
    expect(texts).to eq(["hello"])
  end

  it "keeps settings made before the tests, but not those made around one" do
    session.page.viewport_size = { width: 300, height: 300 }
    2.times { run_test { |page| expect(page.evaluate("innerWidth")).to eq(300) } }
    session.track_changes
    session.page.viewport_size = { width: 400, height: 300 }
    run_test { |page| expect(page.evaluate("innerWidth")).to eq(400) }
    run_test { |page| expect(page.evaluate("innerWidth")).to eq(1280) }
  end

  {
    "navigates" => ->(page) { page.evaluate("void (location.href = '/up')") },
    "closes the page" => ->(page) { page.close },
    "leaves the application" => ->(page) { page.goto("about:blank") }
  }.each do |name, ending|
    it "clears storage after a test that #{name}" do
      3.times do
        run_test do |page|
          expect(page.evaluate("localStorage.getItem('key')")).to be_nil
          page.evaluate("localStorage.setItem('key', 'value')")
          ending.call(page)
        end
      end
    end
  end

  it "does not wait for a connection that closed while it opened" do
    session.start
    closed = double(websocket: double(alive?: false))
    ActionCable.server.add_connection(closed)
    # Resetting a page can take longer than the usual second on a busy computer.
    allow(session.server).to receive(:close_cable).and_wrap_original { |close, &block| close.call(timeout: 10, &block) }
    run_test do |page|
      session.mount("<p>ready</p>")
      page.evaluate("void document.body.append(document.createElement('dialog'))")
    end
    expect(session.timings[:reset]).to be < 9
  ensure
    ActionCable.server.remove_connection(closed)
  end

  it "does not report an error of its own after a test that ends on a page without storage" do
    results = ["about:blank", "data:text/html,<p>text</p>"].map { |url| run_test { |page| page.goto(url) } }
    # The error can also arrive during the next test.
    results << run_test { sleep 0.1 }
    expect(results.flat_map(&:js_errors)).to eq([])
  end

  it "leaves a pending sign-in for the first test" do
    Warden.on_next_request { nil }
    session.start
    expect(Warden._on_next_request.size).to eq(1)
  ensure
    Warden.test_reset!
  end

  it "does not show the user of the last test in the layout" do
    login_as Todo.create!(title: "Alice")
    names = []
    2.times { run_test { |page| names << page.locator("#account").inner_text } }
    expect(names).to eq(["Alice", ""])
  ensure
    Warden.test_reset!
  end

  it "reports a request that does not end" do
    session.start
    allow(session.server).to receive(:wait_for_pending_requests).and_wrap_original { |wait| wait.call(timeout: 0.1) }
    started, release = Queue.new, Queue.new
    allow_any_instance_of(TodosController).to receive(:index) { |controller| (started << true) && release.pop && controller.head(:ok) }
    result = run_test { |page| page.evaluate("void fetch('/todos').catch(() => {})") || started.pop }
    expect(result.server_errors.map(&:message)).to eq(["Timed out waiting for pending requests"])
  ensure
    release << true
  end

  it "waits for channels to unsubscribe before the test ends" do
    jar = ActionDispatch::TestRequest.create.cookie_jar.tap { |cookies| cookies.signed[:name] = "writer" }
    run_test do |page|
      page.context.add_cookies([{ name: "name", value: Rack::Utils.escape(jar[:name]), url: session.server.base_url }])
      session.mount(ApplicationController.render(inline: '<%= turbo_stream_from "x", channel: GreetingChannel %>', layout: false))
    end
    written = -> { Todo.where(title: "written on unsubscribe").count }
    expect(written.call).to be_positive
    expect { sleep 0.2 }.not_to change(&written)
  end

  {
    "replaces the document" => ->(page) { page.content = "<p>other</p>" },
    "adds an element to the body" => ->(page) { page.evaluate("void document.body.append(document.createElement('dialog'))") },
    "adds an element next to the body, as Turbo does with a stream response" => lambda do |page|
      page.evaluate("void document.documentElement.append(document.createElement('dialog'))")
    end,
    "changes the root element" => ->(page) { page.evaluate("void document.documentElement.setAttribute('data-theme', 'dark')") },
    "changes the layout" => ->(page) { page.evaluate("void document.querySelector('footer').append('Saved')") },
    "changes the title" => ->(page) { page.evaluate("void (document.title = 'Saved')") }
  }.each do |name, change|
    it "restores the page after a test that #{name}" do
      2.times do
        run_test do |page|
          expect(session.mount("<p>ready</p>").inner_text).to eq("ready")
          expect(page.evaluate("[document.documentElement.dataset.theme ?? '', document.querySelector('dialog'), document.body.innerText, document.title]")).to eq(["", nil, "ready", ""])
          change.call(page)
        end
      end
    end

    it "restores the page after a test that only #{name}" do
      run_test { |page| change.call(page) }
      run_test do |page|
        expect(page.evaluate("[document.documentElement.dataset.theme ?? '', document.querySelector('dialog'), document.body.innerText, document.title]")).to eq(["", nil, "", ""])
      end
    end
  end

  it "keeps the page after a test that opens a WebSocket" do
    pages = Array.new(2) do
      run_test do |page|
        session.mount(ApplicationController.render(inline: '<%= turbo_stream_from "x" %>', layout: false))
        expect(ActionCable.server.connections.size).to eq(1)
        page
      end
      session.page
    end
    expect(pages.uniq.size).to eq(1)
    expect(ActionCable.server.connections).to be_empty
  end

  it "restores the viewport and the screen, and keeps the page except in Firefox" do
    size = "[innerWidth, innerHeight, outerWidth, outerHeight, screen.width, screen.height]"
    before = nil
    first = run_test { |page| before = page.evaluate(size) } && session.page
    run_test { |page| page.viewport_size = { width: 375, height: 600 } }
    run_test { |page| expect(page.evaluate(size)).to eq(before) }
    expect(session.page.equal?(first)).to be(config.browser != :firefox)
  end

  it "restores a viewport from the context options" do
    config.context_options = { viewport: { width: 500, height: 400 } }
    run_test { |page| page.viewport_size = { width: 375, height: 600 } }
    run_test { |page| expect(page.evaluate("[innerWidth, innerHeight]")).to eq([500, 400]) }
  end

  [{}, { colorScheme: "dark", reducedMotion: "reduce" }].each do |options|
    it "restores emulated media without opening a page, given the context options #{options}" do
      config.context_options = options
      queries = ["(prefers-color-scheme: dark)", "(prefers-reduced-motion: reduce)", "(forced-colors: active)", "(prefers-contrast: more)", "print"]
      media = "(queries) => queries.map(query => matchMedia(query).matches)"
      before = nil
      first = run_test { |page| before = page.evaluate(media, arg: queries) } && session.page
      run_test do |page|
        page.emulate_media(colorScheme: options.empty? ? "dark" : "light", reducedMotion: options.empty? ? "reduce" : "no-preference",
                           forcedColors: "active", contrast: "more")
        expect(page.evaluate(media, arg: queries)).to eq([options.empty?, options.empty?, true, true, false])
        # Firefox always prints in the light scheme.
        page.emulate_media(media: "print")
      end
      run_test { |page| expect(page.evaluate(media, arg: queries)).to eq(before) }
      expect(session.page).to equal(first)
    end
  end

  it "reports a failed expectation in a route handler and ends the request" do
    handler = lambda do |route, request|
      expect(request.method).to eq("POST")
      route.fulfill(body: "ok")
    end
    fetch = "(method) => fetch('/up', { method }).then(response => response.text(), () => 'aborted')"
    result = run_test do |page|
      page.route("**/up", handler)
      expect(page.evaluate(fetch, arg: "POST")).to eq("ok")
      expect(page.evaluate(fetch, arg: "GET")).to eq("aborted")
      page.unroute("**/up", handler: handler)
      expect(page.evaluate(fetch, arg: "GET")).to include("<html>")
    end
    expect(result.server_errors.map(&:message)).to match([/expected: "POST"/])
  end

  it "reports failed expectations in event handlers and exposed functions without blocking the page" do
    calls = []
    dialog = ->(dialog) { calls << dialog.message && expect(dialog.message).to(eq("Remove?")) && dialog.accept }
    request = ->(request) { expect(request.url).to end_with("/other") }
    result = run_test do |page|
      page.on("dialog", dialog)
      expect(page.evaluate("[confirm('Delete?'), confirm('Remove?')]")).to eq([false, true])
      page.off("dialog", dialog)
      page.evaluate("confirm('Ignored?')")
      popup = page.expect_popup { page.evaluate("void window.open('/up')") }
      popup.on("close", -> { raise "closed" })
      popup.close
      page.context.once("request", request)
      expect(page.evaluate("fetch('/up').then(response => response.status)")).to eq(200)
      page.expose_function("save", ->(value) { value ? expect(value).to(eq("b")) : raise("refused") })
      save = "(value) => save(value).then(() => 'saved', error => error.message)"
      expect(page.evaluate(save, arg: "a")).to include('expected: "b"')
      expect(page.evaluate(save, arg: nil)).to eq("refused")
    end
    expect(calls).to eq(%w[Delete? Remove?])
    expect(result.server_errors.map(&:message)).to match([/expected: "Remove\?"/, "closed", %r{to end with "/other"}, /expected: "b"/])
  end

  it "reports a failed expectation about a WebSocket message without blocking the page" do
    connect = <<~JS
      () => new Promise(resolve => {
        const socket = new WebSocket(location.origin.replace("http", "ws") + "/cable", ["actioncable-v1-json"])
        socket.onmessage = () => { socket.close(); resolve("received") }
      })
    JS
    result = run_test do |page|
      page.on("websocket", lambda do |socket|
        socket.once("framereceived", ->(message) { expect(message.to_s).to include("goodbye") })
      end)
      expect(page.evaluate(connect)).to eq("received")
    end
    expect(result.server_errors.map(&:message)).to match([/to include "goodbye"/])
  end

  it "raises a failed expectation in a predicate without blocking the page" do
    post = ->(request) { expect(request.method).to eq("POST") }
    fetch = "(method) => void fetch('/up', { method })"
    run_test do |page|
      expect(page.expect_request(post) { page.evaluate(fetch, arg: "POST") }.url).to end_with("/up")
      expect { page.expect_request(post) { page.evaluate(fetch, arg: "GET") } }.to raise_error(/expected: "POST"/)
      expect { page.context.expect_event("request", predicate: post) { page.evaluate(fetch, arg: "GET") } }.to raise_error(/expected: "POST"/)
      open = <<~JS
        () => new Promise(resolve => {
          window.socket = new WebSocket(location.origin.replace("http", "ws") + "/cable", ["actioncable-v1-json"])
          socket.onopen = resolve
        })
      JS
      socket = page.expect_websocket { page.evaluate(open) }
      wait = -> { socket.expect_event("framereceived", predicate: ->(frame) { expect(frame.to_s).to eq("x") }) { page.evaluate("socket.send('{}')") } }
      expect(&wait).to raise_error(/expected: "x"/)
      expect(page.evaluate("1 + 1")).to eq(2)
    end.then { |result| expect(result.server_errors).to be_empty }
  end

  it "reports an error in the handler of a worker without blocking the page" do
    result = run_test do |page|
      worker = page.expect_worker { page.evaluate("void (window.worker = new Worker(URL.createObjectURL(new Blob(['1']))))") }
      worker.on("close", ->(*) { raise "closed" })
      worker.expect_event("close") { page.evaluate("worker.terminate()") }
      expect(page.evaluate("1 + 1")).to eq(2)
    end
    expect(result.server_errors.map(&:message)).to eq(["closed"])
  end

  it "reports an error in the handler of a CDP session without blocking the page" do
    skip "CDP needs Chromium" unless config.browser == :chromium

    result = run_test do |page|
      cdp = page.context.new_cdp_session(page)
      cdp.on("Runtime.consoleAPICalled", ->(*) { raise "logged" })
      cdp.send_message("Runtime.enable")
      expect(page.evaluate("console.log(1), 1 + 1")).to eq(2)
    end
    expect(result.server_errors.map(&:message)).to eq(["logged"])
  end

  it "reports an error in a response that the app streams" do
    allow_any_instance_of(TodosController).to receive(:index) do |controller|
      controller.response_body = Enumerator.new { |body| body << "a" && raise("in the body") }
    end
    live = Class.new(ActionController::Base) do
      include ActionController::Live
      def self.name = "LiveController"
      def show = (response.stream.write("a"); raise("in the stream"))
    end
    allow(Rails.application).to receive(:call).and_wrap_original do |call, env|
      env["PATH_INFO"] == "/live" ? live.action(:show).call(env) : call.call(env)
    end
    results = %w[/todos /live].map { |path| run_test { |page| page.evaluate("fetch('#{path}').then(response => response.text()).catch(() => null)") } }
    expect(results.map { |result| result.server_errors.map(&:message) }).to eq([["in the body"], ["in the stream"]])
  end

  it "leaves a stream alone that a test requests without the browser" do
    live = Class.new(ActionController::Base) do
      include ActionController::Live
      def self.name = "LiveController"
      def show = response.stream.write("a")
      after_action { response.stream.close }
    end
    status, _, body = Timeout.timeout(5) { live.action(:show).call(Rack::MockRequest.env_for("/live")) }
    expect([status, body.enum_for(:each).to_a.join]).to eq([200, "a"])
  end

  {
    "stranger" => "The app refused the Action Cable connection. If it needs a user, sign in before mount",
    "rejected" => "Action Cable rejected the subscription to GreetingChannel",
    "Alice" => nil,
  }.each do |name, note|
    it "explains a subscription of #{name} in a test that fails" do
      result = run_test(failed: true) do |page|
        jar = ActionDispatch::TestRequest.create.cookie_jar
        jar.signed[:name] = name
        page.context.add_cookies([{ name: "name", value: jar[:name], url: session.server.base_url }])
        session.mount(ApplicationController.render(inline: '<%= turbo_stream_from "greeting", channel: GreetingChannel %><p id="greeting"></p>', layout: false))
      end
      expect(result.notes).to eq([note].compact)
    end
  end

  it "names the exceptions behind the 4xx responses in a test that fails" do
    allow_any_instance_of(TodosController).to receive(:index) { Todo.find(0) }
    refused = lambda do |path, failed|
      run_test(failed: failed) { |page| page.evaluate("fetch('#{path}').then(() => null)") }.notes.grep_v(/Console error/)
    end
    expect([["/todos?a=1", true], ["/nowhere", false], ["/up", true]].map { |arguments| refused.call(*arguments) })
      .to eq([["GET /todos?a=1 answered 404: ActiveRecord::RecordNotFound (Couldn't find Todo with 'id'=0)"], [], []])
  end

  it "explains a script that waits for the page to load in a test that fails" do
    notes = ["document.addEventListener('DOMContentLoaded', run)", "document.addEventListener('turbo:load', run)",
             "document.readyState === 'loading' ? document.addEventListener('DOMContentLoaded', run) : run()"].map do |code|
      run_test(failed: true) { session.mount("<script>function run() {} #{code}</script>") }.notes
    end
    expect(notes).to match([[/waits for DOMContentLoaded.*navigate: true/], [/waits for turbo:load/], []])
  end

  it "explains a page refresh in a test that fails" do
    results = ["refresh", "append"].map do |action|
      run_test(failed: true) do
        session.mount("<p id='p'></p>")
        session.render_stream(%(<turbo-stream action="#{action}" target="p"><template></template></turbo-stream>))
      end
    end
    expect(results.map(&:notes)).to match([[include("page.goto")], []])
  end

  it "says that the component rendered nothing in a test that fails" do
    results = ["", "<p>a</p>"].map { |html| run_test(failed: true) { session.mount(html) } }
    expect(results.map(&:notes)).to match([[include("render? returns false")], []])
  end

  it "names the scripts in content_for that mount left out in a test that fails" do
    contents = { title: "Todos", head: "<script>window.chart = 1</script>" }
    results = [contents, contents.slice(:title)].map { |given| run_test(failed: true) { session.mount("<p>a</p>", contents: given) } }
    results << run_test(failed: true) { session.mount("<p>a</p>", contents: contents, navigate: true) }
    expect(results.map(&:notes)).to match([[include("content_for (:head)").and(include("navigate: true"))], [], []])
  end

  it "names a Turbo Stream that found nothing to change" do
    stream = ->(action, target, html = "") { %(<turbo-stream action="#{action}" #{target}><template>#{html}</template></turbo-stream>) }
    results = [
      stream.call("update", 'target="stock_1"', "2") + stream.call("remove", 'targets=".note"'),
      # Turbo changes these, or they need no element.
      stream.call("append", 'target="list"', '<li id="new"></li>') + stream.call("update", 'target="new"', "Tea") + stream.call("remove", 'target="old"')
    ].map do |streams|
      run_test(failed: true) do
        session.mount('<ul id="list"><li id="old"></li></ul>')
        session.render_stream(streams)
      end
    end
    expect(results.map(&:notes)).to eq([
      ['Turbo Stream update found no element with the id "stock_1"', 'Turbo Stream remove found no element with the selector ".note"'], []
    ])
  end

  it "names the Stimulus controllers that a failing test did not connect" do
    results = { "disclosure" => 5_000, "disclosrue" => 100 }.map do |name, timeout|
      config.settle_timeout = timeout
      run_test(failed: true) { session.mount(%(<p data-controller="#{name}"></p>) * 2) }
    end
    expect(results.map(&:notes)).to eq([
      [], ['Stimulus connected no controller named "disclosrue". Check the name in the HTML and that the app registers it']
    ])
  end

  it "names the jobs that did not run in a test that fails" do
    job = stub_const("NotifyJob", Class.new(ActiveJob::Base) { def perform = nil })
    results = [true, false].map { |failed| run_test(failed: failed) { job.perform_later } } << run_test(failed: true) { nil }
    hint = "[prova] Jobs that did not run: NotifyJob. Call perform_enqueued_jobs to run them"
    expect(results.map { |result| result.lines.grep(/Jobs/) }).to eq([[hint], [], []])
  end

  {
    "expires_in" => -> { expires_in(5.minutes, public: true) },
    "stale_while_revalidate" => -> { expires_in(0, stale_while_revalidate: 600) },
    "last_modified" => -> { stale?(last_modified: Time.utc(2024, 1, 1), public: true) }
  }.each do |name, cache|
    it "does not answer a request with what an action with #{name} rendered in an earlier test" do
      action = Class.new(ActionController::Base) do
        def self.name = "CachedController"
        define_method(:show) { instance_exec(&cache) && render(plain: Todo.count.to_s) }
      end
      allow(Rails.application).to receive(:call).and_wrap_original do |call, env|
        env["PATH_INFO"] == "/cached" ? action.action(:show).call(env) : call.call(env)
      end
      counts = Array.new(2) do
        Todo.create!(title: "x")
        count = nil
        run_test { |page| count = page.evaluate("fetch('/cached').then((response) => response.text())") }
        count
      end
      expect(counts).to eq(%w[1 2])
    end
  end

  {
    "a link" => ['<a target="_blank" href="/up">x</a>', "a"],
    "a form" => ['<form action="/up" target="_blank"><button>x</button></form>', "button"],
    "form.submit" => [%(<form action="/up" target="_blank"></form><button onclick="document.forms[0].submit()">x</button>), "button"],
    "a link outside the page" => [%(<button onclick="Object.assign(document.createElement('a'), { href: '/up', target: '_blank' }).click()">x</button>), "button"],
    "window.open" => [%(<button onclick="window.open('/up')">x</button>), "button"]
  }.each do |name, (html, selector)|
    it "closes the window that #{name} opens at the end of a test" do
      5.times do
        run_test { |page| page.expect_popup { page.evaluate("void window.open('/up')") } }
        run_test { session.mount(html).locator(selector).click }
        run_test do |page|
          page.wait_for_timeout(50)
          expect(page.context.pages.size).to eq(1)
        end
      end
    end
  end

  {
    "the next frame" => "requestAnimationFrame(change)",
    "a timer without a delay" => "setTimeout(change)",
    "an idle moment" => "(window.requestIdleCallback ?? setTimeout)(change)",
    "a view transition" => "document.startViewTransition(change)",
    "a response" => "fetch('/up').then((response) => response.text()).then(change)",
    "an XMLHttpRequest" => "const xhr = new XMLHttpRequest(); xhr.onload = change; xhr.open('GET', '/up'); xhr.send()",
    "a slow response" => "fetch('/slow').then(change)",
  }.each do |name, later|
    it "lets code that waits for #{name} finish before the component goes away" do
      html = <<~HTML
        <p id="text">old</p>
        <button onclick="#{later}">x</button>
        <script>function change() { document.querySelector("#text").textContent = "new" }</script>
      HTML
      allow(Rails.application).to receive(:call).and_wrap_original do |call, env|
        env["PATH_INFO"] == "/slow" ? sleep(0.12).then { [200, {}, []] } : call.call(env)
      end
      busy = "<script>setInterval(() => { for (const start = Date.now(); Date.now() - start < 60;); })</script>"
      results = [html, html, html, html + busy, html + busy].map { |content| run_test { session.mount(content).get_by_role("button").click } }
      expect(results.flat_map(&:js_errors)).to be_empty
      run_test { |page| expect(page.evaluate("!!document.activeViewTransition")).to be(false) }
    end
  end

  {
    "a counter" => ["setInterval(change, 5)", ""],
    "a timer" => ["change()", "setTimeout(change, 5)"],
    "an animation" => ["change()", "requestAnimationFrame(change)"]
  }.each do |name, (start, again)|
    it "stops #{name} that never ends before the component goes away" do
      html = <<~HTML
        <p id="text">0</p><slow-end></slow-end>
        <script>
          customElements.define("slow-end", class extends HTMLElement {
            disconnectedCallback() { for (const start = Date.now(); Date.now() - start < 60;); }
          })
          function change() { document.querySelector("#text").textContent++; #{again} }
          #{start}
        </script>
      HTML
      pages = []
      results = Array.new(3) { run_test { |page| pages << page; session.mount(html) } }
      expect(results.flat_map(&:js_errors)).to be_empty
      expect(pages.uniq.size).to eq(1)
    end
  end

  {
    "an observer" => "new MutationObserver(change).observe(document.body, { childList: true, subtree: true })",
    "a channel" => "port.onmessage = () => { send(); change() }; send()",
    "a promise" => "(async () => { for (;;) { await new Promise((resolve) => { port.onmessage = resolve; send() }); change() } })()",
    "a listener for the end of the page" => "addEventListener('beforeunload', change)"
  }.each do |name, code|
    it "does not blame a component for #{name} that looks for it after the test" do
      html = <<~HTML
        <p id="text">0</p>
        <script>{
          const { port1: port, port2 } = new MessageChannel(), send = () => port2.postMessage(0)
          const change = () => { document.querySelector("#text").className = "changed" }
          #{code}
        }</script>
      HTML
      results = Array.new(3) { run_test { session.mount(html) } }
      expect(results.flat_map(&:js_errors)).to be_empty
    end
  end

  it "reports an error of the next test on the same page" do
    pages = []
    run_test { |page| pages << page; session.mount("<p>text</p>") }
    result = run_test do |page|
      pages << page
      page.evaluate("setTimeout(() => { throw new Error('thrown') }); Promise.reject(new Error('rejected')); 1")
    end
    expect(pages.uniq.size).to eq(1)
    expect(result.js_errors.join).to include("thrown").and include("rejected")
  end

  it "mounts a component whose script declares names in several tests" do
    html = <<~HTML
      <x-name></x-name>
      <script>const label = "ready"; class Label {}; customElements.define("x-name", class extends HTMLElement { connectedCallback() { this.textContent = label } })</script>
    HTML
    results = Array.new(2) { run_test { session.mount(html) && expect(session.page.locator("x-name").inner_text).to(eq("ready")) } }
    expect(results.flat_map(&:js_errors)).to be_empty
  end

  it "clears window.name, which a new document keeps" do
    run_test { |page| page.evaluate("window.name = 'x'; document.body.className = 'changed'") }
    run_test { |page| expect(page.evaluate("window.name")).to eq("") }
  end

  it "leaves the full screen" do
    # Firefox kept the size of the screen in about one of six tests.
    5.times do
      run_test { |page| page.evaluate("document.documentElement.requestFullscreen()") }
      run_test { |page| expect(page.evaluate("[!!document.fullscreenElement, innerWidth]")).to eq([false, 1280]) }
    end
  end

  it "keeps the context after a click that opens no window" do
    run_test { |page| page.evaluate("void 0") }
    context = session.page.context
    run_test { session.mount('<a target="_blank" href="/up" onclick="event.preventDefault()">x</a>').locator("a").click }
    run_test { |page| page.expect_popup { page.evaluate("void window.open('/up')") } }
    run_test { |page| expect(page.context).to eq(context) }
  end

  it "scrolls the layout back" do
    allow(Prova.config).to receive(:layout).and_return("search")
    run_test do |page|
      page.evaluate("document.body.style.minHeight = '3000px'")
      session.mount('<div style="height: 2000px"></div><button>x</button>').locator("button").click
      expect(page.evaluate("scrollY")).to be_positive
    end
    run_test { |page| expect(page.evaluate("[scrollY, document.querySelector('#side').scrollTop]")).to eq([0, 0]) }
    run_test { |page| page.evaluate("document.querySelector('#side').scrollTop = 20") }
    run_test { |page| expect(page.evaluate("[scrollY, document.querySelector('#side').scrollTop]")).to eq([0, 0]) }
  end

  it "says that tests cannot run in threads" do
    run_test do
      error = Thread.new { session.begin_test("other") rescue $! }.value
      expect(error.message).to include("processes instead of threads")
    end
  end

  it "clears what a component stores when it leaves the page" do
    leave = <<~HTML
      <p>x</p><script>new MutationObserver(() => sessionStorage.setItem("draft", "x")).observe(document.querySelector("#prova-root"), { childList: true })</script>
    HTML
    run_test { session.mount(leave) }
    run_test { |page| expect(page.evaluate("sessionStorage.getItem('draft')")).to be_nil }
  end

  it "takes a Phlex layout as a controller does" do
    phlex_layout = stub_const("PhlexLayout", Class.new(Phlex::HTML) do
      include Phlex::Rails::Layout
      def view_template(&) = html { body { main(&) } }
    end)
    allow(Prova.config).to receive(:layout).and_return(config.layout = -> { phlex_layout })
    [{}, { navigate: true }, { navigate: true, layout: ->(_lookup, _formats, _keys) { phlex_layout } }].each do |options|
      run_test do |page|
        session.mount("<p>x</p>", **options)
        expect(page.locator("main > #prova-root > p").inner_text).to eq("x")
      end
    end
  end

  it "restores the value and the focus of a field in the layout" do
    allow(Prova.config).to receive(:layout).and_return("search")
    state = "[document.querySelector('#search').value, document.activeElement.id]"
    [->(page) { page.locator("#search").fill("abc") }, ->(page) { page.locator("#search").focus }].each do |change|
      run_test { |page| change.call(page) }
      run_test { |page| expect(page.evaluate(state)).to eq(["", ""]) }
    end
  end

  it "runs the scripts of a component under the content security policy of the app" do
    policy = ActionDispatch::ContentSecurityPolicy.new { |rules| rules.script_src(:self) }
    settings = { "action_dispatch.content_security_policy" => policy, "action_dispatch.content_security_policy_nonce_directives" => %w[script-src],
                 "action_dispatch.content_security_policy_nonce_generator" => ->(request) { request.session.id.to_s } }
    allow(Rails.application).to receive(:env_config).and_return(Rails.application.env_config.merge(settings))
    allow(Prova).to receive(:session).and_return(session)
    extend(Prova::DSL)
    [false, true].each do |navigate|
      result = run_test do
        root = mount(inline: "<p>no</p><%= javascript_tag \"document.querySelector('p').textContent = 'yes'\", nonce: true %>", navigate: navigate)
        expect(root.locator("p").inner_text).to eq("yes")
        expect(session.page.evaluate("typeof window.Stimulus")).to eq("object")
      end
      expect(result.js_errors).to be_empty
    end
  end

  it "rejects a layout that it does not use" do
    run_test { expect { session.mount("<p>x</p>", layout: "other") }.to raise_error(ArgumentError, /navigate: true/) }
  end

  it "receives server-sent events and closes them after each test" do
    open = Concurrent::AtomicFixnum.new
    live = Class.new(ActionController::Base) do
      include ActionController::Live
      def self.name = "EventsController"
      define_method(:show) do
        open.increment
        response.headers.merge!("Content-Type" => "text/event-stream")
        response.stream.write("data: #{Todo.last.title}\n\n")
        sleep(60) if params[:quiet]
        loop { response.stream.write("data: more\n\n"); sleep(0.02) }
      ensure
        open.decrement
        response.stream.close
      end
    end
    allow(Rails.application).to receive(:call).and_wrap_original do |call, env|
      env["PATH_INFO"] == "/events" ? live.action(:show).call(env) : call.call(env)
    end
    Todo.create!(title: "from the test")
    listen = "new Promise((done, fail) => { new EventSource('/events%s').onmessage = ({ data }) => done(data); setTimeout(fail, 2000, 'no event') })"
    # The server answers four requests at a time.
    results = (["?quiet=1"] * 5 + [""]).map { |query| run_test { |page| expect(page.evaluate(listen % query)).to eq("from the test") } }
    expect(results.flat_map(&:server_errors)).to be_empty
    # The quiet ones only notice at their next write.
    100.times { sleep 0.02 if open.value > 5 }
    expect(open.value).to eq(5)
  end

  it "blames the test that closes its connection for an error in the channel" do
    connect = <<~JS
      () => new Promise(resolve => {
        const socket = new WebSocket(location.origin.replace("http", "ws") + "/cable", ["actioncable-v1-json"])
        const identifier = JSON.stringify({ channel: "LateChannel" })
        socket.onopen = () => socket.send(JSON.stringify({ command: "subscribe", identifier }))
        socket.onmessage = ({ data }) => {
          if (!data.includes("confirm_subscription")) return
          socket.onclose = resolve
          socket.close()
        }
      })
    JS
    allow(Prova).to receive(:record_server_error) { |error| session.server.record_error(error) }
    stub_const("LateChannel", Class.new(ApplicationCable::Channel) { def unsubscribed = sleep(0.15) && raise(Exception, "late") })
    results = [run_test { |page| page.evaluate(connect) }, run_test { sleep 0.3 }]
    expect(results.map { |result| result.server_errors.map(&:message) }).to eq([["late"], []])
  end

  it "removes event listeners without opening a page" do
    events = []
    first = run_test do |page|
      page.on("console", ->(message) { events << message.text })
      page.once("console", ->(message) { events << message.text })
      page.context.on("request", ->(request) { events << URI(request.url).path })
      page.evaluate("fetch('/up').then(() => console.log('first'))")
    end && session.page
    run_test { |page| page.evaluate("fetch('/up').then(() => console.log('second'))") }
    expect(events).to eq(%w[/up first first])
    expect(session.page).to equal(first)
  end

  it "does not block when a dialog opens as the test ends" do
    errors = Array.new(60) do
      run_test do |page|
        page.on("dialog", ->(dialog) { dialog.accept })
        page.evaluate("(delay) => void setTimeout(() => confirm('Late?'), delay)", arg: rand * 12)
      end.server_errors
    end
    expect(errors).to all(be_empty)
    run_test { |page| expect(page.evaluate("confirm('Next?')")).to be(false) }
  end

  it "does not block when a dialog opens after its listener is gone" do
    opening = "(delay) => void setTimeout(() => { confirm('First?'); setTimeout(() => confirm('Second?'), delay) })"
    accept = ->(dialog) { dialog.accept || true }
    30.times do
      run_test do |page|
        page.expect_event("dialog", predicate: accept) { page.evaluate(opening, arg: rand * 3) }
        page.on("dialog", accept)
        page.evaluate(opening, arg: rand * 3)
        page.off("dialog", accept)
        expect(page.evaluate("1 + 1")).to eq(2)
      end
    end
  end

  it "closes a dialog whose listener is removed before the client calls it" do
    run_test do |page|
      accept = ->(dialog) { dialog.accept }
      page.on("dialog", accept)
      page.instance_variable_get(:@impl).define_singleton_method(:perform_event_emitter_callback) do |event, *args|
        page.off("dialog", accept) if event == "dialog"
        super(event, *args)
      end
      expect(Timeout.timeout(5) { page.evaluate("confirm('Anyone?')") }).to be(false)
    end
  end

  it "closes a dialog that no handler answered" do
    opened = Queue.new
    ignore = ->(dialog) { opened << dialog.message }
    expect do
      run_test do |page|
        page.on("dialog", ignore)
        page.evaluate("void setTimeout(() => confirm('Before the reset?'), 100)")
        opened.pop
        sleep 0.1
      end
    end.not_to output.to_stderr
    session.page.on("dialog", ignore)
    run_test do |page|
      session.mount("<p>x</p>")
      page.evaluate("void new MutationObserver(() => confirm('During the reset?')).observe(document.querySelector('#prova-root'), { childList: true })")
    end
    run_test { |page| expect(page.evaluate("1 + 1")).to eq(2) }
    expect(opened.pop(timeout: 5)).to eq("During the reset?")
  end

  it "closes a dialog that the test waited for but did not answer" do
    expect do
      run_test { |page| page.expect_event("dialog") { page.evaluate("void setTimeout(() => confirm('Open?'))") } }
    end.not_to output.to_stderr
    run_test { |page| expect(page.evaluate("1 + 1")).to eq(2) }
  end

  it "opens another page after a test whose page stops responding" do
    stub_const("Prova::Session::RESET_TIMEOUT", 1)
    expect do
      run_test { |page| page.evaluate("void setTimeout(() => { while (true); })") }
    end.to output(/did not respond after "test"/).to_stderr
    run_test { |page| expect(page.evaluate("1 + 1")).to eq(2) }
  end

  it "connects again after a test whose handler blocks the client" do
    stub_const("Prova::Session::RESET_TIMEOUT", 2)
    expect do
      run_test do |page|
        page.on("console", ->(message) { message.args.map(&:json_value) })
        page.evaluate("void setTimeout(() => console.log('x', 1))")
        sleep 0.2
      end
    end.to output(/\A\[prova\] The browser did not respond/).to_stderr
    run_test { |page| expect(page.evaluate("1 + 1")).to eq(2) }
  end

  it "keeps the browser after a test with a listener whose page stops responding" do
    config.settle_timeout = 500
    stub_const("Prova::Session::RESET_TIMEOUT", 4)
    # A slow machine can take longer than usual to close the page.
    stub_const("Prova::Session::CLOSE_TIMEOUT", 7)
    browser = session.page.context.browser
    expect do
      run_test do |page|
        page.on("console", ->(_) {})
        page.evaluate("void setTimeout(() => { while (true); })")
      end
    end.to output(/\A\[prova\] The page did not respond/).to_stderr
    run_test { |page| expect(page.context.browser).to equal(browser) }
  end

  it "lets a running handler see the page before the reset" do
    results = Array.new(5) do
      run_test do |page|
        session.mount("<p>text</p>")
        page.on("response", ->(response) { response.body && expect(page.locator("p").count).to(eq(1)) })
        page.evaluate("fetch('/up').then((response) => response.text())")
      end
    end
    expect(results.flat_map(&:server_errors)).to be_empty
  end

  it "reports a failed expectation in an exposed function to the test that exposed it" do
    results = [0.1, 0.02, nil].map do |delay|
      run_test do |page|
        next page.evaluate("1 + 1") && sleep(0.2) unless delay

        page.expose_function("slow", ->(*) { sleep(delay) && expect(delay).to(be_zero) })
        page.evaluate("void slow().catch(() => {})")
        sleep 0.05
      end
    end
    expect(results.map { |result| result.server_errors.size }).to eq([1, 1, 0])
  end

  it "does not blame a test for a handler from an earlier one" do
    config.settle_timeout = 10
    # The handler of the second test starts after that of the first one.
    [->(*) { sleep 0.4 }, ->(*) { expect(1).to eq(2) }].each do |handler|
      run_test do |page|
        page.expose_function("slow", handler)
        page.evaluate("void slow().catch(() => {})")
      end
    end
    expect(run_test { sleep 0.6 }.server_errors).to be_empty
  end

  it "calls handlers for events that arrive after the last step of a test" do
    # Prova waits 100 ms for a response, which can take longer on a busy computer.
    patient = Prova::Session::RUNTIME_JS.gsub("now() + 100;", "now() + 1500;")
    expect(patient).not_to eq(Prova::Session::RUNTIME_JS)
    stub_const("Prova::Session::RUNTIME_JS", patient)
    # The client runs handlers on other threads, which can start late.
    allow(Concurrent::Promises).to receive(:future).and_wrap_original do |future, *args, &block|
      future.call(*args) { |*values| sleep(0.03) && block.call(*values) }
    end
    results = Array.new(10) do
      run_test do |page|
        # A script of the page itself can still arrive.
        page.on("response", ->(response) { raise "late" if response.url.end_with?("/up") })
        page.on("request", ->(request) { raise "early" if request.url.end_with?("/up") })
        page.evaluate("void setTimeout(() => fetch('/up'))")
      end
    end
    expect(results.map { |result| result.server_errors.map(&:message).sort }).to all(eq(%w[early late]))
  end

  it "reports the failures of a handler that several tests share" do
    # A script of the page itself can still arrive.
    check = ->(response) { raise "refused" if response.url.end_with?("/up") }
    results = Array.new(3) do
      run_test do |page|
        page.on("response", check)
        page.evaluate("fetch('/up').then((response) => response.text())")
      end
    end
    expect(results.map { |result| result.server_errors.map(&:message) }).to all(eq(["refused"]))
  end

  it "calls a listener once if it is added twice" do
    texts = []
    listener = ->(message) { texts << message.text }
    run_test do |page|
      2.times { page.on("console", listener) }
      page.expect_console_message { page.evaluate("console.log('hello')") }
    end
    expect(texts).to eq(["hello"])
  end

  it "stops waiting for an element after the configured time" do
    config.action_timeout = 100
    # It can take longer than that.
    allow(session).to receive(:load_harness)
    expect { session.page.click("#missing") }.to raise_error(Playwright::TimeoutError, /Timeout 100ms/)
  end

  it "keeps a listener from outside of a test that adds the same one" do
    accept = ->(dialog) { dialog.accept }
    session.start
    session.page.on("dialog", accept)
    results = Array.new(2) do |index|
      run_test do |page|
        page.on("dialog", accept) if index.zero?
        expect(page.evaluate("confirm('Sure?')")).to be(true)
      end
    end
    expect(results.flat_map(&:server_errors)).to be_empty
  end

  it "reports a failure of a listener from outside of the test, or from one with isolation none, to the running test" do
    request = ->(page) { page.expect_event("requestfinished") { page.evaluate("fetch('/up').then(() => null)") } }
    # A request of the page itself can still arrive.
    fail_on = ->(event) { ->(page) { page.on(event, ->(subject) { raise event if subject.url.end_with?("/up") }) } }
    session.start
    fail_on.call("response").call(session.page)
    results = [run_test(isolation: :none, &fail_on.call("request")), run_test(isolation: :none, &request)]
    expect(results.map { |result| result.server_errors.map(&:message).sort }).to eq([[], %w[request response]])
  end

  it "accepts a dialog that two handlers answer" do
    session.start
    session.page.on("dialog", ->(dialog) { dialog.accept })
    result = run_test do |page|
      page.on("dialog", ->(dialog) { dialog.accept })
      expect(page.evaluate("confirm('Sure?')")).to be(true)
    end
    expect(result.server_errors).to be_empty
  end

  it "finishes the handlers of a page that keeps sending requests" do
    results = Array.new(8) do
      run_test do |page|
        session.mount("<p>text</p>")
        page.on("response", ->(_) { sleep(0.15) && expect(page.locator("p").count).to(eq(1)) })
        page.evaluate("void setInterval(() => fetch('/up').then((response) => response.text()).catch(() => {}), 100)")
        sleep 0.3
      end
    end
    expect(results.flat_map(&:server_errors)).to be_empty
  end

  it "reports earlier failures when the end of the test takes too long" do
    stub_const("Prova::Session::RESET_TIMEOUT", 0.5)
    config.settle_timeout = 5_000
    result = nil
    expect do
      result = run_test do |page|
        page.on("request", ->(_) { raise "refused" })
        page.on("response", ->(_) { Queue.new.pop })
        page.evaluate("fetch('/up').then((response) => response.text())")
      end
    end.to output(/did not respond/).to_stderr
    expect(result.server_errors.map(&:message)).to eq(["refused"])
  end

  it "runs dialog handlers and waits side by side" do
    run_test do |page|
      gate = Queue.new
      page.on("dialog", ->(dialog) { gate.pop && dialog.accept })
      page.expect_event("dialog", timeout: 1_000) { page.evaluate("void setTimeout(() => { window.answer = confirm('Sure?') })") }
      gate << true
      page.wait_for_function("window.answer === true")
    end
  end

  it "leaves a dialog that opens between tests to its handler" do
    run_test { |page| expect(page.evaluate("1 + 1")).to eq(2) }
    dialogs = Queue.new
    session.page.on("dialog", ->(dialog) { dialogs << dialog })
    session.page.evaluate("void setTimeout(() => { window.answer = confirm('Open?') })")
    dialog = dialogs.pop
    sleep 0.05
    dialog.accept
    expect(session.page.evaluate("window.answer")).to be(true)
  end

  it "keeps listeners from outside of a test when a handler is still running" do
    session.start
    session.page.on("dialog", ->(dialog) { dialog.accept.then { sleep 0.05 } })
    2.times do
      result = run_test do |page|
        page.on("response", ->(_) { sleep 0.8 })
        page.evaluate("fetch('/up').then((response) => response.text())")
        expect(page.evaluate("confirm('Sure?')")).to be(true)
      end
      expect(result.server_errors).to be_empty
    end
  end

  it "does not blame a test for the requests that its reset interrupts" do
    errors = Array.new(40) do
      run_test do |page|
        page.on("response", ->(response) { response.body })
        page.evaluate("void setInterval(() => fetch('/up').then((response) => response.text()), 5)")
        sleep 0.05
      end.js_errors
    end
    expect(errors.flatten).to be_empty
  end

  it "does not call a close handler for a popup that Prova closes" do
    result = run_test do |page|
      popup = page.expect_popup { page.evaluate("void window.open('/up')") }
      popup.on("close", ->(_) { raise "closed" })
    end
    expect(result.server_errors).to be_empty
  end

  it "does not call a close handler for a page that Prova closes" do
    result = run_test do |page|
      page.default_timeout = 1_000
      page.on("close", ->(_) { raise "closed" })
    end
    expect(result.server_errors).to be_empty
  end

  it "reports a Playwright error from a handler that finishes while the test ends" do
    result = run_test do |page|
      page.on("dialog", ->(dialog) { 2.times { dialog.accept } })
      page.evaluate("confirm('Sure?')")
    end
    expect(result.server_errors.map(&:message)).to match([/already handled/])
  end

  it "does not let a running handler or a worker reach the next test" do
    release = Queue.new
    expect do
      run_test do |page|
        page.on("response", ->(_) { release.pop && page.evaluate("document.title = 'late'") })
        page.evaluate("fetch('/up').then(response => response.text())")
      end
    end.to output(/handler is still running/).to_stderr
    run_test do |page|
      release << true
      sleep 0.2
      expect(page.title).to eq("")
      page.expect_worker { page.evaluate("void new Worker(URL.createObjectURL(new Blob(['1'])))") }
    end
    run_test { |page| expect(page.workers).to be_empty }
  end

  it "answers a conditional request that the page sends itself" do
    status = nil
    run_test do |page|
      status = page.evaluate(<<~JS)
        fetch("/up").then(({ headers }) => fetch("/up", { headers: { "If-None-Match": headers.get("etag") } })).then(({ status }) => status)
      JS
    end
    expect(status).to eq(304)
  end

  it "removes a listener added with once after the first event or the test" do
    messages = []
    accept = ->(dialog) { messages << dialog.message && dialog.accept }
    pages = Array.new(2) do |index|
      run_test do |page|
        page.once("dialog", accept) if index.zero?
        expect(page.evaluate("[confirm('a'), confirm('b')]")).to eq([index.zero?, false])
        page.once("dialog", accept) if index.zero?
      end && session.page
    end
    expect(messages).to eq(["a"])
    expect(pages.uniq.size).to eq(1)
  end

  it "keeps event listeners that were added outside of a test" do
    run_test { nil }
    session.page.on("dialog", ->(dialog) { dialog.accept })
    2.times { run_test { |page| expect(page.evaluate("confirm('Sure?')")).to be(true) } }
  end

  it "answers a request in full after another test cached the response" do
    statuses = Array.new(2) do
      status = nil
      run_test { |page| status = page.expect_response(/up/) { page.evaluate("fetch('/up').then(response => response.text())") }.status }
      status
    end
    expect(statuses).to eq([200, 200])
  end

  it "removes a route given an equal handler" do
    def self.fake(route, _) = route.fulfill(body: "fake")
    run_test do |page|
      page.route("**/up", method(:fake))
      page.unroute("**/up", handler: method(:fake))
      expect(page.evaluate("fetch('/up').then(response => response.text())")).to include("<html>")
    end
  end

  it "does not blame the next test for a route handler that fails between tests" do
    handling = Queue.new
    first = run_test do |page|
      page.route("**/up", ->(*) { handling.pop && raise("late") })
      page.evaluate("void fetch('/up').catch(() => {})")
      sleep 0.1
    end
    handling << true
    sleep 0.1
    expect([first, run_test { nil }].flat_map(&:server_errors)).to be_empty
  end

  it "does not blame a test for a response that its route handler reads too late" do
    handling = Queue.new
    result = run_test do |page|
      page.route("**/up", lambda do |route, _|
        response = route.fetch
        handling << true
        sleep 0.02 until page.closed?
        response.text
      end)
      page.evaluate("void fetch('/up').catch(() => {})")
      handling.pop
      session.define_singleton_method(:replace_context) { super().tap { sleep 0.2 } }
    end
    expect(result.server_errors).to be_empty
  end

  it "does not blame a test for a response that its event handler reads during the reset" do
    reloaded = Queue.new
    result = run_test do |page|
      page.on("response", ->(response) { reloaded.pop && response.body })
      page.evaluate("fetch('/up').then(() => void (document.title = 'changed'))")
      session.define_singleton_method(:reload_page) { super().tap { reloaded << true && sleep(0.2) } }
    end
    expect(result.server_errors).to be_empty
  end

  it "does not blame a test for a route handler that outlives its page" do
    handling = Queue.new
    errors = Array.new(2) do |index|
      run_test do |page|
        page.context.route("**/up", ->(route, _) { handling.pop && route.fulfill(body: "late") }) if index.zero?
        page.evaluate("void fetch('/up')") if index.zero?
      end.server_errors.tap { handling << true && sleep(0.1) }
    end
    expect(errors).to eq([[], []])
  end

  it "starts on the harness after a test that visits another page" do
    run_test { |page| page.goto("/profile") }
    run_test { |page| expect(page.url).to end_with("/__prova__/harness") }
  end

  it "works in a process forked after the browser started" do
    skip unless Process.respond_to?(:fork)
    Prova.session.start
    reader, writer = IO.pipe
    pid = fork do
      Prova.session.begin_test("child", unit: "child")
      GC.start
      writer.write(Prova.session.mount("<p>ready</p>").inner_text)
      Prova.shutdown
    rescue StandardError => e
      writer.write(e.message)
    ensure
      exit!
    end
    writer.close
    Process.wait(pid)
    expect(reader.read).to eq("ready")
  end

  it "recovers from a crashed page" do
    skip "chrome://crash needs Chromium" unless config.browser == :chromium
    session.begin_test("crash", unit: "file")
    expect { session.page.goto("chrome://crash") }.to raise_error(Playwright::Error)
    result = session.finish_test(failed: true)
    expect(result).to have_attributes(js_errors: [], server_errors: [])
    run_test { expect(session.mount("<p>alive</p>").inner_text).to eq("alive") }
  end

  it "starts another browser if the previous one exits" do
    session.begin_test("exit", unit: "file")
    session.page.context.browser.close
    expect { session.page.evaluate("1") }.to raise_error(Playwright::Error)
    expect(session.finish_test(failed: true)).to have_attributes(js_errors: [], server_errors: [])
    run_test { expect(session.mount("<p>alive</p>").inner_text).to eq("alive") }
  end

  it "serves the app at the configured host" do
    config.server_host = "app.test"
    # Do not open a port to the network here.
    expect(Prova::Server).to receive(:new).with(Rails.application, host: "app.test").and_wrap_original { |new, app, **| new.call(app) }
    session.start
  end

  it "explains how a remote browser reaches the app" do
    closed = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
    allow_any_instance_of(Prova::Server).to receive(:base_url).and_return("http://127.0.0.1:#{closed}")
    expect { run_test { session.mount("<p>x</p>") } }.to raise_error(Prova::Error, /set PROVA_SERVER_HOST/)
  end

  it "does not start its own browser if it cannot reach the configured one" do
    config.ws_endpoint = "ws://127.0.0.1:#{TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }}"
    rendered = false
    allow(Rails.application).to receive(:call).and_wrap_original { |call, env| sleep(1) && call.call(env).tap { rendered = true } }
    expect { session.begin_test("test") }.to raise_error(StandardError)
    # Rendering the harness later would use up the sign-in of the next test.
    expect(rendered).to be(true)
    # Nothing keeps running, and the end of the test has nothing to report.
    expect(session.server).to be_nil
    expect(session.finish_test(failed: true).lines).to be_empty
  end

  it "counts what the timings add up" do
    run_test { 2.times { session.mount("<p>x</p>") } }
    expect(session.counts).to include(mount: 2, reset: 1)
    expect(session.timings[:mount]).to be_positive
  end

  it "starts its own browser if the shared one stops" do
    Dir.mktmpdir do |dir|
      config.ws_endpoint = nil
      config.artifacts_dir = dir
      server = Prova::BrowserServer.new(config)
      server.start
      session.begin_test("exit", unit: "file")
      session.mount("<p>shared</p>")
      session.page.evaluate("new Promise(done => { setTimeout(done, 20); setTimeout(() => { throw new Error('before') }) })")
      server.stop
      expect(session.finish_test(failed: false).js_errors).to match([/before/])
      run_test { expect(session.mount("<p>alive</p>").inner_text).to eq("alive") }
    end
  end

  it "restores the configured storage state for every test" do
    cookie = { name: "sid", value: "1", domain: "127.0.0.1", path: "/", expires: -1, httpOnly: false, secure: false, sameSite: "Lax" }
    config.context_options = { storageState: { cookies: [cookie], origins: [] } }
    2.times { run_test { |page| expect(page.evaluate("document.cookie")).to eq("sid=1") } }
  end

  it "does not blame a new file for a late error from the previous one" do
    run_test { nil }
    # The reset stops the timers of the test.
    session.page.evaluate("new Promise(done => { setTimeout(done, 20); setTimeout(() => { throw new Error('late') }) })")
    expect(run_test(unit: "another file") { nil }.js_errors).to be_empty
  end

  it "does not let a pending request navigate the next test" do
    allow_any_instance_of(TodosController).to receive(:index) { |controller| sleep(0.05) && controller.head(:ok) }
    3.times do
      run_test do |page|
        root = session.mount("<p>ready</p>")
        page.wait_for_timeout(80)
        expect(root.inner_text).to eq("ready")
        page.evaluate("void fetch('/todos').then(() => { location.href = '/up' })")
      end
    end
  end

  it "opens the context with the configured options" do
    config.context_options = { locale: "ja-JP", timezoneId: "Asia/Tokyo", colorScheme: "dark" }
    run_test do |page|
      expect(page.evaluate("[navigator.language, Intl.DateTimeFormat().resolvedOptions().timeZone, " \
                           "matchMedia('(prefers-color-scheme: dark)').matches]")).to match([start_with("ja"), "Asia/Tokyo", true])
    end
  end

  it "adds the options of a test to those of the configuration until a test has others" do
    config.context_options = { locale: "ja-JP" }
    state = "[navigator.language.slice(0, 2), Intl.DateTimeFormat().resolvedOptions().timeZone === 'Pacific/Auckland', innerWidth]"
    phone = { timezoneId: "Pacific/Auckland", viewport: { width: 390, height: 844 } }
    pages = [nil, phone, phone, {}].map do |options|
      session.context_options = options
      run_test { |page| expect(page.evaluate(state)).to eq(["ja", *(options.present? ? [true, 390] : [false, 1280])]) }
      session.page
    end
    expect(pages[1]).to equal(pages[2])
  end

  it "says for each test why the browser does not take its context options" do
    2.times do
      expect do
        session.context_options = { colorScheme: "no such scheme" }
        run_test { nil }
      end.to raise_error(Playwright::Error, /colorScheme/)
    end
    session.context_options = nil
    run_test { expect(session.mount("<p>x</p>").inner_text).to eq("x") }
  end

  { "a key" => ->(page) { page.keyboard.down("Shift") }, "a mouse button" => ->(page) { page.mouse.down } }.each do |name, hold|
    it "releases #{name} that a test holds down" do
      run_test { |page| hold.call(page) }
      run_test(unit: "another file") do |page|
        root = session.mount('<button onpointermove="this.textContent = [event.shiftKey, event.buttons]">x</button>')
        root.get_by_role("button").hover
        page.wait_for_function("document.querySelector('button').textContent !== 'x'")
        expect(root.get_by_role("button").inner_text).to eq("false,0")
      end
    end
  end

  {
    "an interval" => "setInterval(change, 5)",
    "a chain of timeouts" => "(function next() { change(); setTimeout(next, 5) })()",
    "a timeout" => "setTimeout(change, 80)",
    "an animation" => "(function next() { change(); requestAnimationFrame(next) })()"
  }.each do |name, start|
    it "does not run #{name} in the next test" do
      run_test do |page|
        session.mount("<p></p>")
        page.evaluate("() => { const change = () => document.querySelector('p')?.append('late'); #{start} }")
      end
      run_test do |page|
        text = session.mount("<p>next</p>")
        page.wait_for_timeout(120)
        expect(text.inner_text).to eq("next")
      end
    end
  end

  it "keeps the page after timers that ran or that the test stopped" do
    run_test do |page|
      session.mount("<p></p>")
      page.evaluate(<<~JS)
        () => {
          window.kept = true;
          clearTimeout(setTimeout(() => {}, 9999));
          clearInterval(setInterval(() => {}, 5));
          clearTimeout(setInterval(() => {}, 5));
          cancelAnimationFrame(requestAnimationFrame(() => {}));
          return new Promise((done) => setTimeout(() => requestAnimationFrame(() => setTimeout(done))));
        }
      JS
    end
    run_test { |page| expect(page.evaluate("window.kept")).to be(true) }
  end

  it "keeps the page for a test that only types" do
    run_test { |page| page.evaluate("window.kept = true") && page.keyboard.press("Shift") }
    run_test { |page| expect(page.evaluate("window.kept")).to be(true) }
  end

  it "opens another page in Chromium after many loads" do
    stub_const("Prova::Session::LOADS_PER_CONTEXT", 3)
    pages = []
    7.times do |index|
      run_test(unit: "file #{index}") do |page|
        pages << page
        expect(session.mount("<p>#{index}</p>").inner_text).to eq(index.to_s)
      end
    end
    expect(pages.uniq.size).to eq(config.browser == :chromium ? 3 : 1)
    expect(session.page.context.browser.contexts.size).to eq(1)
  end

  it "keeps the page when a test leaves browser settings alone" do
    run_test { |page| page.viewport_size = { width: 300, height: 300 } }
    run_test { |page| page.evaluate("window.kept = true") }
    run_test { |page| expect(page.evaluate("window.kept")).to be(true) }
  end

  it "keeps browser settings when isolation is none" do
    run_test(isolation: :none) { |page| page.viewport_size = { width: 300, height: 300 } }
    run_test(isolation: :none) { |page| expect(page.evaluate("innerWidth")).to eq(300) }
  end

  {
    "a Turbo visit" => ->(_) { session.mount('<a href="/todos">Todos</a>').get_by_role("link").click },
    "the response to a form" => lambda do |_|
      session.mount('<form action="/todos" method="post"><button>Send</button></form>').get_by_role("button").click
    end,
    "another page" => ->(page) { page.goto("/up") }
  }.each do |name, visit|
    it "keeps the browser page after a test that shows #{name}" do
      first = nil
      run_test do |page|
        first = page
        instance_exec(page, &visit)
        page.wait_for_function("() => !document.querySelector('#prova-root')")
      end
      run_test do |page|
        expect(page).to be(first)
        expect(session.mount("<p>next</p>").inner_text).to eq("next")
        expect(page.url).to end_with("/__prova__/harness")
      end
    end
  end

  ["location.href = '/up'", "Turbo.visit('/up')"].each do |navigation|
    it "does not let #{navigation} reach the next test" do
      8.times do |index|
        result = run_test do |page|
          expect(session.mount("<p>#{index}</p>").inner_text).to eq(index.to_s)
          page.evaluate("void (#{navigation})")
        rescue Playwright::Error => e
          # On a busy machine, the page can go away before it answers.
          raise unless e.message.include?("Execution context was destroyed")
        end
        expect(result).to have_attributes(js_errors: [], server_errors: [])
      end
    end
  end

  it "knows that Turbo is about to load another page" do
    # Keep this page until it has answered.
    allow(Rails.application).to receive(:call).and_wrap_original do |call, env|
      sleep 0.3 if env["PATH_INFO"] == "/up" && !env["HTTP_X_TURBO_REQUEST_ID"]
      call.call(env)
    end
    state = nil
    run_test do |page|
      session.mount("<p>x</p>")
      page.evaluate("document.addEventListener('turbo:reload', () => __prova__.reset().then((state) => console.log(state)))")
      state = page.expect_console_message(predicate: ->(message) { message.text.match?(/\A(leaving|changed|null)\z/) }) { page.evaluate("Turbo.visit('/up')") }.text
    end
    expect(state).to eq("leaving")
  end

  it "opens another page if a navigation of the test interrupts the reset" do
    result = run_test do |page|
      session.mount("<p>first</p>")
      page.viewport_size = { width: 300, height: 300 }
      allow(page).to receive(:goto).and_raise(Playwright::Error.new(message: "Navigation is interrupted by another navigation"))
    end
    expect(result).to have_attributes(js_errors: [], server_errors: [])
    run_test { expect(session.mount("<p>next</p>").inner_text).to eq("next") }
  end

  it "reports JavaScript errors from popups with a stack trace" do
    result = run_test do |page|
      popup = page.expect_popup { page.evaluate("void window.open('/up')") }
      popup.evaluate("() => { setTimeout(function explode() { throw new Error('from popup') }) }")
      popup.wait_for_timeout(50)
    end
    expect(result.js_errors.join).to match(/from popup.*explode/m)
  end

  it "shows the message of a JavaScript error once and only the start of its stack" do
    result = run_test do |page|
      page.evaluate(<<~JS)
        () => new Promise(done => {
          const dive = (depth) => { if (depth) dive(depth - 1); else throw new Error("first line\\nsecond line") }
          setTimeout(done, 20)
          setTimeout(() => dive(9))
        })
      JS
    end
    lines = result.js_errors.first.lines(chomp: true)
    expect(lines.first(2)).to eq(["first line", "second line"])
    expect(lines.drop(2)).to match(Array.new(5) { /\A\s+at dive/ })
  end

  it "reports each error that Stimulus catches in a controller once" do
    result = run_test do
      root = session.mount('<button data-controller="broken" data-action="broken#act" data-broken-on-connect-value="true">x</button>')
      root.get_by_role("button").click
    end
    expect(result.js_errors).to match([/broken connect/, /broken action/])
    expect(result.js_errors).to all(match(/\A.+\n +at .*broken_controller/))
    expect(result.js_errors.map { |error| error.lines(chomp: true).tally.values.max }).to eq([1, 1])
  end

  {
    "window.onerror" => "window.onerror = () => {}",
    "the error handler of Stimulus" => "Stimulus.handleError = (error) => console.warn(error.message)",
    "the error handler with one that calls it" =>
      "const handler = Stimulus.handleError; Stimulus.handleError = (...args) => { console.warn('own'); handler(...args); }"
  }.each do |name, script|
    it "reports the errors of a controller if the app replaces #{name}" do
      result = run_test(isolation: :test) do |page|
        page.evaluate("() => { #{script} }")
        session.mount('<button data-controller="broken" data-action="broken#act">x</button>').get_by_role("button").click
      end
      expect(result.js_errors).to match([/broken action/])
    end
  end

  it "does not wait for a browser that takes long to close" do
    run_test { |page| page.evaluate("void 0") }
    allow(session.page.context.browser).to receive(:close) { sleep }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect { session.stop }.not_to output.to_stderr
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
  end

  it "reports the error of a Turbo Stream" do
    result = run_test do
      session.mount('<p id="a">x</p>')
      session.render_stream('<turbo-stream action="remvoe" target="a"></turbo-stream>')
    end
    expect(result.js_errors).to match([/remvoe.*unknown action/])
  end

  it "ignores the JavaScript errors that the configuration names" do
    session.config.ignore_js_errors = ["https://cdn.example.com/", /\Aknown/]
    result = run_test do |page|
      page.route("https://cdn.example.com/tag.js", lambda do |route, _request|
        route.fulfill(contentType: "text/javascript", body: "function track() { throw new Error('tag') }\ntrack()")
      end)
      session.mount(<<~HTML)
        <script src="https://cdn.example.com/tag.js"></script>
        <script>throw new Error("known problem")</script>
        <script>throw new Error("not known")</script>
      HTML
      page.evaluate("new Promise((resolve) => setTimeout(resolve, 50))")
    end
    expect(result.js_errors).to match([/\Anot known/])
  ensure
    session.config.ignore_js_errors = []
  end

  it "ignores the notice of a ResizeObserver that changes the size again" do
    result = run_test do |page|
      session.mount(<<~HTML)
        <div id="box" style="height: 20px"></div>
        <script>
          new ResizeObserver(([{ target }]) => {
            if (target.offsetHeight < 30) target.style.height = `${target.offsetHeight + 1}px`
          }).observe(document.getElementById("box"))
        </script>
      HTML
      page.wait_for_function("document.getElementById('box').offsetHeight === 30")
    end
    expect(result.js_errors).to be_empty
  end

  it "says that a layout without a yield shows nothing" do
    result = run_test { session.mount("<p>x</p>", navigate: true, layout: "empty") }
    expect(result.server_errors.map(&:message)).to eq(["#prova-root is missing. Check that the layout yields its content"])
  end

  it "mounts a component that leaves the page or replaces the body" do
    result = run_test do |page|
      session.mount("<form action='/up'></form><script>document.forms[0].submit()</script>", navigate: true)
      page.wait_for_url(%r{/up})
      session.mount("<script>document.body.innerHTML = '<p>new</p>'</script>", navigate: true)
      expect(page.locator("p").inner_text).to eq("new")
    end
    expect(result.server_errors).to be_empty
  end

  it "reports a harness that fails to render once" do
    allow(Prova.config).to receive(:layout).and_return("missing")
    session.begin_test("test", unit: "file")
    expect { session.mount("<p>x</p>") }.to raise_error(Prova::Error, %r{no layouts/missing.*--layout.*Phlex})
    expect(session.finish_test(failed: true).server_errors).to be_empty
    allow(Prova.config).to receive(:layout).and_call_original
    run_test { expect(session.mount("<p>next</p>").inner_text).to eq("next") }
  end

  it "says how to replace a layout that needs a signed-in user" do
    user = nil
    allow_any_instance_of(ActionView::Base).to receive(:stylesheet_link_tag) { user.name }
    session.begin_test("test", unit: "file")
    expect { session.mount("<p>x</p>") }.to raise_error(ActionView::Template::Error, /for nil/)
    expect(session.finish_test(failed: true).notes.grep(/--layout/).size).to eq(1)
    user = Struct.new(:name).new("")
    expect(run_test(failed: true) { session.mount("<p>x</p>") }.notes).to be_empty
  end

  it "does not blame the user for another failure of the layout" do
    allow_any_instance_of(ActionView::Base).to receive(:stylesheet_link_tag).and_raise("The asset was not found")
    session.begin_test("test", unit: "file")
    expect { session.mount("<p>x</p>") }.to raise_error(ActionView::Template::Error, /asset/)
    expect(session.finish_test(failed: true).notes.grep(/--layout/)).to be_empty
  end

  %i[test context].each do |isolation|
    it "does not leave the state of a test with isolation #{isolation} to the next test" do
      run_test(isolation: isolation) { |page| page.evaluate("() => { window.left = 1 }") }
      run_test { |page| expect(page.evaluate("window.left ?? null")).to be_nil }
    end
  end

  it "does not show the component of the last test when it loads the page again" do
    run_test(isolation: :test) { session.mount("<p>last</p>") }
    run_test(isolation: :test) { |page| expect(page.locator("#prova-root").inner_html).to eq("") }
  end

  it "warns once if Turbo drops the response to a form because the layouts have different assets" do
    respond = lambda do |page, status|
      page.route("**/up", lambda { |route, _request|
        route.fulfill(status: status, contentType: "text/html", body: '<head><link rel="stylesheet" href="/other.css" data-turbo-track="reload"></head><h1>up</h1>')
      })
    end
    visit = lambda do |page|
      respond.(page, 200)
      session.mount('<a href="/up">Up</a>').get_by_role("link").click
      page.locator("h1").wait_for
    end
    submit = lambda do |page|
      respond.(page, 422)
      root = session.mount('<form action="/up" method="post"><button>Send</button></form>')
      page.expect_event("load") { root.get_by_role("button").click }
    end
    # The browser loads the page of the link as usual.
    expect { run_test(&visit) }.not_to output(/data-turbo-track/).to_stderr
    expect { run_test(&submit) }.to output(/\[prova\].*data-turbo-track/).to_stderr
    expect { run_test(&submit) }.not_to output(/data-turbo-track/).to_stderr
  end

  describe "a setup that is not complete" do
    let(:config) do
      Prova::Configuration.new.tap do |config|
        config.artifacts_dir = @dir
        config.ws_endpoint = nil
      end
    end

    around do |example|
      env = ENV.to_h
      Dir.mktmpdir { |dir| (@dir = dir) && example.run }
    ensure
      ENV.replace(env)
    end

    def driver(version)
      File.write("#{@dir}/package.json", JSON.generate(version: version))
      File.write("#{@dir}/cli.js", "#!/usr/bin/env node\nrequire(#{File.expand_path("node_modules/playwright/cli.js").to_json})", perm: 0o755)
      config.playwright_cli = "#{@dir}/cli.js"
    end

    it "says how to install the npm package" do
      config.playwright_cli = "#{@dir}/missing"
      expect { session.start }.to raise_error(Prova::Error, /missing\. Run npm install/)
    end

    it "says how to install the browser" do
      ENV["PLAYWRIGHT_BROWSERS_PATH"] = @dir
      expect { session.start }.to raise_error(Prova::Error, /npx playwright install #{config.browser}/)
    end

    it "says that the browser server has another version" do
      TCPServer.open("127.0.0.1", 0) do |server|
        config.ws_endpoint = "ws://127.0.0.1:#{server.addr[1]}"
        answer = Thread.new { server.accept.tap { |socket| socket.write("HTTP/1.1 428 Precondition Required\r\n\r\n") } }
        expect { session.start }.to raise_error(Prova::Error, /another version.*playwright@#{Playwright::COMPATIBLE_PLAYWRIGHT_VERSION}/)
        answer.value.close
      end
    end

    it "says that Node.js is missing" do
      driver(Playwright::COMPATIBLE_PLAYWRIGHT_VERSION)
      ENV["PATH"] = @dir
      expect { session.start }.to raise_error(Prova::Error, /Node\.js/)
    end

    it "warns about another version of the npm package" do
      driver("1.2.3")
      expect { session.start }.to output(/1\.2\.3.*npm install.*playwright@#{Playwright::COMPATIBLE_PLAYWRIGHT_VERSION}/).to_stderr
    end

    it "does not warn about another patch version of the npm package" do
      driver(Playwright::COMPATIBLE_PLAYWRIGHT_VERSION.sub(/\d+\z/, "99"))
      expect { session.start }.not_to output.to_stderr
    end
  end

  it "keeps warnings on when the first requests read their sessions at once" do
    verbose = $VERBOSE
    run_test { nil }
    serializer = ActiveSupport::Messages::SerializerWithFallback::SERIALIZERS[:message_pack]
    forget = -> { serializer.remove_instance_variable(:@available) if serializer.instance_variable_defined?(:@available) }
    forget.call
    allow(serializer).to receive(:require) { sleep(0.05) && raise(LoadError) }
    Array.new(2) { |index| Thread.new { sleep(index * 0.02) && serializer.dumped?("x") } }.each(&:join)
    expect($VERBOSE).to eq(verbose)
  ensure
    $VERBOSE = verbose
    forget.call
  end

  it "warns once about a component mounted outside of a test" do
    session.start.mount("<p>early</p>")
    expect { run_test { session.mount("<p>in time</p>") } }.to output(/\A\[prova\] .*before\(:all\).*\n\z/).to_stderr
    expect { run_test { session.mount("<p>in time</p>") } }.not_to output.to_stderr
  end

  it "says that Rails started without Prova" do
    allow(Rails.application).to receive(:middleware).and_return([])
    expect { session.page }.to raise_error(Prova::Error, /require: false.*RAILS_ENV=test/)
  end

  it "says that the app blocks or redirects the harness" do
    answer = nil
    allow(Prova).to receive(:harness_controller).and_return(double(action: ->(env) { answer.call(env) }))
    answer = ->(_) { [403, {}, ["Blocked hosts"]] }
    expect { session.page }.to raise_error(Prova::Error, /answered 403.*config\.hosts/)
    answer = ->(_) { [302, { "location" => "/up" }, []] }
    expect { session.page }.to raise_error(Prova::Error, %r{redirected to http://\S+/up})
    allow(Rails.application.config).to receive(:force_ssl).and_return(true)
    answer = ->(env) { [301, { "location" => "https://#{env["HTTP_HOST"]}/" }, []] }
    expect { session.page }.to raise_error(Prova::Error, /force_ssl/)
  end

  it "reports script errors raised by the server" do
    allow_any_instance_of(TodosController).to receive(:index).and_raise(NotImplementedError, "not yet")
    result = run_test { |page| page.evaluate("fetch('/todos').then(response => response.status)") }
    expect(result.server_errors).to match([an_instance_of(NotImplementedError)])
  end

  it "reports errors of the server that are not StandardErrors, such as those of mocks and WebMock" do
    [RSpec::Mocks::MockExpectationError, SystemExit].each do |error|
      allow_any_instance_of(TodosController).to receive(:index).and_raise(error, "unexpected")
      result = run_test { |page| page.evaluate("fetch('/todos').then(response => response.status)") }
      expected = error == SystemExit ? Prova::Error : error
      expect(result.server_errors).to match([an_instance_of(expected)])
    end
  end

  it "keeps the artifacts of failing tests with the same name in different files" do
    config.artifacts_dir = @browser_dir
    first, second = %w[a_spec.rb b_spec.rb].map do |unit|
      run_test(unit: unit, failed: true) { session.mount(unit) }.artifacts.grep(/dom\.html/).first
    end
    expect([first, second].map { |path| File.read(path) }).to eq(%w[a_spec.rb b_spec.rb])
  end

  it "removes the artifacts of a test when it runs again, and keeps those of the others" do
    config.artifacts_dir = @browser_dir
    fixed, broken = ["fixed", "broken"].map { |name| run_test(name, failed: true) { session.mount(name) }.artifacts }
    session.stop
    again = described_class.new(config)
    again.begin_test("fixed", unit: "file")
    again.finish_test(failed: false)
    expect(fixed.map { |path| File.exist?(path) }).to all(be(false))
    expect(broken.map { |path| File.exist?(path) }).to all(be(true))
  ensure
    again&.stop
  end

  it "keeps the artifacts of failing tests with the same name in one file, such as those of a shared group" do
    config.artifacts_dir = @browser_dir
    config.trace = :on
    saved = %w[first second].map { |html| run_test("is shared/#{"x" * 90}", failed: true) { session.mount(html) }.artifacts }
    first, second = saved.map { |paths| paths.map { |path| File.basename(File.dirname(path)) }.uniq }
    expect(first).to match([/\Ais_shared_x{50}-\h{10}\z/])
    expect(second).to eq(["#{first.first}-2"])
    expect(saved.map { |paths| File.read(paths.grep(/dom\.html/).first) }).to eq(%w[first second])
  end

  it "saves a trace of every test on request" do
    config.trace = :on
    saved = [false, true].map { |failed| run_test("failed: #{failed}", failed: failed) { session.mount("<p>x</p>") }.artifacts }
    expect(saved.map { |paths| paths.map { |path| File.basename(path) } }).to eq([["trace.zip"], ["failure.png", "dom.html", "trace.zip"]])
    expect(saved.flatten.map { |path| File.size(path) }).to all(be_positive)
  end

  it "works in an app without Active Job and Action Cable" do
    session.start
    %w[ActiveJob ActionCable].each { |name| hide_const(name) }
    2.times { run_test(failed: true, isolation: :context) { expect(session.mount("<p>x</p>").inner_text).to eq("x") } }
  end

  it "reads source maps once for all failing tests" do
    expect(Prova::SourceMap).to receive(:new).once.and_call_original
    results = Array.new(2) { run_test { |page| page.evaluate("new Promise(done => { setTimeout(done, 20); setTimeout(() => { throw new Error('late') }) })") } }
    expect(results.map { |result| result.js_errors.size }).to eq([1, 1])
  end

  it "reports an error in each test that repeats it" do
    fail_in = {
      "script" => "setTimeout(() => { throw new Error('again') })",
      "promise" => "void Promise.reject(new Error('again'))"
    }
    fail_in.each do |name, code|
      results = Array.new(3) { run_test(name) { |page| page.evaluate("new Promise(done => { setTimeout(done, 20); #{code} })") } }
      expect(results.map { |result| result.js_errors.size }).to eq([1, 1, 1]), name
    end
  end

  it "says once why Stimulus could not load a controller" do
    log = "console.error('Failed to register controller: typo (controllers/typo_controller)', new TypeError('no such file'))"
    reason = " TypeError: no such file" unless ENV["PROVA_BROWSER"] == "firefox"
    expect { 2.times { run_test { |page| page.evaluate(log) } } }
      .to output("[prova] Failed to register controller: typo (controllers/typo_controller)#{reason}\n").to_stderr
  end

  it "saves the open shadow roots of a failing test" do
    Dir.mktmpdir do |dir|
      config.artifacts_dir = dir
      card = '<x-card><template shadowrootmode="open"><x-icon><template shadowrootmode="open"><i>nested</i></template></x-icon></template></x-card>'
      result = run_test(failed: true) { session.mount(card) }
      dom = File.read(result.artifacts.grep(/dom\.html/).first)
      # Chromium adds this attribute to a nested root.
      expect(dom.gsub(' shadowrootcustomelementregistry=""', "")).to eq(card)
    end
  end

  it "saves the console after a failing test closes the page" do
    Dir.mktmpdir do |dir|
      config.artifacts_dir = dir
      result = nil
      expect do
        result = run_test(failed: true) do |page|
          page.evaluate("console.log('hint')")
          page.close
        end
      end.not_to output.to_stderr
      expect(result.artifacts.map { |path| File.basename(path) }).to eq(["console.log"])
    end
  end

  it "saves the console of the failing test only" do
    Dir.mktmpdir do |dir|
      config.artifacts_dir = dir
      run_test("passing") { |page| page.evaluate("console.log('earlier')") }
      result = run_test("failing", failed: true) { |page| page.evaluate("console.warn('look here')") }
      log = result.artifacts.find { |path| path.end_with?("console.log") }
      expect(File.read(log)).to include("[warning] look here")
      expect(File.read(log)).not_to include("earlier")
    end
  end

  it "keeps the console of a failing test if it cannot take a screenshot" do
    paths = nil
    expect do
      paths = run_test(failed: true) do |page|
        page.evaluate("console.warn('look here')")
        allow(page).to receive(:screenshot).and_raise(Playwright::Error.new(message: "no screenshot"))
      end.artifacts
    end.to output(/Could not save failure artifacts: .*no screenshot/).to_stderr
    expect(paths.map { |path| File.basename(path) }).to eq(["console.log"])
  end

  it "shows the first errors in the console of a failing test" do
    Dir.mktmpdir do |dir|
      config.artifacts_dir = dir
      script = "console.warn('fine'); [1, 1, 2, 3, 4].forEach(n => console.error(`broken ${n}\\nmore`))"
      failing = run_test(failed: true) { |page| page.evaluate(script) }
      expect(failing.lines.grep(/Console error/)).to match([/ broken 1\b/, / broken 2\b/, / broken 3\b/])
      expect(run_test { |page| page.evaluate(script) }.lines).to be_empty
    end
  end

  it "shows the message of an error that Stimulus logs" do
    config.artifacts_dir = @browser_dir
    result = run_test(failed: true) { |page| page.evaluate("console.error('%s\\n\\n%o\\n\\n%o', 'Error connecting controller', 1, 2)") }
    expect(result.lines.grep(/Console error/)).to match([/Console error: Error connecting controller\b/])
  end

  it "saves where each line of the console comes from" do
    Dir.mktmpdir do |dir|
      config.artifacts_dir = dir
      map = { version: 3, sources: ["../../javascript/controllers/broken_controller.js"], mappings: ";;AACA" }
      script = "\n\nconsole.warn('look here')\n//# sourceMappingURL=data:application/json;base64,#{[JSON.generate(map)].pack("m0")}"
      allow(Rails.application).to receive(:call).and_wrap_original do |call, env|
        source = { "/bundle.js" => script, "/plain.js" => "   console.warn('no map')" }[env["PATH_INFO"]]
        source ? [200, { "content-type" => "text/javascript" }, [source]] : call.call(env)
      end
      result = run_test(failed: true) do |page|
        page.evaluate("console.log('evaluated')")
        load = "([tag, src]) => new Promise(done => { const el = document.createElement(tag); el.onload = el.onerror = done; el.src = src; document.body.append(el) })"
        page.evaluate(load, arg: ["script", "/bundle.js"])
        page.evaluate(load, arg: ["script", "/plain.js"])
        page.evaluate(load, arg: ["img", "/none.png"])
      end
      log = File.read(result.artifacts.grep(/console\.log/).first)
      expect(log).to include("[log] evaluated\n", "[warning] look here (app/javascript/controllers/broken_controller.js:2:1)\n")
      # Browsers point at "warn" or at the parenthesis.
      expect(log).to match(%r{\[warning\] no map \(http://[^/]+/plain\.js:1:(12|16)\)$})
      # Firefox does not log files that it cannot load.
      expect(log).to match(%r{404 \(Not Found\) \(http://[^/]+/none\.png\)$}) unless ENV["PROVA_BROWSER"] == "firefox"
    end
  end

  it "retains errors raised during reset and clears them before the next test" do
    Dir.mktmpdir do |dir|
      config = Prova::Configuration.new
      config.artifacts_dir = dir
      config.trace = :retain_on_failure
      session = described_class.new(config)

      session.begin_test("disconnect")
      session.mount <<~HTML
        <script>
          customElements.define("broken-widget", class extends HTMLElement {
            disconnectedCallback() { throw new Error("during reset") }
          })
        </script>
        <broken-widget></broken-widget>
      HTML
      result = session.finish_test(failed: false)
      expect(result.js_errors.join).to include("during reset")
      expect(result.artifacts.map { |path| File.basename(path) }).to eq(["trace.zip"])

      session.begin_test("clean")
      clean = session.finish_test(failed: false)
      expect(clean.js_errors).to be_empty
      expect(clean.artifacts).to be_empty

      config.fail_on_js_errors = false
      session.begin_test("ignored")
      session.mount '<script>throw new Error("ignored error")</script>'
      ignored = session.finish_test(failed: false)
      expect(ignored.js_errors.join).to include("ignored error")
      expect(ignored.artifacts).to be_empty
    ensure
      session&.stop
    end
  end
end
