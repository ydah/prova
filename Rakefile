# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"
require "rake/testtask"

RSpec::Core::RakeTask.new(:spec)
Rake::TestTask.new(:test) do |task|
  task.libs << "test"
  task.pattern = "test/browser/**/*_test.rb"
  task.warning = false
end

task default: %i[spec test]

desc "Run all tests in several processes at once, because most of them only wait for a browser"
task :parallel do
  $stdout.sync = true
  files = FileList["spec/**/*_spec.rb"].to_a
  browser = files.grep(%r{\Aspec/browser/})
  # It takes longer than all other files together.
  session = "spec/session_spec.rb"
  commands = {
    "session 0" => ["rspec", session, "--tag", "third:0"],
    "session 1" => ["rspec", session, "--tag", "third:1"],
    "session 2" => ["rspec", session, "--tag", "third:2"],
    "browser" => ["rspec", *browser],
    "others" => ["rspec", *(files - browser - [session])],
    "minitest" => %w[rake test]
  }
  passed = commands.map do |name, command|
    Thread.new do
      IO.popen(["bundle", "exec", *command], err: %i[child out]) do |output|
        output.each_line { |line| $stdout.write("#{name.ljust(9)} | #{line}") }
      end
      Process.last_status.success?
    end
  end.map(&:value)
  abort "Failed: #{commands.keys.zip(passed).filter_map { |name, success| name unless success }.join(", ")}" unless passed.all?
end
