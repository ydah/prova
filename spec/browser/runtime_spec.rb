require "rails_helper"

RSpec.describe "Browser runtime", isolation: :context do
  it "warns when it cannot check Stimulus connections" do
    page.evaluate("delete window.Stimulus")
    expect { mount '<section data-controller="disclosure"></section>' }.to output(/window.Stimulus/).to_stderr
  end

  it "waits for fetch before returning the mounted root" do
    page.route("**/slow", ->(route, _request) { route.fulfill(body: "ready") })
    root = mount <<~HTML
      <output></output>
      <script>
        fetch("/slow").then(response => {
          document.querySelector("output").textContent = response.ok ? "ready" : "failed"
        })
      </script>
    HTML
    expect(root.locator("output").text_content).to eq("ready")
  end
end
