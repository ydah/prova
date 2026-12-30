# frozen_string_literal: true

require "puma"
require "puma/server"
require "puma/log_writer"
require "active_support/messages/serializer_with_fallback"

module Prova
  class Server
    # Reading the first session turns warnings off for a moment. Two requests at once leave them off until the process ends.
    # Rails 8.2 no longer does so.
    if ActiveSupport.gem_version < Gem::Version.new("8.2.a")
      ActiveSupport::Messages::SerializerWithFallback::SERIALIZERS[:message_pack].prepend(Module.new do
        mutex = Mutex.new
        define_method(:available?) { mutex.synchronize { super() } }
        private :available?
      end)
    end

    class Tracker
      def initialize(app)
        @app = app
        @mutex = Mutex.new
        @pending = 0
        @errors = []
        @refusals = []
        @streams = []
      end

      def call(env)
        @mutex.synchronize { @pending += 1 }
        env["prova.tracker"] = self
        # The browser can hold a response from an earlier test. It adds Cache-Control if the page asks for a 304 itself.
        %w[HTTP_IF_NONE_MATCH HTTP_IF_MODIFIED_SINCE].each { |name| env.delete(name) } unless env["HTTP_CACHE_CONTROL"]
        status, headers, body = @app.call(env)
        # The next test must not get what this action rendered. Assets do not come from a controller and stay in the cache.
        if env["action_controller.instance"] && cacheable?(headers["cache-control"].to_s)
          headers = headers.merge("cache-control" => "no-cache")
        end
        # Rails turned the exception into a response, such as a 404. Firefox does not even log that, but asks for an icon.
        if (error = env["prova.exception"]) && env["ORIGINAL_FULLPATH"] != "/favicon.ico"
          refusal = "#{env["REQUEST_METHOD"]} #{env["ORIGINAL_FULLPATH"]} answered #{status}: #{error.class} (#{error.message.lines.first&.chomp})"
          @mutex.synchronize { @refusals |= [refusal] }
        end
        [status, headers, body]
      rescue Exception => e
        record(e)
        raise
      ensure
        @mutex.synchronize { @pending -= 1 }
      end

      # Without a max-age, a browser guesses one from Last-Modified.
      def cacheable?(control) = control.match?(/max-age=[1-9]|stale-/) || !control.match?(/max-age=0|no-cache|no-store/)

      # Runs an action that can go on after its response started.
      def stream(response)
        @mutex.synchronize { @streams << response }
        yield
      rescue Exception => e
        record(e)
      ensure
        @mutex.synchronize { @streams.delete(response) }
      end

      # The test raises any error of the app again. Those of WebMock and of mocks are not StandardErrors.
      # Action Cable can report an error in more than one place.
      def record(error)
        # This one would end the test run.
        error = Error.new("The app called exit") if error.is_a?(SystemExit)
        @mutex.synchronize { @errors |= [error] }
      end

      def pending = @mutex.synchronize { @pending }
      def streams = @mutex.synchronize { @streams.dup }
      def take_streams = @mutex.synchronize { @streams.slice!(0..) }
      def take_errors = @mutex.synchronize { @errors.slice!(0..) }
      def take_refusals = @mutex.synchronize { @refusals.slice!(0..) }
    end

    attr_reader :host, :port

    def initialize(app, host: "127.0.0.1", port: 0)
      @tracker = Tracker.new(app)
      @host = host
      @port = port
    end

    def start
      @puma = Puma::Server.new(@tracker, nil, log_writer: log_writer, min_threads: 1, max_threads: 4)
      listener = @puma.add_tcp_listener(@host, @port)
      @port = listener.addr[1]
      @puma.run
      self
    end

    def authority = "#{host}:#{port}"
    def base_url = "http://#{authority}"

    def wait_for_pending_requests(timeout: 5)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      sleep 0.005 while @tracker.pending.positive? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
      @tracker.pending.zero?
    end

    # Server-sent events do not end by themselves, and each one takes a thread of Puma until it notices that the page left.
    def close_streams(timeout: 1)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      until @tracker.streams.all? { |response| response.content_type.to_s.start_with?("text/event-stream") }
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

        sleep 0.005
      end
      @tracker.take_streams.each { |response| response.stream.abort }
    end

    # Runs the block, which closes the open connections, and waits for them.
    # Closing a connection runs the unsubscribed callbacks of its channels on a worker thread.
    def close_cable(timeout: 1)
      return yield unless defined?(::ActionCable::Engine)

      # Rails 8.2 moved the worker pool, and an app can replace the server that has it.
      server = ActionCable.server
      server = server.websocket_server if server.respond_to?(:websocket_server)
      return yield unless server.respond_to?(:worker_pool)

      # The next page can open a connection of its own. Action Cable can also keep one that closed while it opened.
      closing = ActionCable.server.connections.dup
      yield
      workers = server.worker_pool.executor
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      until closing.none? { |connection| websocket(connection).alive? } && workers.completed_task_count == workers.scheduled_task_count
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

        sleep 0.005
      end
    end

    # The body of a response can run code of the app after the tracker returned it. Puma names this phase "Read".
    def log_writer
      tracker = @tracker
      Puma::LogWriter.null.tap do |writer|
        writer.define_singleton_method(:unknown_error) do |error, _request = nil, phase = nil|
          tracker.record(error) if phase == "Read" && !error.is_a?(IOError) && !error.is_a?(SystemCallError)
        end
      end
    end
    private :log_writer

    # Rails 8.2 moved the WebSocket of a connection to its socket.
    def websocket(connection)
      connection = connection.send(:socket) if connection.respond_to?(:socket, true)
      connection.send(:websocket)
    end
    private :websocket

    def record_error(error) = @tracker.record(error)
    def take_errors = @tracker.take_errors
    def take_refusals = @tracker.take_refusals

    def stop
      @puma&.stop(true)
    end
  end
end
