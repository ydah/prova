# frozen_string_literal: true

require "puma"
require "puma/server"
require "puma/log_writer"

module Prova
  class Server
    class Tracker
      def initialize(app)
        @app = app
        @mutex = Mutex.new
        @pending = 0
        @errors = []
      end

      def call(env)
        @mutex.synchronize { @pending += 1 }
        # The browser can hold a response from an earlier test. It adds Cache-Control if the page asks for a 304 itself.
        %w[HTTP_IF_NONE_MATCH HTTP_IF_MODIFIED_SINCE].each { |name| env.delete(name) } unless env["HTTP_CACHE_CONTROL"]
        @app.call(env)
      rescue StandardError, ScriptError => e
        record(e)
        raise
      ensure
        @mutex.synchronize { @pending -= 1 }
      end

      # Action Cable can report an error in more than one place.
      def record(error) = @mutex.synchronize { @errors |= [error] }
      def pending = @mutex.synchronize { @pending }
      def take_errors = @mutex.synchronize { @errors.slice!(0..) }
    end

    attr_reader :host, :port

    def initialize(app, host: "127.0.0.1", port: 0)
      @tracker = Tracker.new(app)
      @host = host
      @port = port
    end

    def start
      @puma = Puma::Server.new(@tracker, nil, log_writer: Puma::LogWriter.null, min_threads: 1, max_threads: 4)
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

    # Rails 8.2 moved the WebSocket of a connection to its socket.
    def websocket(connection)
      connection = connection.send(:socket) if connection.respond_to?(:socket, true)
      connection.send(:websocket)
    end
    private :websocket

    def record_error(error) = @tracker.record(error)
    def take_errors = @tracker.take_errors

    def stop
      @puma&.stop(true)
    end
  end
end
