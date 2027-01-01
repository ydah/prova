# frozen_string_literal: true

require "tmpdir"
require "open3"
require "pty"
require "prova/watch"

RSpec.describe Prova::Watch do
  let(:watch) { described_class.new }
  let(:counter) { "spec/browser/widgets/counter_component_spec.rb" }
  let(:mini) { "test/browser/counter_component_test.rb" }
  let(:other) { "spec/browser/other_spec.rb" }

  around do |example|
    Dir.mktmpdir do |root|
      Dir.chdir(root) do
        [counter, mini, other].each do |path|
          FileUtils.mkdir_p(File.dirname(path))
          FileUtils.touch(path)
        end
        example.run
      end
    end
  end

  # Runs the files, and then what failed, and prints what each run returns.
  def rerun(*files, times:)
    script = "files = #{files}; #{times}.times { p files = Prova::Watch.new.send(:run_tests, files) }"
    Open3.capture2e(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", script)
  end

  it "runs the edited test alone" do
    expect(watch.targets([counter])).to eq([counter])
    expect(watch.targets([mini])).to eq([mini])
  end

  it "matches nested components, templates and Stimulus files in both suites" do
    %w[app/components/counter_component.rb app/components/counter_component.html.erb
       app/javascript/controllers/counter_controller.js].each do |file|
      expect(watch.targets([file])).to contain_exactly(counter, mini)
    end
  end

  it "matches tests that leave out the suffix of the component" do
    short = "spec/browser/counter_spec.rb"
    File.write(short, "")
    %w[app/components/counter_component.html.erb app/components/counter.rb app/javascript/controllers/counter_controller.js].each do |file|
      expect(watch.targets([file])).to contain_exactly(short, counter, mini), file
    end
  end

  it "runs everything if any edit has no match" do
    ["app/views/shared/_row.html.erb", "app/components/row_component.rb", "app/controllers/counter_controller.rb"].each do |file|
      expect(watch.targets([counter, file])).to contain_exactly(counter, mini, other), file
    end
  end

  it "runs only the tests in the given files and directories" do
    watch = described_class.new(["spec/browser/widgets/", File.expand_path(mini)])
    expect(watch.targets).to contain_exactly(counter, mini)
    expect(watch.targets(["app/views/shared/_row.html.erb"])).to contain_exactly(counter, mini)
    expect(watch.targets([other])).to eq([])
    expect(described_class.new(["spec/browser/wid"]).targets).to eq([])
  end

  it "restarts when the preloaded application changes" do
    %w[config/routes.rb lib/utils.rb Gemfile.lock].each do |file|
      expect(watch.targets([file])).to eq(:restart)
    end
  end

  it "restarts when a file changes that the app loaded at boot" do
    path = "app/models/loaded_at_boot.rb"
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "")
    expect(watch.targets([path])).to contain_exactly(counter, mini, other)
    require File.expand_path(path)
    expect(watch.targets([path])).to eq(:restart)
  end

  it "restarts when a file with a class is new or gone" do
    path = "app/components/row_component.rb"
    FileUtils.mkdir_p(File.dirname(path))
    watch.targets
    File.write(path, "")
    expect(watch.targets([path])).to eq(:restart)
    watch = described_class.new
    expect(watch.targets([path])).to contain_exactly(counter, mini, other)
    File.delete(path)
    expect(watch.targets([path])).to eq(:restart)
  end

  it "leaves the keyboard to a debugger during a run and reads it afterwards" do
    skip unless Process.respond_to?(:fork)
    FileUtils.rm([mini, other])
    File.write(counter, 'RSpec.describe("counter") { it("asks") { puts "ready"; puts "got #{gets.inspect}"; puts "again"; sleep 1 } }')
    output = +""
    # Kernel#gets reads the files in ARGV first.
    PTY.spawn(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", "Prova::Watch.new(ARGV).run", counter) do |reader, writer, _pid|
      read = ->(text) { output << reader.readpartial(1024) until output.include?(text) }
      read.("ready")
      writer << "a long line\n"
      read.("again")
      writer << "q"
      loop { output << reader.readpartial(1024) }
    rescue EOFError, Errno::EIO
      nil
    end
    expect(output).to include('got "a long line\n"', "0 failures")
  end

  it "runs a broken file again together with the failures of others" do
    skip unless Process.respond_to?(:fork)
    File.write(counter, "RSpec.describe('counter') {")
    File.write(other, 'RSpec.describe("other") { it("fails") { raise "broken" } }')
    output, = rerun(counter, other, times: 1)
    expect(output).to include("1 error", [counter, other].inspect)
  end

  it "runs a failing test of a shared module again" do
    skip unless Process.respond_to?(:fork)
    File.write("test/shared.rb", "module Shared\n  def test_shared = flunk\nend\n")
    File.write(mini, <<~RUBY)
      require "active_support/testing/autorun"
      require "rails/test_unit/line_filtering"
      require File.expand_path("test/shared")
      class CounterTest < Minitest::Test
        extend Rails::LineFiltering
        include Shared
        def test_own = assert(true)
      end
    RUBY
    output, = rerun(mini, times: 2)
    expect(output).to match(/2 runs.*1 runs/m)
    expect(output.scan(["#{mini}:0", "test/shared.rb:2"].inspect).size).to eq(2), output
  end

  it "joins file changes made during a run and keeps the keys that follow" do
    events = Queue.new
    [["a.rb"], ["b.rb"], ["a.rb"], "f", "q", ["c.rb"]].each { |event| events << event }
    expect(Array.new(4) { watch.send(:next_event, events) }).to eq([%w[a.rb b.rb], "f", "q", %w[c.rb]])
  end

  it "starts each output line at the first column of a terminal" do
    skip unless Process.respond_to?(:fork)
    FileUtils.rm([mini, other])
    File.write(counter, 'RSpec.describe("counter") { it("passes") { sleep 0.2; puts "first"; puts "second" } }')
    output = +""
    PTY.spawn(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", "Prova::Watch.new.run") do |reader, writer, _pid|
      output << reader.readpartial(1024) until output.include?("0 failures")
      writer << "q"
    end
    expect(output).to include("first\r\nsecond\r\n")
  end

  it "reruns after edits to files that the tests share, but not to other tests" do
    skip unless Process.respond_to?(:fork)
    FileUtils.rm([mini, other])
    FileUtils.mkdir_p(%w[spec/models spec/cassettes spec/support test/fixtures])
    File.write(counter, 'RSpec.describe("counter") { it("passes") { } }')
    output = +""
    PTY.spawn(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", "Prova::Watch.new.run") do |reader, writer, _pid|
      runs = -> { output.scan("0 failures").size }
      read = ->(seconds) { output << reader.readpartial(1024) while reader.wait_readable(seconds) }
      output << reader.readpartial(1024) until runs.call == 1
      File.write("spec/models/user_spec.rb", "")
      File.write("spec/cassettes/recorded_during_a_test.yml", "")
      read.call(1.5)
      expect(runs.call).to eq(1), output
      %w[spec/support/sign_in.rb test/fixtures/users.yml].each.with_index(2) do |path, count|
        File.write(path, "")
        10.times { runs.call < count && read.call(1) }
        expect(runs.call).to eq(count), output
      end
      writer << "q"
    end
  end

  it "finishes the tests if another thread reads a directory during the fork" do
    skip unless Process.respond_to?(:fork)
    File.write(counter, 'RSpec.describe("counter") { it("frees memory") { 3.times { GC.start } } }')
    FileUtils.mkdir("many")
    300.times { |i| FileUtils.touch("many/#{i}") }
    script = <<~RUBY
      require "rspec/core"
      Thread.new { loop { Dir.entries("many") } }
      40.times { Prova::Watch.new.send(:run_tests, ["#{counter}"]) }
    RUBY
    pid = spawn(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", script, out: File::NULL, pgroup: true)
    expect(Process.detach(pid).join(60)&.value).to be_success
  ensure
    Process.kill(:KILL, -pid) rescue nil
  end

  { "Process.kill(:KILL, Process.pid)" => "SIGKILL", "exit!(true)" => "exit 0" }.each do |code, status|
    it "says so when the test process ends with #{status}, and runs the same files again" do
      skip unless Process.respond_to?(:fork)
      File.write(counter, code)
      expect { expect(watch.send(:run_tests, [counter])).to eq([counter]) }.to output(/test process ended early.*#{status}.*f: run/).to_stdout
    end
  end

  it "closes the browser after each run" do
    skip unless Process.respond_to?(:fork)
    File.write(counter, 'Prova.define_singleton_method(:shutdown) { puts "closed" }; RSpec.describe("counter") { it("passes") { } }')
    output, = rerun(counter, times: 1)
    expect(output).to match(/0 failures.*closed/m)
  end

  it "stops at Ctrl-C while it waits for a key" do
    skip unless Process.respond_to?(:fork)
    FileUtils.rm([mini, other])
    File.write(counter, 'RSpec.describe("counter") { it("passes") { } }')
    output = +""
    PTY.spawn(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", "Prova::Watch.new.run; puts 'watch returned'") do |reader, writer, _pid|
      output << reader.readpartial(1024) until output.include?("0 failures")
      # The terminal turns the key into a signal, or the watcher does so once it reads keys.
      sleep 1
      writer << "\u0003"
      output << reader.readpartial(1024) while reader.wait_readable(10)
    rescue EOFError, Errno::EIO
      nil
    end
    expect(output).to include("watch returned")
  end

  [0, 0.5].each do |delay|
    it "waits for the running tests after Ctrl-C, given a parent that resumes #{delay} seconds after the fork" do
      skip unless Process.respond_to?(:fork)
      FileUtils.rm([mini, other])
      File.write(counter, 'RSpec.describe("counter") { it("is slow") { puts "started"; sleep 1; puts "ended" } }')
      output = +""
      script = <<~RUBY
        Prova::Watch.prepend(Module.new { def fork = super.tap { sleep #{delay} } })
        Prova::Watch.new.run; puts 'watch returned'
      RUBY
      PTY.spawn(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", script) do |reader, writer, _pid|
        output << reader.readpartial(1024) until output.include?("started")
        writer << "\u0003"
        loop { output << reader.readpartial(1024) }
      rescue EOFError, Errno::EIO
        nil
      end
      expect(output).to match(/examples?, .*watch returned\s*\z/m)
    end
  end

  it "keeps Bundler settings from the environment when it restarts" do
    skip unless Process.respond_to?(:fork)
    FileUtils.rm([counter, mini, other])
    FileUtils.mkdir("config")
    File.write("config/environment.rb", "Class.new(Rails::Application)")
    env = { "BUNDLE_GEMFILE" => Bundler.default_gemfile.to_s, "PROVA_WS_ENDPOINT" => "ws://unused" }
    output = +""
    Bundler.with_original_env do
      PTY.spawn(env, "bundle", "exec", "prova", "watch") do |reader, writer, _pid|
        output << reader.readpartial(1024) until output.include?("q: quit")
        until output.scan("q: quit").size == 2
          File.write("config/routes.rb", "# #{output.size} #{Time.now.to_f}")
          output << reader.readpartial(1024) if reader.wait_readable(1)
        end
        writer << "q"
      rescue EOFError, Errno::EIO
        nil
      end
    end
    expect(output.scan("q: quit").size).to eq(2), output
  end

  it "waits for a fix if the application does not start" do
    skip unless Process.respond_to?(:fork)
    FileUtils.rm([counter, mini, other])
    FileUtils.mkdir("config")
    File.write("config/environment.rb", "def (")
    env = { "BUNDLE_GEMFILE" => Bundler.default_gemfile.to_s, "PROVA_WS_ENDPOINT" => "ws://unused" }
    output = +""
    Bundler.with_original_env do
      PTY.spawn(env, "bundle", "exec", "prova", "watch") do |reader, writer, _pid|
        output << reader.readpartial(1024) until output.include?("Save a fix")
        until output.include?("q: quit")
          File.write("config/environment.rb", "Class.new(Rails::Application) # #{Time.now.to_f}")
          output << reader.readpartial(1024) if reader.wait_readable(1)
        end
        writer << "q"
      rescue EOFError, Errno::EIO
        nil
      end
    end
    expect(output).to match(/SyntaxError.*Save a fix.*q: quit/m)
  end

  it "tells only what to do if the browser does not start" do
    FileUtils.mkdir("config")
    File.write("config/environment.rb", 'Class.new(Rails::Application); Prova.config.executable_path = "/missing"')
    # Node.js finds the npm package from here.
    FileUtils.ln_s(File.expand_path("../node_modules", __dir__), "node_modules")
    env = { "BUNDLE_GEMFILE" => Bundler.default_gemfile.to_s, "PROVA_WS_ENDPOINT" => nil }
    output, status = Bundler.with_original_env { Open3.capture2e(env, "bundle", "exec", "prova", "browser", "start") }
    expect(output).to match(%r{\A\[prova\] .*/missing})
    expect(output).not_to include("browser_server.rb")
    expect(status.exitstatus).to eq(1)
  end

  it "says that there are no failures to run again" do
    skip unless Process.respond_to?(:fork)
    FileUtils.rm([mini, other])
    File.write(counter, 'RSpec.describe("counter") { it("passes") { } }')
    output, = Open3.capture2e(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", "Prova::Watch.new.run", stdin_data: "fq")
    expect(output.scan(/1 example, 0 failures|No failures to rerun/)).to eq(["1 example, 0 failures", "No failures to rerun"])
  end

  it "prints a message at once if the output is not a terminal" do
    skip unless Process.respond_to?(:fork)
    FileUtils.rm([mini, other])
    File.write(counter, 'RSpec.describe("counter") { it("passes") { } }')
    output = +""
    Open3.popen2e(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", "Prova::Watch.new.run") do |stdin, stdout, _thread|
      stdin << "f"
      stdin.flush
      output << stdout.readpartial(1024) while !output.include?("No failures to rerun") && stdout.wait_readable(5)
      stdin << "q"
    end
    expect(output).to include("No failures to rerun")
  end

  it "says that it needs fork" do
    allow(Process).to receive(:respond_to?).and_call_original
    allow(Process).to receive(:respond_to?).with(:fork).and_return(false)
    allow(watch).to receive(:run_tests)
    expect { watch.run }.to raise_error(Prova::Error, /requires fork/)
  end

  it "reruns only failing examples in separate RSpec and Minitest processes" do
    skip unless Process.respond_to?(:fork)
    File.write(counter, <<~RUBY)
      RSpec.describe "counter" do
        it("passes") { puts "rspec ok" }
        it("fails") do
          puts "rspec bad"
          raise "broken"
        end
      end
    RUBY
    File.write("test/test_helper.rb", 'require "active_support/testing/autorun"')
    File.write(mini, <<~RUBY)
      require "test_helper"
      require "rails/test_unit/line_filtering"
      class CounterTest < Minitest::Test
        extend Rails::LineFiltering
        def test_ok
          puts "minitest ok"
          assert true
        end

        def test_bad
          puts "minitest bad"
          flunk
        end
      end
    RUBY
    output, status = Open3.capture2e(RbConfig.ruby, "-rprova", "-rprova/watch", "-e", "Prova::Watch.new.run",
                                     stdin_data: "fq")
    expect(status).to be_success, output
    expect(output).not_to include("No failures")
    %w[rspec minitest].each do |name|
      expect(output.scan("#{name} ok").size).to eq(1), output
      expect(output.scan("#{name} bad").size).to eq(2), output
    end
  end
end
