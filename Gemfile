# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# Test the earliest Rails with earlier versions of the other gems too.
early = ENV["RAILS_VERSION"] == "8.0"

gem "chunky_png"
gem "importmap-rails"
gem "minitest", early ? "~> 5.25" : "~> 6.0"
gem "phlex-rails", early ? "~> 2.0" : ">= 3.0"
gem "propshaft"
gem "puma", early ? "~> 6.0" : ">= 7.0"
if ENV["RAILS_VERSION"] == "main"
  gem "rails", github: "rails/rails", branch: "main"
else
  gem "rails", "~> #{ENV.fetch('RAILS_VERSION', '8.1')}.0"
end
gem "rake"
gem "rspec-rails", early ? "~> 7.1" : "~> 8.0"
gem "sqlite3", ">= 2.1"
gem "stimulus-rails"
gem "turbo-rails"
gem "view_component", early ? "~> 3.21" : "~> 4.0"
gem "warden"
