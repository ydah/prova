# frozen_string_literal: true

module Prova
  # Lets components call Warden and Devise helpers such as current_user.
  module WardenSession
    PATH = "/__prova__/session"

    # Sends a request through the middleware, where Warden restores the user and login_as takes effect.
    # Returns the resulting user session for the component and gives the resulting cookies to the browser.
    def self.load(cookies)
      Rails.application.reload_routes_unless_loaded
      env = Rack::MockRequest.env_for("#{cookies.url}#{PATH}", "HTTP_COOKIE" => cookies.to_header)
      # The Rails executor resets Current attributes on its own thread.
      _status, headers, = Thread.new { Rails.application.call(env) }.value

      cookies.store(headers["set-cookie"])
      env["warden"]
    end

    # Whether login_as or logout waits for the next request.
    def self.pending? = ::Warden.respond_to?(:_on_next_request) && ::Warden._on_next_request.any?
  end
end
