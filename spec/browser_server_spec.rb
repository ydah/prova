# frozen_string_literal: true

require "tmpdir"
require "prova/browser_server"

RSpec.describe Prova::BrowserServer do
  let(:config) { Prova::Configuration.new }
  let(:server) { described_class.new(config) }

  around do |example|
    Dir.mktmpdir do |dir|
      config.artifacts_dir = dir
      example.run
    ensure
      server.stop
    end
  end

  it "shares a live endpoint across invocations and stops it without signalling a PID" do
    endpoint = server.start
    expect(endpoint).to match(%r{\Aws://127\.0\.0\.1:\d+/})
    expect(server.started_endpoint).to eq(endpoint)
    second = described_class.new(config)
    expect(second.start).to eq(endpoint)
    expect(second.started_endpoint).to be_nil
    expect(server.endpoint).to eq(endpoint)

    config.headless = !config.headless
    expect(server.endpoint).to be_nil
    expect { server.start }.to raise_error(Prova::Error, /stop/)
    server.stop
    expect(server.endpoint).to be_nil
  end

  it "ignores malformed metadata while the launcher holds the lock" do
    server.start
    path = File.join(config.artifacts_dir, "browser.json")
    metadata = JSON.parse(File.read(path))
    [nil, 42, "ws://example.org:1234/path", "ws://127.0.0.1:1234/path/extra"].each do |endpoint|
      File.write(path, JSON.generate(metadata.merge("endpoint" => endpoint)))
      expect(server.endpoint).to be_nil
    end
    File.write(path, "null")
    expect(server.endpoint).to be_nil
  end

  it "reports a launch failure without leaving an endpoint" do
    config.executable_path = File.join(config.artifacts_dir, "missing")
    expect { server.start }.to raise_error(Prova::Error, /missing/)
    expect(server.endpoint).to be_nil
  end

  it "ignores a stale file even if another process has reused the PID" do
    path = File.join(config.artifacts_dir, "browser.json")
    File.write(path, JSON.generate(pid: Process.pid, endpoint: "ws://127.0.0.1:1/old", browser: config.browser))
    expect(server.endpoint).to be_nil
    server.stop
    expect(File).not_to exist(path)
  end
end
