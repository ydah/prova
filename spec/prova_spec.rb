# frozen_string_literal: true

RSpec.describe Prova do
  it "isolates browser tests by file by default" do
    original = ENV.delete("PROVA_ISOLATION")
    expect(Prova::Configuration.new.isolation).to eq(:file)
  ensure
    ENV["PROVA_ISOLATION"] = original
  end

  it "shows the browser with HEADED=1 or HEADED=true" do
    original = ENV.fetch("HEADED", nil)
    headless = ["1", "true", "0", "", nil].map do |value|
      ENV["HEADED"] = value
      Prova::Configuration.new.headless
    end
    expect(headless).to eq([false, false, true, true, true])
  ensure
    ENV["HEADED"] = original
  end

  it "uses the defaults for empty environment variables" do
    names = %w[PROVA_BROWSER PROVA_CHANNEL PROVA_EXECUTABLE_PATH PLAYWRIGHT_CLI PROVA_WS_ENDPOINT PROVA_SERVER_HOST PROVA_ISOLATION PROVA_TRACE]
    original = ENV.to_h.slice(*names)
    settings = [nil, ""].map do |value|
      names.each { |name| ENV[name] = value }
      config = Prova::Configuration.new
      names.map { |name| config.public_send(name.downcase.delete_prefix("prova_")) }
    end
    expect(settings.uniq.size).to eq(1)
  ensure
    names.each { |name| ENV[name] = original[name] }
  end

  it "has the defaults that the README shows" do
    names = %w[PROVA_BROWSER PROVA_ISOLATION PROVA_TRACE]
    original = ENV.to_h.slice(*names)
    names.each { |name| ENV.delete(name) }
    code = File.read(File.expand_path("../README.md", __dir__))[/^Prova\.configure do \|config\|\n(  config\.browser = .*?)^end/m, 1]
    settings = code.scan(/^  config\.(\w+) =/).flatten - ["context_options"]
    shown = Prova::Configuration.new.tap { |config| binding.eval(code) }
    values = [Prova::Configuration.new, shown].map { |config| settings.to_h { |name| [name, config.public_send(name)] } }
    expect(values.first).to eq(values.last)
    expect(settings).to include("viewport", "expect_timeout", "ignore_js_errors")
    expect(Prova::Configuration.new).to have_attributes(context_options: {}, launch_args: [])
  ensure
    original.each { |name, value| ENV[name] = value }
  end

  it "documents the same on the website as in the README" do
    words = ->(text) { CGI.unescapeHTML(text).gsub(/\W+/, "") }
    page = File.read(File.expand_path("../docs/reference/index.html", __dir__))
    website = words.(page.gsub(/<[^>]+>/, ""))
    guide = File.read(File.expand_path("../README.md", __dir__))[/^## Install in a Rails app$.*(?=^## Develop Prova$)/m]
    blocks = guide.gsub(/\]\([^)]*\)/, "]").split(/^```\w*$|\n{2,}|\n(?=[-|] ?)/)
    expect(blocks.reject { |block| website.include?(words.(block)) }).to eq([])
    expect(page[/The examples use Prova (\d+(?:\.\d+)+)/, 1]).to eq(Prova::VERSION)
  end

  it "prints the timings at shutdown on request" do
    script = <<~RUBY
      require "prova"
      session = Struct.new(:timings, :counts).new({ mount: 1.5 }, { mount: 3 })
      session.define_singleton_method(:stop) { puts "stopped" }
      Prova.instance_eval { @session, @session_pid = session, Process.pid }
      2.times { Prova.shutdown }
    RUBY
    outputs = [{ "PROVA_STATS" => "1" }, { "PROVA_STATS" => nil }].map { |env| IO.popen([env, RbConfig.ruby, "-e", script], err: %i[child out], &:read) }
    expect(outputs).to match([/\[prova\] Timings\n +mount +1500\.0 ms  \(3 calls, average 500\.0 ms\)\nstopped\n\z/, "stopped\n"])
  end

  it "reads the environment variables" do
    values = { "PROVA_BROWSER" => "firefox", "PROVA_CHANNEL" => "chrome", "PROVA_EXECUTABLE_PATH" => "/bin/browser",
               "PROVA_WS_ENDPOINT" => "ws://browser", "PROVA_SERVER_HOST" => "app.test", "PROVA_ISOLATION" => "test", "PROVA_TRACE" => "on" }
    original = ENV.to_h.slice(*values.keys)
    ENV.update(values)
    config = Prova::Configuration.new
    expect(config).to have_attributes(browser: :firefox, channel: "chrome", executable_path: "/bin/browser", ws_endpoint: "ws://browser",
                                      server_host: "app.test", isolation: :test, trace: :on)
    expect(config.launch_options).to include(channel: "chrome", executablePath: "/bin/browser")
  ensure
    values.each_key { |name| ENV[name] = original[name] }
  end

  it "does not need Warden or its test helpers" do
    hide_const("Warden")
    expect(Prova::WardenSession).not_to be_pending
    stub_const("Warden::Manager", Class.new)
    expect(Prova::WardenSession).not_to be_pending
  end

  it "takes durations as timeouts" do
    require "active_support/all"
    config = Prova::Configuration.new
    config.expect_timeout = 5.seconds
    config.action_timeout = 0.25.seconds
    config.settle_timeout = 300
    expect(config).to have_attributes(expect_timeout: 5_000, action_timeout: 250, settle_timeout: 300)
  end

  it "rejects invalid browser, isolation and trace settings" do
    config = Prova::Configuration.new
    expect { config.browser = :unknown }.to raise_error(ArgumentError, /browser/)
    expect { config.isolation = :unknown }.to raise_error(ArgumentError, /isolation/)
    expect { config.trace = :unknown }.to raise_error(ArgumentError, /trace/)
  end
end
