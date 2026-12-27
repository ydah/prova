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

  it "rejects invalid browser, isolation and trace settings" do
    config = Prova::Configuration.new
    expect { config.browser = :unknown }.to raise_error(ArgumentError, /browser/)
    expect { config.isolation = :unknown }.to raise_error(ArgumentError, /isolation/)
    expect { config.trace = :unknown }.to raise_error(ArgumentError, /trace/)
  end
end
