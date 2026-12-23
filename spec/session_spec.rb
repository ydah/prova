# frozen_string_literal: true

require "rails_helper"
require "tmpdir"

RSpec.describe Prova::Session do
  let(:config) { Prova::Configuration.new }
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
    "clock" => [->(page) { page.clock.install(time: Time.at(0)) }, "Date.now() < 1e12", false],
    "popups" => [->(page) { page.expect_popup { page.evaluate("void window.open('/up')") } }, "window.closed", false]
  }.each do |name, (change, expression, expected)|
    it "does not leak #{name} into the next file" do
      run_test { |page| change.call(page) }
      run_test(unit: "another file") do |page|
        expect(page.evaluate(expression)).to eq(expected)
        expect(page.context.pages.length).to eq(1)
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

  it "keeps the page when a test leaves browser settings alone" do
    run_test { |page| page.evaluate("window.kept = true") }
    run_test { |page| expect(page.evaluate("window.kept")).to be(true) }
  end

  it "keeps browser settings when isolation is none" do
    run_test(isolation: :none) { |page| page.viewport_size = { width: 300, height: 300 } }
    run_test(isolation: :none) { |page| expect(page.evaluate("innerWidth")).to eq(300) }
  end

  ["location.href = '/up'", "Turbo.visit('/up')"].each do |navigation|
    it "does not let #{navigation} reach the next test" do
      8.times do |index|
        result = run_test do |page|
          expect(session.mount("<p>#{index}</p>").inner_text).to eq(index.to_s)
          page.evaluate("void (#{navigation})")
        end
        expect(result).to have_attributes(js_errors: [], server_errors: [])
      end
    end
  end

  it "reports JavaScript errors from popups with a stack trace" do
    result = run_test do |page|
      popup = page.expect_popup { page.evaluate("void window.open('/up')") }
      popup.evaluate("() => { setTimeout(function explode() { throw new Error('from popup') }) }")
      popup.wait_for_timeout(50)
    end
    expect(result.js_errors.join).to match(/from popup.*explode/m)
  end

  it "reports each error that Stimulus catches in a controller once" do
    result = run_test do
      root = session.mount('<button data-controller="broken" data-action="broken#act" data-broken-on-connect-value="true">x</button>')
      root.get_by_role("button").click
    end
    expect(result.js_errors).to match([/broken connect/, /broken action/])
    # WebKit sends the location of the second throw instead of the original stack.
    expect(result.js_errors).to all(include("broken_controller")) unless config.browser == :webkit
  end

  it "reports script errors raised by the server" do
    allow_any_instance_of(TodosController).to receive(:index).and_raise(NotImplementedError, "not yet")
    result = run_test { |page| page.evaluate("fetch('/todos').then(response => response.status)") }
    expect(result.server_errors).to match([an_instance_of(NotImplementedError)])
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
