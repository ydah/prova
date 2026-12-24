# frozen_string_literal: true

require "open3"
require "tmpdir"

RSpec.describe "Browser failure reporting" do
  it "reports browser and server errors and saves the failing DOM, screenshot and trace" do
    Dir.mktmpdir do |dir|
      env = { "PROVA_TRACE" => "retain_on_failure", "PROVA_TEST_ARTIFACTS" => dir }
      output, status = Open3.capture2e(env, RbConfig.ruby, Gem.bin_path("rspec-core", "rspec"), "spec/fixtures/failing.rb")
      expect(status.exitstatus).to eq(1), output
      expect(output).to include("7 examples, 7 failures", "Locator expected to have text '99'", "Actual value 1",
                                "Prova::JavaScriptError", "notDefinedFunction", "boom from server",
                                "boom from channel", "boom from connect", "boom on close",
                                "todos_controller.rb:3", "Playwright::TimeoutError", "Timeout 300ms exceeded")
      # The page is gone when a closing channel raises.
      { "failure.png" => 6, "dom.html" => 6, "trace.zip" => 7 }.each do |name, expected|
        files = Dir.glob("#{dir}/*/#{name}")
        expect(files.length).to eq(expected), output
        files.each do |path|
          expect(File.size(path)).to be_positive
          expect(output).to include(path)
        end
      end
    end
  end
end
