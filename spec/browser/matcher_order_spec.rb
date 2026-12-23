require "rails_helper"

module OwnMatchers
  def have_count(expected) = eq(expected)
end

RSpec.configure { |config| config.include OwnMatchers, own_matchers: true }

RSpec.describe "Matcher precedence", :own_matchers do
  it "keeps matchers that the application includes after Prova" do
    expect(method(:have_count).owner).to eq(OwnMatchers)
    expect(method(:have_text).owner).to eq(Prova::Matchers)
  end
end
