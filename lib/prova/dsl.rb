# frozen_string_literal: true

module Prova
  module DSL
    def page = Prova.session.page

    def mount(renderable = nil, navigate: false, layout: nil, **options, &block)
      html = prova_renderer.render(renderable, **options, &block)
      Prova.session.mount(html, navigate: navigate, layout: layout)
    end

    def render_turbo_stream(html) = Prova.session.render_stream(html.to_s)

    def expect_element(target, timeout: nil)
      ElementExpectation.new(target, timeout || Prova.config.expect_timeout, self)
    end

    def prova_renderer
      @prova_renderer ||= Renderer.new(Prova.config.render_controller.constantize)
    end
  end

  class ElementExpectation
    def initialize(target, timeout, test_case)
      @target = target
      @timeout = timeout
      @test_case = test_case
    end

    def method_missing(name, *args, **kwargs)
      return super unless assertion?(name)

      @test_case.assertions += 1 if @test_case.respond_to?(:assertions=)
      @target._assertions(@timeout, false, nil).public_send(name, *args, **kwargs)
      self
    rescue Playwright::AssertionError => e
      raise e unless defined?(::Minitest::Assertion) && @test_case.is_a?(::Minitest::Assertions)

      raise ::Minitest::Assertion, e.message
    end

    def respond_to_missing?(name, include_private = false) = assertion?(name) || super

    private

    def assertion?(name) = name.start_with?("to_", "not_to_")
  end
end
