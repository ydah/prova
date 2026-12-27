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

  it "runs everything if any edit has no match" do
    expect(watch.targets([counter, "app/views/shared/_row.html.erb"])).to contain_exactly(counter, mini, other)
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

  it "joins file changes made during a run and keeps the key that follows" do
    events = Queue.new
    [["a.rb"], ["b.rb"], ["a.rb"], "q"].each { |event| events << event }
    expect(watch.send(:next_event, events)).to eq(%w[a.rb b.rb])
    expect(watch.send(:next_event, events)).to eq("q")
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

  it "says so when the test process dies, and runs the same files again" do
    skip unless Process.respond_to?(:fork)
    File.write(counter, "Process.kill(:KILL, Process.pid)")
    expect { expect(watch.send(:run_tests, [counter])).to eq([counter]) }.to output(/test process ended early.*SIGKILL.*f: run/).to_stdout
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
    File.write(mini, <<~RUBY)
      require "active_support/testing/autorun"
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
    %w[rspec minitest].each do |name|
      expect(output.scan("#{name} ok").size).to eq(1), output
      expect(output.scan("#{name} bad").size).to eq(2), output
    end
  end
end
