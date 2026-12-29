require "rails_helper"

RSpec.describe "Browser isolation" do
  context "with a test override", isolation: :test do
    2.times do |index|
      it "starts example #{index + 1} with a fresh window" do
        expect(page.evaluate("window.seenByProva")).to be_nil
        page.evaluate("window.seenByProva = true")
      end
    end
  end

  context "with context options", context_options: { hasTouch: true, viewport: { width: 390, height: 844 } } do
    around do |example|
      page.route("**/fake", ->(route, _request) { route.fulfill(body: "fake") })
      example.run
    end

    it "opens the page with them and keeps the settings of an around hook" do
      root = mount('<button ontouchend="this.textContent = innerWidth">x</button>')
      root.get_by_role("button").tap_point
      expect(root).to have_text("390")
      expect(page.evaluate("fetch('/fake').then((response) => response.text())")).to eq("fake")
    end

    it("lets an example replace them", context_options: { locale: "ja-JP" }) { expect(page.evaluate("[navigator.language.slice(0, 2), innerWidth]")).to eq(["ja", 1280]) }
  end

  context "with settings changed by an around hook" do
    around do |example|
      page.viewport_size = { width: 375, height: 600 }
      example.run
    end

    it("applies them to the example") { expect(page.viewport_size).to eq(width: 375, height: 600) }
  end

  it "does not keep settings from an around hook" do
    expect(page.viewport_size).to eq(width: 1280, height: 720)
  end

  it "leaves the suite configuration unchanged" do
    expect(Prova.config.isolation).to eq(ENV.fetch("PROVA_ISOLATION", "file").to_sym)
  end

  it "skips the debugger in a headless run" do
    skip unless Prova.config.headless
    expect { pause }.to output(/isolation_spec.*HEADED=1/).to_stderr
  end

  it "opens the debugger if the browser has a window" do
    page
    allow(Prova.config).to receive(:headless).and_return(false)
    expect(page).to receive(:pause)
    pause
  end
end
