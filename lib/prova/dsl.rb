# frozen_string_literal: true

module Prova
  module DSL
    def page = Prova.session.page

    def cookies = Cookies.new(Prova.session.page.context, Prova.session.server.base_url)

    def pause
      return Prova.session.page.pause unless Prova.config.headless

      warn "[prova] pause needs a browser window. Run the test with HEADED=1", uplevel: 1
    end

    def mount(renderable = nil, navigate: false, layout: nil, **options, &block)
      prova_load_browser_state
      html = prova_renderer.render(renderable, **options, &block)
      Prova.session.mount(html, navigate: navigate, layout: layout, contents: prova_renderer.contents)
    end

    # Takes HTML, or what mount takes, to test a view such as create.turbo_stream.erb.
    def render_turbo_stream(renderable = nil, **options)
      prova_load_browser_state
      options = { formats: %i[turbo_stream html], **options } if options.any?
      html = prova_renderer.render(renderable, **options)
      raise ArgumentError, "render_turbo_stream found no <turbo-stream> in #{html.truncate(200).inspect}" unless html.blank? || html.include?("<turbo-stream")

      Prova.session.render_stream(html)
    end

    def expect_element(target, timeout: nil)
      ElementExpectation.new(target, timeout || Prova.config.expect_timeout, self)
    end

    def mount_preview(name, from:, params: {}, navigate: false, layout: nil, &block)
      raise ArgumentError, "mount_preview does not use a block" if block

      # ViewComponent ignores them, as it does for the parameters of a URL.
      unknown = params.keys.map(&:to_sym) - from.instance_method(name).parameters.map(&:last) if from.method_defined?(name)
      raise ArgumentError, "#{from}##{name} does not take #{unknown.join(", ")}" if unknown.present?

      prova_load_browser_state
      if defined?(Lookbook::Preview) && from < Lookbook::Preview
        html = prova_renderer.render_lookbook_preview(name, from, params)
      else
        prova_renderer.render_preview(name, from: from, params: params)
        html = prova_renderer.rendered_content
      end
      Prova.session.mount(html, navigate: navigate, layout: layout)
    end

    def with_controller_class(...) = prova_renderer.with_controller_class(...)
    def with_request_url(...) = prova_renderer.with_request_url(...)

    # Rails finds the view of a variant only by a symbol.
    def with_variant(*variants, &) = prova_renderer.with_variant(*variants.flatten.map(&:to_sym), &)

    private

    # Render with the user and cookies that the browser has now. Most components need neither,
    # so read them on first use.
    def prova_load_browser_state
      # Devise defines its helpers with the routes.
      Rails.application.reload_routes_unless_loaded
      jar = cookies
      env = prova_renderer.request.env
      env.merge!(Middleware::NONCE)
      ["warden", "HTTP_COOKIE", "action_dispatch.cookies"].each { |key| env.delete(key) }
      env.default_proc = proc do |hash, key|
        case key
        when "warden" then hash[key] = WardenSession.load(jar) if defined?(::Warden::Manager)
        when "HTTP_COOKIE" then hash[key] = jar.to_header
        end
      end
      # Sign in before the page loads several Turbo Frames at once.
      env["warden"] if WardenSession.pending?
    end

    def prova_renderer
      @prova_renderer ||= begin
        renderer = defined?(ViewComponent::Base) ? ViewComponentRenderer : Renderer
        renderer.new(Prova.config.render_controller.constantize, host: Prova.session.start.server.authority)
      end
    end
  end

  class ElementExpectation
    def initialize(target, timeout, test_case)
      @target = target
      @timeout = Configuration.milliseconds(timeout)
      @test_case = test_case
    end

    def to_be_accessible(**options)
      check = Accessibility.new(**options)
      @test_case.assert check.matches?(@target), check.failure_message
      self
    end

    def to_match_screenshot(name, **options)
      screenshot = Screenshot.new(name, caller_locations(1, 1).first.path, @timeout, **options)
      @test_case.assert screenshot.matches?(@target), screenshot.failure_message
      self
    end

    def not_to_match_screenshot(name, **options)
      screenshot = Screenshot.new(name, caller_locations(1, 1).first.path, @timeout, **options)
      @test_case.assert screenshot.does_not_match?(@target), screenshot.failure_message_when_negated
      self
    end

    def method_missing(name, *args, **kwargs)
      return super unless assertion?(name)

      @test_case.assertions += 1 if @test_case.respond_to?(:assertions=)
      Matchers.assert(@target, @timeout, false, name, *args, **kwargs)
      self
    rescue Playwright::AssertionError => e
      raise unless minitest?

      raise ::Minitest::Assertion, e.message
    end

    def respond_to_missing?(name, include_private = false) = assertion?(name) || super

    private

    def minitest?
      defined?(::Minitest::Assertion) && @test_case.is_a?(::Minitest::Assertions)
    end

    def assertion?(name) = name.start_with?("to_", "not_to_")
  end
end
