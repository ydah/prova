# frozen_string_literal: true

require "open3"
require "tmpdir"

RSpec.describe "Browser failure reporting" do
  it "reports browser and server errors and saves the failing DOM, screenshot and trace" do
    Dir.mktmpdir do |dir|
      env = { "PROVA_TRACE" => "retain_on_failure", "PROVA_TEST_ARTIFACTS" => dir }
      output, status = Open3.capture2e(env, RbConfig.ruby, Gem.bin_path("rspec-core", "rspec"), "spec/fixtures/failing.rb")
      expect(status.exitstatus).to eq(1), output
      expect(output).to include("10 examples, 10 failures", "Locator expected to have text '99'", "Actual value 1",
                                "Prova::JavaScriptError", "notDefinedFunction", "boom from server",
                                "boom from channel", "boom from connect", "boom on close",
                                "todos_controller.rb:3", "Prova does not have click_on. Use for example root.get_by_role", "Playwright::TimeoutError", "Timeout 300ms exceeded")
      # The line of the test or the app is easy to find in the backtrace.
      %w[playwright-ruby-client concurrent-ruby rack puma railties].each { |name| expect(output).not_to include("/gems/#{name}-") }
      expect(output).not_to include("lib/prova/rspec.rb", "js_error_class")
      expect(output).to match(%r{# \./spec/fixtures/failing\.rb:12$})
      # The page is gone when a closing channel raises.
      { "failure.png" => 9, "dom.html" => 9, "trace.zip" => 10 }.each do |name, expected|
        files = Dir.glob("#{dir}/*/#{name}")
        expect(files.length).to eq(expected), output
        files.each do |path|
          expect(File.size(path)).to be_positive
          expect(output).to include(path)
        end
      end
    end
  end

  it "keeps the files of an example with aggregate_failures" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "aggregated.rb")
      File.write(path, <<~RUBY)
        require "#{File.expand_path("rails_helper", __dir__)}"

        RSpec.describe "aggregated", :aggregate_failures, type: :browser do
          it "fails" do
            root = mount("<p>a</p>")
            page.evaluate("console.error('boom')")
            expect(root).to have_text("b", timeout: 100)
          end
        end
      RUBY
      output, = Open3.capture2e({ "PROVA_TEST_ARTIFACTS" => dir }, RbConfig.ruby, Gem.bin_path("rspec-core", "rspec"), path)
      expect(output).to include("1 example, 1 failure", "Console error: boom", "failure.png")
    end
  end

  it "runs the teardown blocks of a Minitest test on its page" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "teardown_test.rb")
      File.write(path, <<~RUBY)
        require "test_helper"
        require "prova/minitest"

        class TeardownTest < Prova::TestCase
          teardown do
            cookies[:left] = "1"
            expect_element(page.locator(".error")).to_have_count(0, timeout: 100)
          end

          2.times do |index|
            test("shows an error \#{index}") do
              assert_nil cookies[:left]
              mount('<p class="error">Oops</p>')
            end
          end
        end
      RUBY
      output, = Open3.capture2e(RbConfig.ruby, "-Itest", path)
      expect(output).to include("2 runs, 4 assertions, 2 failures, 0 errors")
      expect(output.scan("failure.png").size).to eq(2), output
    end
  end

  it "names the line of a Minitest test that breaks JavaScript, and the replacement for a method of Capybara" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "broken_test.rb")
      File.write(path, <<~RUBY)
        require "test_helper"
        require "prova/minitest"

        class BrokenTest < Prova::TestCase
          test "breaks" do
            mount('<button onclick="missing()">x</button>').get_by_role("button").click
          end

          test("uses Capybara") { mount("<button>Save</button>").click_on("Save") }
        end
      RUBY
      output, = Open3.capture2e({ "PROVA_TEST_ARTIFACTS" => dir }, RbConfig.ruby, "-Itest", path)
      expect(output).to match(/BrokenTest#test_breaks \[.*broken_test\.rb:5\]:\nJavaScript errors on the page:/)
      expect(output).to include("[prova] Prova does not have click_on. Use for example")
    end
  end
end
