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

  it "shows how to write an expectation in Minitest" do
    element = expect_element(mount("<p>Hello</p>"))
    expect(hint { element.have_text("Hello") }).to include("has no have_text", "expect_element(root).to_have_text")
    minitest = Class.new { include Prova::DSL }.new
    expect(hint { minitest.instance_eval { expect(1) } }).to include("does not have expect.", "expect_element(root)")
  end

  it "reads the message of an error that Minitest copied" do
    copy = ->(type) { NoMethodError.new("undefined method 'within' for an instance of #{type}") }
    expect(described_class.for(copy.call("Playwright::Locator"))).to include("does not have within")
    expect(described_class.for(copy.call("String"))).to be_nil
    expect(described_class.for(copy.call("Unknown"))).to be_nil
  end

  it "explains have_css with a selector" do
    root = mount("<p>Hello</p>")
    expect { expect(root).to have_css("p") }.to raise_error(ArgumentError, /compares a CSS property.*root\.locator\("p"\)/)
    expect(root.locator("p")).to have_css("display", "block")
  end

  it "says how to keep the methods of Prova in an app that includes Capybara everywhere" do
    expect(described_class.conflict(self)).to be_nil
    %i[page have_text].each do |name|
      stub_const("Capybara::Example", Module.new { define_method(name) { |*| nil } })
      expect(described_class.conflict(dup.extend(Capybara::Example))).to include('Move require "prova/rspec" after')
    end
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
