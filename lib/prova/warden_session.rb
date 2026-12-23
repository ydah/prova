# frozen_string_literal: true

module Prova
  # Lets components call Warden and Devise helpers such as current_user.
  module WardenSession
    PATH = "/__prova__/session"

    # Sends a request with the browser's cookies through the middleware, where Warden restores the user
    # and login_as takes effect. Keeps the resulting user and cookies for the component and the browser.
    def self.load(context, request, url)
      Rails.application.reload_routes_unless_loaded
      cookies = context.cookies.map { |cookie| "#{cookie['name']}=#{cookie['value']}" }.join("; ")
      env = Rack::MockRequest.env_for("#{url}#{PATH}", "HTTP_COOKIE" => cookies)
      # The Rails executor resets Current attributes on its own thread.
      _status, headers, = Thread.new { Rails.application.call(env) }.value

      request.env["warden"] = env["warden"]
      Array(headers["set-cookie"]).flat_map(&:lines).each do |line|
        name, value = line[/\A[^;]+/].strip.split("=", 2)
        Cookies.replace(context, name: name, value: value, url: url, httpOnly: line.match?(/;\s*httponly/i))
      end
    end
  end
end
