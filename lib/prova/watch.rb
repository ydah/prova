# frozen_string_literal: true

require "listen"
require "io/console"
require "json"

module Prova
  class Watch
    RESTART = %r{\A(?:config/|lib/|Gemfile\.lock\z)}
    TESTS = "{spec/browser/**/*_spec.rb,test/browser/**/*_test.rb}"
    # Helpers, factories and fixtures affect browser tests. Other tests do not.
    SHARED = %r{(?:spec|test)/(?!.*_(?:spec|test)\.rb\z).*\.(?:rb|ya?ml)\z}
    CLASSES = "{,spec/dummy/,test/dummy/}app/**/*.rb"

    def initialize(paths = [])
      @paths = paths.map { |path| File.expand_path(path) }
      @classes = Dir.glob(CLASSES)
    end

    def targets(changes = [])
      # The test processes also inherit the code that the app loads when it boots.
      return :restart if changes.any? { |path| RESTART.match?(path) || $LOADED_FEATURES.include?(File.expand_path(path)) }
      # Rails looks for the files that it autoloads only when it boots.
      classes = Dir.glob(CLASSES)
      return :restart if changes.any? { |path| @classes.include?(path) != classes.include?(path) }

      all = Dir.glob(TESTS)
      tests = @paths.empty? ? all : all.select { |test| "#{File.expand_path(test)}/".start_with?(*@paths.map { |path| "#{path}/" }) }
      return tests if changes.empty?

      changes.flat_map do |path|
        next path if tests.include?(path)
        next [] if all.include?(path)
        return tests unless path.start_with?("app/components/", "app/javascript/")

        name = File.basename(path).split(".").first.sub(/_(?:component|controller)\z/, "")
        matches = tests.select { |test| test.match?(%r{/#{Regexp.escape(name)}(?:_component)?_(?:spec|test)\.rb\z}) }
        return tests if matches.empty?

        matches
      end.uniq
    end

    def run
      raise Prova::Error, "Watch mode requires fork" unless Process.respond_to?(:fork)

      # Load these once here instead of in every child process.
      [Prova::Session, Prova::Server, Prova::Matchers]

      events = Queue.new
      listener = listen(events)
      puts "[prova] Enter: run all, f: run failures, q: quit"
      failed = run_tests(targets)
      loop do
        case event = with_keyboard(events) { next_event(events) }
        when "q" then return
        when "f"
          files = failed
          puts "[prova] No failures to rerun" if files.empty?
        when "\r", "\n" then files = targets
        when Array then files = targets(event)
        else next
        end
        return :restart if files == :restart
        next if files.empty?

        failed = run_tests(files)
      end
    rescue Interrupt
      nil
    ensure
      listener&.stop
    end

    # Returns nil if the user quits.
    def wait_for_change
      events = Queue.new
      listener = listen(events)
      events.pop
    rescue Interrupt
      nil
    ensure
      listener&.stop
    end

    private

    def listen(events)
      listener = Listen.to(".", relative: true, ignore: %r{\Anode_modules/|/__screenshots__/|cassettes/},
                           only: %r{\A(?:(?:(?:spec|test)/dummy/)?app/|spec/browser/|test/browser/|#{SHARED}|config/|lib/|Gemfile\.lock\z)}) do |*changes|
        events << changes.flatten
      end
      listener.tap(&:start)
    end

    # Reads keys only between runs, because a debugger in a test needs the terminal.
    def with_keyboard(events)
      keyboard = Thread.new do
        while (key = $stdin.tty? ? $stdin.getch(intr: true) : $stdin.getc)
          events << key
        end
      end
      yield
    ensure
      keyboard&.kill&.join
    end

    # Joins file changes that arrived during a run, so that they cause one rerun.
    def next_event(events)
      event = @following || events.pop
      @following = nil
      while event.is_a?(Array) && !events.empty?
        @following = events.pop
        break unless @following.is_a?(Array)

        event |= @following
        @following = nil
      end
      event
    end

    def run_tests(files)
      files.group_by { |file| file.start_with?("spec/") }.flat_map do |rspec, paths|
        IO.pipe do |reader, writer|
          # Listen reads directories on another thread. If the fork copies one that is locked, closing it blocks forever.
          # Keep the garbage collector away from the copies.
          GC.disable
          pid = fork do
            @inherited = ObjectSpace.each_object(Dir).to_a
            GC.enable
            reader.close
            $stdout.sync = true
            ARGV.clear
            failures = rspec ? run_rspec(paths) : run_minitest(paths)
            Prova.shutdown
            writer.write(JSON.generate(failures))
            exit! 0
          end
          GC.enable
          writer.close
          result = reader.read
          status = Process.wait2(pid).last
          next JSON.parse(result) if status.success? && !result.empty?

          puts "[prova] The test process ended early (#{status}). f: run its files again"
          paths
        rescue Interrupt
          GC.enable
          # Ctrl-C reaches both processes. Let the tests finish before the browser stops.
          writer.close
          reader.read
          raise
        end
      end
    end

    def run_rspec(paths)
      require "rspec/core"
      status = RSpec::Core::Runner.run(paths)
      failures = RSpec.configuration.reporter.failed_examples.map { |example| example.id.delete_prefix("./") }
      status.nonzero? && (failures.empty? || RSpec.world.non_example_failure) ? paths : failures
    end

    def run_minitest(paths)
      require "minitest"
      require "rails/test_unit/runner"
      # The workers of parallel tests would run the suite again when they exit.
      Minitest.define_singleton_method(:autorun) {}
      $LOAD_PATH.unshift(File.expand_path("test"))
      Rails::TestUnit::Runner.load_tests(paths)
      reporter = Minitest::StatisticsReporter.new
      plugin = Module.new
      plugin.define_singleton_method(:minitest_plugin_init) { |_| Minitest.reporter << reporter }
      Minitest.register_plugin(plugin)
      Minitest.run
      reporter.results.reject(&:skipped?).flat_map do |result|
        file, line = result.source_location
        # A test in a shared module needs the file of its class. Line 0 loads that file without running its tests.
        loaded = class_file(result.klass) || file
        [("#{loaded}:0" if loaded != file), "#{file}:#{line}"].compact
      end.map { |failure| failure.delete_prefix("#{Dir.pwd}/") }.uniq
    end

    def class_file(name)
      Object.const_source_location(name)&.first
    rescue NameError
      # Such as the description of a Minitest::Spec.
      nil
    end
  end
end
