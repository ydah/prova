# frozen_string_literal: true

module Prova
  # Sets cookies in the browser and in the request that renders components.
  # Follows the cookies method of Rails integration tests, so that helpers written for them work here.
  class Cookies
    # WebKit does not let another cookie replace one that the server set as HttpOnly.
    def self.replace(context, **cookie)
      context.clear_cookies(name: cookie[:name])
      context.add_cookies([cookie])
    end

    def initialize(context, request, url)
      @context = context
      @request = request
      @url = url
    end

    def [](name)
      cookie = @context.cookies.find { |entry| entry["name"] == name.to_s }
      Rack::Utils.unescape(cookie["value"]) if cookie
    end

    def []=(name, value)
      @request.cookie_jar[name] = value.to_s
      Cookies.replace(@context, name: name.to_s, value: Rack::Utils.escape(value.to_s), url: @url)
    end

    def delete(name)
      @request.cookie_jar.delete(name)
      @context.clear_cookies(name: name.to_s)
    end
  end
end
