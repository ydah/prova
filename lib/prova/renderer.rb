# frozen_string_literal: true

require "action_controller"
require "action_controller/test_case"

module Prova
  class Renderer
    # Absolute URLs in the component point at this host.
    def initialize(controller_class, host:)
      @controller_class = controller_class
      @host = host
    end

    def render(renderable = nil, **options, &block)
      kept = controller.instance_variables
      case renderable
      when String then renderable
      when nil then view_context.render(**options, &block)
      else view_context.render(renderable, &block)
      end.to_s
    ensure
      # Each request has a new controller. Drop what the component stored in this one, such as Devise's current_user.
      (controller.instance_variables - kept).each { |name| controller.remove_instance_variable(name) }
    end

    def request
      @request ||= ActionDispatch::TestRequest.create.tap do |req|
        req.session = ActionController::TestSession.new
        req.host = @host
      end
    end

    def controller
      @controller ||= @controller_class.new.tap do |c|
        c.request = request
        c.response = ActionDispatch::Response.new
      end
    end

    private

    def view_context = controller.view_context
  end
end
