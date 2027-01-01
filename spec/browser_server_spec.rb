# frozen_string_literal: true

require "tmpdir"
require "prova/browser_server"

RSpec.describe Prova::BrowserServer do
  let(:config) { Prova::Configuration.new }
  let(:server) { described_class.new(config) }

  around do |example|
    Dir.mktmpdir do |dir|
      # The directory does not exist yet.
      config.artifacts_dir = File.join(dir, "prova")
      example.run
    ensure
      server.stop
    end
  end

  it "shares a live endpoint across invocations and stops it without signalling a PID" do
    endpoint = server.start
    expect(endpoint).to match(%r{\Aws://127\.0\.0\.1:\d+/})
    expect(server.started_endpoint).to eq(endpoint)
    # Ctrl-C in the terminal does not reach the browser.
    pid = JSON.parse(File.read(File.join(config.artifacts_dir, "browser.json"))).fetch("pid")
    expect(Process.getpgid(pid)).not_to eq(Process.getpgrp)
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

  it "does not use a browser from before an update" do
    server.start
    stub_const("Playwright::VERSION", "0.0.1")
    expect(server.endpoint).to be_nil
    expect { server.start }.to raise_error(Prova::Error, /stop.*another version/)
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
    expect(File).not_to exist(File.join(config.artifacts_dir, "browser.json"))
  end

  it "says so if the server ends without an answer" do
    FileUtils.mkdir_p(config.artifacts_dir)
    node = File.join(config.artifacts_dir, "node")
    File.write(node, "#!/bin/sh\n")
    File.chmod(0o755, node)
    path = ENV.fetch("PATH")
    ENV["PATH"] = "#{config.artifacts_dir}:#{path}"
    expect { server.start }.to raise_error(Prova::Error, /failed to start/)
  ensure
    ENV["PATH"] = path
  end

  it "starts one browser for two processes that ask at once" do
    servers = Array.new(2) { described_class.new(config) }
    endpoints = servers.map { |one| Thread.new { one.start } }.map(&:value)
    expect(endpoints.uniq.size).to eq(1)
    expect(servers.filter_map(&:started_endpoint).size).to eq(1)
  end

  it "ignores and replaces a stale file even if another process has reused the PID" do
    server.start
    path = File.join(config.artifacts_dir, "browser.json")
    metadata = JSON.parse(File.read(path))
    server.stop
    expect(File).not_to exist(path)

    stale = JSON.generate(metadata.merge("pid" => Process.pid, "note" => "This makes the old file longer than the new one"))
    File.write(path, stale)
    expect(server.endpoint).to be_nil
    server.stop
    expect(File).not_to exist(path)

    File.write(path, stale)
    endpoint = server.start
    expect(server.endpoint).to eq(endpoint)
  end
end
