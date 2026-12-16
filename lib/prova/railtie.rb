# frozen_string_literal: true

module Prova
  class Railtie < Rails::Railtie
    initializer "prova.middleware" do |app|
      app.middleware.use Prova::Middleware if Rails.env.test?
    end
  end
end
