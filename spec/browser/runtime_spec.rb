require "rails_helper"

RSpec.describe "Browser runtime", isolation: :context do
  it "warns once when it cannot check Stimulus connections" do
    page.evaluate("delete window.Stimulus")
    expect { mount '<section data-controller="disclosure"></section>' }.to output(/window.Stimulus/).to_stderr
    expect { mount '<section data-controller="disclosure"></section>' }.not_to output.to_stderr
  end

  it "reports an outstanding Turbo navigation before a missing Stimulus connection" do
    page.evaluate("delete window.Stimulus")
    page.evaluate('document.documentElement.setAttribute("aria-busy", "true")')
    allow(Prova.config).to receive(:settle_timeout).and_return(0)
    expect { mount '<section data-controller="disclosure"></section>' }.to output(/waiting for turbo-drive/).to_stderr
  end

  it "warns about a Turbo Frame that does not load" do
    expect { mount '<turbo-frame id="missing" src="/nope"></turbo-frame>' }
      .to output(%r{Turbo Frame "missing" did not load /nope}).to_stderr
    expect { mount '<turbo-frame id="todos" src="/todos"></turbo-frame>' }.not_to output.to_stderr
  end

  it "does not warn about a Turbo Frame in an error response" do
    root = nil
    expect { root = mount('<turbo-frame id="todos" src="/todos?invalid=1"></turbo-frame>') }.not_to output.to_stderr
    expect(root.inner_text).to eq("invalid")
  end

  it "does not warn about a Turbo Frame that loads after an interrupted request" do
    expect do
      mount <<~HTML
        <turbo-frame id="todos" src="/todos?slow"></turbo-frame>
        <script>{ const frame = document.querySelector("turbo-frame"); setTimeout(() => { frame.src = "/todos" }) }</script>
      HTML
      page.evaluate("document.querySelector('turbo-frame').loaded")
      render_turbo_stream("")
    end.not_to output.to_stderr
  end

  it "applies a Turbo Stream before returning" do
    root = mount('<p id="target">before</p>')
    texts = Array.new(5) do |index|
      render_turbo_stream(%(<turbo-stream action="update" target="target"><template>#{index}</template></turbo-stream>))
      root.inner_text
    end
    expect(texts).to eq(%w[0 1 2 3 4])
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

  it "leaves predicate matchers to values that are not elements" do
    expect([]).to be_empty
    expect([1]).not_to be_empty
    expect { expect([1]).to be_empty }.to raise_error(RSpec::Expectations::ExpectationNotMetError, "expected `[1].empty?` to be true")
    expect(mount("<p></p>").locator("p")).to be_empty
  end
end
