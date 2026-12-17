# frozen_string_literal: true

require "rails_helper"
require "tmpdir"

RSpec.describe Prova::Session do
  it "retains errors raised during reset and clears them before the next test" do
    Dir.mktmpdir do |dir|
      config = Prova::Configuration.new
      config.artifacts_dir = dir
      config.trace = :retain_on_failure
      session = described_class.new(config)

      session.begin_test("disconnect")
      session.mount <<~HTML
        <script>
          customElements.define("broken-widget", class extends HTMLElement {
            disconnectedCallback() { throw new Error("during reset") }
          })
        </script>
        <broken-widget></broken-widget>
      HTML
      result = session.finish_test(failed: false)
      expect(result.js_errors.join).to include("during reset")
      expect(result.artifacts.map { |path| File.basename(path) }).to eq(["trace.zip"])

      session.begin_test("clean")
      clean = session.finish_test(failed: false)
      expect(clean.js_errors).to be_empty
      expect(clean.artifacts).to be_empty

      config.fail_on_js_errors = false
      session.begin_test("ignored")
      session.mount '<script>throw new Error("ignored error")</script>'
      ignored = session.finish_test(failed: false)
      expect(ignored.js_errors.join).to include("ignored error")
      expect(ignored.artifacts).to be_empty
    ensure
      session&.stop
    end
  end
end
