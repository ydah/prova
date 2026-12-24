# frozen_string_literal: true

module Prova
  class Railtie < Rails::Railtie
    # Stay behind middleware that config/initializers adds, such as Warden.
    initializer "prova.middleware", after: :load_config_initializers do |app|
      app.middleware.use Prova::Middleware if Rails.env.test?
    end

    # Action Cable logs channel errors without raising them. It also raises its own errors for
    # commands it cannot match, such as unsubscribing from a rejected subscription.
    initializer "prova.action_cable" do
      if Rails.env.test?
        ActiveSupport.on_load(:action_cable_connection) do
          rescue_from(StandardError, ScriptError) do |error|
            own = error.backtrace.first.include?("action_cable/connection/subscriptions.rb")
            Prova.record_server_error(error) unless own
          end
        end

        # A worker calls this method for errors outside of commands, such as those in connect or a periodic timer.
        %i[action_cable_connection action_cable_channel].each do |name|
          ActiveSupport.on_load(name) { def handle_exception = Prova.record_server_error($!) }
        end
      end
    end
  end
end
