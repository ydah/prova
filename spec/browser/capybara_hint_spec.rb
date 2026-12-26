require "rails_helper"

RSpec.describe Prova::CapybaraHint do
  def hint
    yield
    nil
  rescue StandardError, RSpec::Expectations::ExpectationNotMetError => e
    described_class.for(e)
  end

  it "names the replacement for a method of Capybara" do
    root = mount("<p>Hello</p>")
    expect(hint { root.find("p") }).to include("does not have find", "root.locator")
    expect(hint { click_on "Save" }).to include("does not have click_on")
    expect(hint { expect(page).to have_content("Hello") }).to include("does not have have_content", "contain_text")
  end

  it "ignores other errors" do
    expect(hint { nil.find }).to be_nil
    expect(hint { raise NoMethodError, "no receiver" }).to be_nil
    expect(hint { expect([]).to have_content("Hello") }).to be_nil
    expect(described_class.for(nil)).to be_nil
  end

  it "does not skip the block of within" do
    expect(hint { within(".card") { raise "not reached" } }).to include("does not have within")
    expect([1.05]).to include(within(0.1).of(1))
  end
end
