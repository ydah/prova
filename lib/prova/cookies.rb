# frozen_string_literal: true

module Prova
  # The browser's cookies. Follows the cookies method of Rails integration tests,
  # so that helpers written for them work here.
  class Cookies
    attr_reader :url

    def initialize(context, url)
      @context = context
      @url = url
    end

    def [](name)
      cookie = all.find { |entry| entry["name"] == name.to_s }
      Rack::Utils.unescape(cookie["value"]) if cookie
    end

    def []=(name, value)
      # A cookie jar of a controller takes this hash. Here its text would become the value.
      if value.is_a?(Hash)
        raise ArgumentError, "cookies takes only the value of a cookie. To set its options, use page.context.add_cookies"
      end

      replace(name: name.to_s, value: Rack::Utils.escape(value.to_s))
    end

    def delete(name) = @context.clear_cookies(name: name.to_s)

    def to_header = all.map { |cookie| "#{cookie['name']}=#{cookie['value']}" }.join("; ")

    # Applies the Set-Cookie header of a response.
    def store(header)
      Array(header).flat_map(&:lines).each do |line|
        name, value = line[/\A[^;]+/].strip.split("=", 2)
        next delete(name) if line.match?(/;\s*(?:max-age=0|expires=Thu, 01 Jan 1970)/i)

        replace(name: name, value: value, httpOnly: line.match?(/;\s*httponly/i))
      end
    end

    private

    # The cookies that the page can use, without those of other sites.
    def all = @context.cookies(urls: "#{@url}#{Session::HARNESS_PATH}")

    # WebKit does not let another cookie replace one that the server set as HttpOnly.
    def replace(**cookie)
      delete(cookie[:name])
      @context.add_cookies([{ url: @url, **cookie }])
    end
  end
end
