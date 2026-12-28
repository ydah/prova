# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Regexps in the browser", type: :browser do
  it "match as in Ruby" do
    root = mount("<p>Error: card 1f</p>")
    [/\AError/, /1f\z/, /1f\Z/, /\AError: card \h+\z/, /[\h-]\h\z/, /card \s # a comment [
      1f/x, /\AError: #{/card/}/, /E{,2}r/].each do |pattern|
      expect(root).to have_text(pattern)
      expect { expect(root).not_to have_text(pattern, timeout: 50) }.to raise_error(/not expected to have text/), pattern.inspect
    end
    [/\Acard/, /card\z/, /\\A/, /[#]/, /card \s # a comment
      2f/x].each { |pattern| expect(root).not_to have_text(pattern) }
    expect(root.get_by_text(/\AError/)).to have_count(1)
    expect(page).not_to have_url(/\Aharness/)
  end

  it "know letters and characters outside ASCII" do
    root = mount("<p>5 items ✓ エラー 1件 🟡</p>")
    [/\bエラー\b/, /\u{2713}/, /[\u{2713 2714}]/, /\b5\b/, /1\B件/, /.\z/, /[\w\-.] items/, /5\ items/].each do |pattern|
      expect(root).to have_text(pattern)
      expect { expect(root).not_to have_text(pattern, timeout: 50) }.to raise_error(/not expected to have text/), pattern.inspect
    end
    [/\b1\b/, /[🔴🟢]/, /\A.{5}\z/].each { |pattern| expect(root).not_to have_text(pattern) }
  end

  it "can contain a slash" do
    root = mount('<a title="a/b" href="/a/b">a/b</a>')
    [root.get_by_title(%r{\Aa/b\z}), root.get_by_role("link", name: %r{a/b}), root.get_by_text(%r{a[/]b})].each { |link| expect(link).to have_count(1) }
    expect(root.locator("a")).to have_attribute("href", %r{\A/a/b\z})
  end

  it "can contain quotes in a chain of locators" do
    root = mount(%q(<ul><li>Bob's "a" `b` >> <button>Edit</button></li></ul>))
    [/Bob's/, /[']s/, /Bob\'s/, /s "a/, /a" `b/, /b` >>/, /(?<name>Bob)'/].each do |pattern|
      expect(root.locator("li").filter(hasText: pattern).get_by_role("button")).to have_count(1), pattern.inspect
    end
  end

  it "keep their option i in every matcher" do
    root = mount('<p class="Error" id="Main">x</p><input value="Error"><select multiple><option selected>Red</option></select>')
    page.evaluate("document.title = 'Error'")
    expect(page).to have_title(/error/i)
    expect(root.locator("p")).to have_class(/error/i).and have_id(/main/i)
    expect(root.locator("input")).to have_value(/error/i)
    expect(root.locator("select")).to have_values([/red/i])
    expect { expect(root.locator("p")).not_to have_class(/error/i, timeout: 50) }.to raise_error(/not expected to have class/)
  end

  it "are refused if JavaScript would read them differently" do
    root = mount("<p>x</p>")
    [/\p{Alpha}/, /[[:alpha:]]/, /[a-z&&[^b]]/, /\R/, /#{/a b/}c/x, /(?m:a.b)/].each do |pattern|
      expect { expect(root).not_to have_text(pattern) }.to raise_error(ArgumentError, /as JavaScript, which does not have/)
    end
  end
end
