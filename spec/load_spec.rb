# frozen_string_literal: true

RSpec.describe "Loading Prova" do
  it "leaves the browser client and server out of tests that do not use them" do
    script = <<~RUBY
      require "prova"
      require "prova/minitest"
      puts $LOADED_FEATURES.grep(%r{/playwright\\.rb|/puma/server\\.rb|/chunky_png\\.rb})
      Prova::Session
      puts defined?(Playwright) && "loaded on demand"
    RUBY
    output = IO.popen([RbConfig.ruby, "-e", script], err: %i[child out], &:read)
    expect(output).to eq("loaded on demand\n")
  end
end
