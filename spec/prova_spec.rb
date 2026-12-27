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

  it "rejects invalid browser, isolation and trace settings" do
    config = Prova::Configuration.new
    expect { config.browser = :unknown }.to raise_error(ArgumentError, /browser/)
    expect { config.isolation = :unknown }.to raise_error(ArgumentError, /isolation/)
    expect { config.trace = :unknown }.to raise_error(ArgumentError, /trace/)
  end
end
