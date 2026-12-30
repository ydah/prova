# frozen_string_literal: true

RSpec.describe "Loading Prova" do
  it "leaves the browser client and server out of tests that do not use them" do
    script = <<~RUBY
      require "prova"
      require "prova/minitest"
      puts $LOADED_FEATURES.grep(%r{/playwright\\.rb|/puma/server\\.rb})
      Prova::Session
      puts defined?(Playwright) && "loaded on demand"
    RUBY
    output = IO.popen([RbConfig.ruby, "-e", script], err: %i[child out], &:read)
    expect(output).to eq("loaded on demand\n")
  end

  it "gives the parent of parallel Minitest workers the classes of their errors" do
    script = 'require "prova/minitest"; Class.new(Prova::TestCase); puts Playwright::TimeoutError, Playwright::AssertionError'
    output = IO.popen([RbConfig.ruby, "-e", script], err: %i[child out], &:read)
    expect(output).to eq("Playwright::TimeoutError\nPlaywright::AssertionError\n")
  end

  it "takes a timeout before Rails loads" do
    script = 'require "prova"; Prova.config.expect_timeout = 5; puts Prova.config.expect_timeout'
    output = IO.popen([RbConfig.ruby, "-e", script], err: %i[child out], &:read)
    expect(output).to eq("5\n")
  end

  it "checks the text of locators before the first expectation" do
    script = 'require "prova"; Prova::Session; Object.new.extend(Playwright::LocatorUtils).get_by_text(5)'
    output = IO.popen([RbConfig.ruby, "-e", script], err: %i[child out], &:read)
    expect(output).to include("Expected the text to find to be a string or regexp, got 5")
  end
end
