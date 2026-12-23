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
        @app.call(env)
      rescue StandardError, ScriptError => e
        @mutex.synchronize { @errors << e }
        raise
      ensure
        @mutex.synchronize { @pending -= 1 }
      end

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

    def take_errors = @tracker.take_errors

    def stop
      @puma&.stop(true)
    end
  end
end
