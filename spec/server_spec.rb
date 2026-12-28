# frozen_string_literal: true

require "rails_helper"

RSpec.describe Prova::Server do
  let(:server) { described_class.new(Rails.application) }

  def seconds
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end

  it "does not wait for good for a connection that stays open" do
    websocket = double(alive?: true)
    # Rails 8.2 asks the socket of the connection.
    open = double(websocket: websocket, socket: double(websocket: websocket))
    ActionCable.server.add_connection(open)
    expect(seconds { Timeout.timeout(5) { server.close_cable(timeout: 0.1) {} } }).to be >= 0.1
  ensure
    ActionCable.server.remove_connection(open)
  end

  it "lets a streamed response end, but not for good, and closes server-sent events at once" do
    stream = Queue.new
    { "text/csv" => 0.1, "text/event-stream" => 60 }.each do |content_type, timeout|
      response = double(content_type:, stream: double(abort: nil))
      started = Queue.new
      thread = Thread.new { server.instance_variable_get(:@tracker).stream(response) { (started << true) && stream.pop } }
      started.pop
      waited = seconds { Timeout.timeout(5) { server.close_streams(timeout:) } }
      expect(waited).to be >= 0.1 if content_type == "text/csv"
      expect(response.stream).to have_received(:abort)
      stream << true
      thread.join
    end
  end

  it "lets the browser keep assets, but not what a controller rendered" do
    controls = [{}, { "action_controller.instance" => Object.new }].map do |env|
      app = ->(_) { [200, { "cache-control" => "public, max-age=60" }, []] }
      described_class::Tracker.new(app).call(env)[1]["cache-control"]
    end
    expect(controls).to eq(["public, max-age=60", "no-cache"])
  end

  it "reports an error in the body of a response, but not a browser that went away" do
    writer = server.send(:log_writer)
    writer.unknown_error(IOError.new("closed stream"), nil, "Read")
    writer.unknown_error(Errno::EPIPE.new, nil, "Read")
    writer.unknown_error(RuntimeError.new("bad request"), nil, "HTTP parse error")
    writer.unknown_error(RuntimeError.new("in the body"), nil, "Read")
    expect(server.take_errors.map(&:message)).to eq(["in the body"])
  end
end
