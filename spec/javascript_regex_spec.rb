# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Regexps in the browser", type: :browser do
  it "match as in Ruby" do
    root = mount("<p>Error: card 1f</p>")
    [/\AError/, /1f\z/, /1f\Z/, /\AError: card \h+\z/, /[\h-]f/, /card \s # a comment [
      1f/x, /\AError: #{/card/}/, /r{,2}o/].each do |pattern|
      expect(root).to have_text(pattern)
      expect { expect(root).not_to have_text(pattern, timeout: 50) }.to raise_error(/not expected to have text/), pattern.inspect
    end
    [/\Acard/, /card\z/, /\\A/, /[#]/].each { |pattern| expect(root).not_to have_text(pattern) }
    expect(root.get_by_text(/\AError/)).to have_count(1)
    expect(page).not_to have_url(/\Aharness/)
  end

  it "are refused if JavaScript would read them differently" do
    root = mount("<p>x</p>")
    [/\p{Alpha}/, /[[:alpha:]]/, /[a-z&&[^b]]/, /\R/, /#{/a b/}c/x].each do |pattern|
      expect { expect(root).not_to have_text(pattern) }.to raise_error(ArgumentError, /as JavaScript, which does not have/)
    end
  end
end
