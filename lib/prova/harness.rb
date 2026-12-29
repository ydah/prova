# frozen_string_literal: true

module Prova
  module MountRegistry
    @entries = {}
    @mutex = Mutex.new

    class << self
      # The component on the harness. Turbo and reloads fetch the page again during a test.
      attr_accessor :current

      def register(html, layout:, contents:)
        token = SecureRandom.hex(8)
        @mutex.synchronize { @entries[token] = { html: html, layout: layout, contents: contents } }
        token
      end

      def fetch(token) = @mutex.synchronize { @entries[token] }
      def clear = @mutex.synchronize { @entries.clear }
    end
  end

  class Middleware
    PREFIX = "/__prova__"
    # Scripts of a component run only if they have the nonce of the page, which stays the same for many components.
    NONCE = { "action_dispatch.content_security_policy_nonce" => SecureRandom.base64(16).freeze }.freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      path = env["PATH_INFO"].to_s
      return @app.call(env) unless path.start_with?("#{PREFIX}/")

      env.merge!(NONCE)
      case path.delete_prefix(PREFIX)
      when "/harness" then Prova.harness_controller.action(:show).call(env)
      when %r{\A/mounts/(\h+)\z}
        env["prova.token"] = Regexp.last_match(1)
        Prova.harness_controller.action(:mounted).call(env)
      when "/session" then [204, {}, []]
      else [404, { "content-type" => "text/plain" }, ["prova: not found"]]
      end
    end
  end

  def self.harness_controller
    @harness_controller ||= Class.new(config.parent_controller.constantize) do
      def self.name = "Prova::HarnessController"

      def show
        # The back button would show an earlier component from the cache.
        no_store
        render html: helpers.tag.div(Prova::MountRegistry.current&.html_safe, id: "prova-root"), layout: resolve(Prova.config.layout)
      end

      def mounted
        entry = Prova::MountRegistry.fetch(request.env["prova.token"])
        return head :not_found unless entry

        render html: helpers.tag.div(entry[:html].html_safe, id: "prova-root"), layout: resolve(entry[:layout])
        # Check it here, because the component can replace the body or leave the page.
        raise Prova::Error, "#prova-root is missing. Check that the layout yields its content" unless response.body.include?('id="prova-root"')
      end

      # The layout can yield what the mounted view gave to content_for.
      def view_context
        entry = Prova::MountRegistry.fetch(request.env["prova.token"])
        super.tap { |view| entry&.fetch(:contents)&.each { |name, content| view.view_flow.set(name, content) } }
      end

      private

      # Rails passes arguments to the layout for render, but not to `layout -> { AppLayout }` of a controller, as for Phlex.
      def resolve(layout) = layout.is_a?(Proc) && layout.arity.zero? ? proc { layout.call } : layout
    end
  end
end
