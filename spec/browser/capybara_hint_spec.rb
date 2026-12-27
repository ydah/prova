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
    expect(hint { select "M", from: "Size" }).to include("does not have select", "select_option")
    expect(hint { accept_confirm { nil } }).to include("does not have accept_confirm", "dialog.accept")
    expect(hint { expect(page).to have_no_css(".note") }).to include("does not have have_no_css", "have_count(0)")
    expect(hint { expect(page).to have_content("Hello") }).to include("does not have have_content", "contain_text")
  end

  it "names replacements that work" do
    html = <<~HTML
      <p class="note">Hello</p><div class="card">Hello</div><trix-editor contenteditable style="display: block; height: 20px"></trix-editor>
      <button>Save</button><a href="#x">Edit</a><label>Name <input></label><label>Agree <input type="checkbox"></label>
      <label>Small <input type="radio"></label><label>Size <select><option>M</option></select></label><label>Image <input type="file"></label>
    HTML
    absent = %w[has_no_content? has_no_text? has_no_css? has_no_selector? assert_no_text assert_no_selector]
    # These leave the page, need a file or check a URL.
    others = %w[visit refresh render_inline attach_file take_screenshot has_current_path? expect has_checked_field?]
    described_class::REPLACEMENTS.except(*others).each do |name, code|
      root = mount(absent.include?(name) ? "<p>Bye</p>" : html)
      expect { binding.eval(code.delete_suffix(" before the action")) }.not_to raise_error, "#{name}: #{code}"
      expect(root.count).to eq(1)
    end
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
    expect { expect(root.get_by_text(5)).to have_count(0) }.to raise_error(ArgumentError, /string or regexp, got 5/)
    expect { expect(root.locator("p")).to have_attribute("id", nil) }.to raise_error(ArgumentError, /not_to have_attribute\("id"\)/)
    expect { expect(root.locator("select")).not_to have_values("red") }.to raise_error(ArgumentError, /array.*"red"/)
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
