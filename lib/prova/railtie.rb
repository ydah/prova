# frozen_string_literal: true

module Prova
  # A worker calls handle_exception for errors outside of commands, such as those in connect or a periodic timer.
  # The receiver depends on the Rails version: a connection, a channel, a socket or a proc.
  module CableErrors
    module Receiver
      def handle_exception = Prova.record_server_error($!)
    end

    def invoke(receiver, ...)
      receiver.extend(Receiver)
      super
    end
  end

  # Rails 8.2 only logs an error in an unsubscribed callback of a connection that closes.
  module ChannelErrors
    def unsubscribe_from_channel
      super
    rescue StandardError, ScriptError => e
      Prova.record_server_error(e)
      raise
    end
  end

  # Rails runs an ActionController::Live action without its thread in tests, so that a response starts after the
  # action ends. An action that sends events does not end. Only requests from the browser get the thread back.
  module LiveStreams
    def new_controller_thread(&action)
      tracker = request.env["prova.tracker"]
      return super unless tracker

      Thread.new { tracker.stream(response, &action) }
    end

    private

    # Rails only logs an error after the response started.
    def log_error(error)
      super
      request.env["prova.tracker"]&.record(error) if response.stream.connected?
    end
  end

  class Railtie < Rails::Railtie
    # Stay behind middleware that config/initializers adds, such as Warden.
    initializer "prova.middleware", after: :load_config_initializers do |app|
      app.middleware.use Prova::Middleware if Rails.env.test?
    end

    # Rails calls this before it shows an exception as a 4xx page.
    initializer "prova.exceptions" do
      ActionDispatch::DebugExceptions.register_interceptor { |request, error| request.set_header("prova.exception", error) } if Rails.env.test?
    end

    initializer "prova.action_controller" do
      ActiveSupport.on_load(:action_controller_base) { ActionController::Live.prepend(LiveStreams) } if Rails.env.test?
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

        ActiveSupport.on_load(:action_cable) { ActionCable::Server::Worker.prepend(CableErrors) }
        ActiveSupport.on_load(:action_cable_channel) { prepend ChannelErrors }
      end
    end
  end
end
