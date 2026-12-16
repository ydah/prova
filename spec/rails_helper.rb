# frozen_string_literal: true

require_relative "dummy/config/environment"
require "rspec/rails"
require "prova/rspec"

RSpec.configure do |config|
  config.use_transactional_fixtures = true
end
