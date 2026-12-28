# frozen_string_literal: true

require "prova"

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = ".rspec_status"

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  # For rake parallel. Each example there has a session of its own, so they do not need each other.
  config.define_derived_metadata(file_path: %r{/session_spec\.rb\z}) do |metadata|
    metadata[:third] = metadata[:scoped_id].split(":")[1].to_i % 3
  end
end
