# frozen_string_literal: true

require "action_controller"
require "action_controller/test_case"

module Prova
  class Renderer
    # What the last view gave to content_for.
    attr_reader :contents

    # Absolute URLs in the component point at this host.
    def initialize(controller_class, host:)
      @controller_class = controller_class
      @host = host
      @variants = []
    end

    def render(renderable = nil, assigns: {}, **options, &block)
      kept = controller.instance_variables
      check(renderable, options)
      raise ArgumentError, "mount does not use #{options.keys.join(", ")} with a component or HTML" if renderable && options.any?

      # A view gets the instance variables of its controller.
      assigns.each { |name, value| controller.instance_variable_set("@#{name}", value) }
      @contents = {}
      if renderable.is_a?(String)
        raise ArgumentError, "mount does not use a block with HTML" if block

        return renderable.to_s
      end

      if block && !renderable
        raise ArgumentError, "mount uses a block only with a component or partial:" unless options.key?(:partial)

        # Rails takes the partial for a block from layout.
        options = options.except(:partial).merge(layout: options[:partial])
      end
      view = view_context
      html = renderable ? view.render(renderable, &block) : view.render(**options, &block)
      @contents = view.view_flow.content.except(:layout)
      html.to_s
    ensure
      # Each request has a new controller. Drop what the component stored in this one, such as Devise's current_user.
      (controller.instance_variables - kept).each { |name| controller.remove_instance_variable(name) }
    end

    # Lookbook has its own class for previews of Phlex components and partials.
    def render_lookbook_preview(name, preview, params)
      args = preview.render_args(name, params: params.with_indifferent_access)
      controller.prepend_view_path([Lookbook::Engine.root.join("app/views").to_s, *Lookbook::Engine.preview_paths.map(&:to_s)])
      # Its template for a component reads @render_args.
      render(template: args[:template], locals: args[:locals].to_h, assigns: { render_args: args, **args[:assigns].to_h })
    end

    # ViewComponent's test helpers have the same methods.
    def with_request_url(url)
      outer = [@request, @controller]
      path, query = url.split("?", 2)
      @request = build_request("PATH_INFO" => path, "QUERY_STRING" => query.to_s)
      @request.path_parameters = Rails.application.routes.recognize_path_with_request(@request, path, {})
      @controller = nil
      yield
    ensure
      @request, @controller = outer
    end

    def with_controller_class(controller_class)
      outer = [@controller_class, @controller]
      @controller_class = controller_class
      @controller = nil
      yield
    ensure
      @controller_class, @controller = outer
    end

    def with_variant(*variants)
      outer = [@variants, @controller]
      @variants += variants
      @controller = nil
      yield
    ensure
      @variants, @controller = outer
    end

    def request = @request ||= build_request

    def controller
      @controller ||= @controller_class.new.tap do |c|
        c.request = request
        c.response = ActionDispatch::Response.new
        c.lookup_context.variants = @variants
      end
    end

    private

    def build_request(env = {})
      ActionDispatch::TestRequest.create(env).tap do |req|
        req.session = ActionController::TestSession.new
        req.host = @host
      end
    end

    def view_context
      return controller.view_context if controller.respond_to?(:view_context)

      raise Error, "#{controller.class} cannot render views. Set config.render_controller to a controller that inherits from ActionController::Base"
    end

    # Rails reads a string and a class in another way than mount.
    def check(renderable, options)
      raise ArgumentError, "mount needs a component, HTML or an option such as partial:" if renderable.nil? && options.empty?
      raise ArgumentError, "mount got a class. Pass an instance, such as #{renderable}.new" if renderable.is_a?(Class) && !renderable.respond_to?(:render_in)
      return unless renderable.is_a?(String) && renderable.match?(%r{\A[\w-]+(?:/[\w-]+)+\z})

      option = %w[template partial].find { |kind| controller.lookup_context.exists?(renderable, [], kind == "partial") }
      warn "[prova] mount shows #{renderable.inspect} as text. To render the file, use #{option}: #{renderable.inspect}" if option
    end
  end
end
