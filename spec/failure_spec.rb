# frozen_string_literal: true

require "open3"
require "tmpdir"

RSpec.describe "Browser failure reporting" do
  it "reports browser and server errors and saves the failing DOM, screenshot and trace" do
    Dir.mktmpdir do |dir|
      env = { "PROVA_TRACE" => "retain_on_failure", "PROVA_TEST_ARTIFACTS" => dir }
      output, status = Open3.capture2e(env, RbConfig.ruby, Gem.bin_path("rspec-core", "rspec"), "spec/fixtures/failing.rb")
      expect(status.exitstatus).to eq(1), output
      expect(output).to include("5 examples, 5 failures", "Locator expected to have text '99'", "Actual value 1",
                                "Prova::JavaScriptError", "notDefinedFunction", "boom from server", "boom from channel",
                                "todos_controller.rb:3", "Playwright::TimeoutError", "Timeout 300ms exceeded")
      %w[failure.png dom.html trace.zip].each do |name|
        files = Dir.glob("#{dir}/*/#{name}")
        expect(files.length).to eq(5), output
        files.each do |path|
          expect(File.size(path)).to be_positive
          expect(output).to include(path)
        end
      end
    end
  end
end
