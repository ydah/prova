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

  it "leaves the suite configuration unchanged" do
    expect(Prova.config.isolation).to eq(ENV.fetch("PROVA_ISOLATION", "file").to_sym)
  end

  it "skips the debugger in a headless run" do
    skip unless Prova.config.headless
    expect(pause).to be_nil
  end
end
