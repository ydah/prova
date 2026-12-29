# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"

require "rails"
require "active_job/railtie"
require "active_record/railtie"
require "action_controller/railtie"
require "action_view/railtie"
require "action_cable/engine"
require "propshaft"
require "importmap-rails"
require "turbo-rails"
require "stimulus-rails"
require "view_component"
require "phlex-rails"
require "warden"
require "prova"

class DummyApplication < Rails::Application
  config.root = File.expand_path("..", __dir__)
  config.load_defaults 8.0
  config.eager_load = false
  config.secret_key_base = "dummy-test-secret"
  # As in the test environment that Rails generates.
  config.consider_all_requests_local = true
  config.action_dispatch.show_exceptions = :rescuable
  config.action_controller.allow_forgery_protection = false
  config.hosts.clear
end

Rails.application.initialize!

ActiveRecord::Base.connection.create_table(:todos) { |t| t.string :title }
