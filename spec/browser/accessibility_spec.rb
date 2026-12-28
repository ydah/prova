require "rails_helper"

RSpec.describe "Accessibility checks" do
  it "accepts an accessible component" do
    root = mount(CounterComponent.new)
    expect(root).to be_accessible
    expect { expect(root).not_to be_accessible }.to raise_error(RSpec::Expectations::ExpectationNotMetError, /Expected accessibility violations/)
  end

  it "names the rule, its impact and the elements" do
    root = mount('<img src="data:,"><button class="save"></button>')
    expect { expect(root).to be_accessible }.to raise_error(RSpec::Expectations::ExpectationNotMetError) { |error|
      expect(error.message).to match(/button-name \(critical\).*<button class="save">/m).and include("image-alt")
    }
    expect(root.get_by_role("button")).not_to be_accessible
  end

  it "skips rules and limits tags on request" do
    root = mount("<button></button>")
    expect(root).to be_accessible(except: ["button-name"])
    expect(root).to be_accessible(except: "button-name")
    expect(root).to be_accessible(tags: ["wcag2aaa"])
    expect(root).to be_accessible(tags: ["image-alt"])
  end

  it "raises if there is nothing to check" do
    ["<dialog><button></button></dialog>", "<dialog style='display: block; visibility: hidden'><button></button></dialog>"].each do |html|
      expect { expect(mount(html).locator("dialog")).to be_accessible }.to raise_error(Prova::Error, /hidden/)
    end
    expect { expect(mount("<p>x</p>")).to be_accessible(tags: %w[wcag2a wcag2x]) }.to raise_error(Prova::Error, /does not know the tags wcag2x/)
    expect { expect(mount("<p>x</p>")).to be_accessible(tags: ["wcag22a"]) }.to raise_error(Prova::Error, /No axe-core rule.*wcag22a/)
    expect(mount('<div class="contents" style="display: contents"><p hidden>x</p></div>').locator(".contents")).to be_accessible
  end

  it "checks the whole page", isolation: :test do
    mount("<button></button>")
    expect { expect(page).to be_accessible }.to raise_error(RSpec::Expectations::ExpectationNotMetError, /button-name/)
  end

  it "finishes while the test holds the clock" do
    page.clock.install
    page.clock.pause_at(Time.now + 60)
    expect(mount("<button>Save</button>")).to be_accessible
    expect(page.evaluate("new Promise(resolve => { setTimeout(() => resolve('ran')); Promise.resolve().then(() => resolve('held')) })")).to eq("held")
  end

  it "explains how to install axe-core", isolation: :test do
    allow(Prova.config).to receive(:axe_path).and_return("missing/axe.min.js")
    expect { expect(mount("<p>x</p>")).to be_accessible }.to raise_error(Prova::Error, /npm install --save-dev axe-core/)
  end
end
