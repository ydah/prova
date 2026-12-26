# frozen_string_literal: true

source "https://rubygems.org"

gemspec

gem "chunky_png"
gem "importmap-rails"
gem "minitest", "~> 6.0"
gem "phlex-rails"
gem "propshaft"
if ENV["RAILS_VERSION"] == "main"
  gem "rails", github: "rails/rails", branch: "main"
else
  gem "rails", "~> #{ENV.fetch('RAILS_VERSION', '8.1')}.0"
end
gem "rake"
gem "rspec-rails", "~> 8.0"
gem "sqlite3", ">= 2.1"
gem "stimulus-rails"
gem "turbo-rails"
gem "view_component", "~> 4.0"
gem "warden"
