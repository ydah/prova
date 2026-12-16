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
