require "rails_helper"

RSpec.describe DisclosureComponent do
  it "CSS で隠れている本文が、ボタンを押すと見える" do
    disclosure = mount(described_class.new(summary: "詳細")) { "本文です" }
    button = disclosure.get_by_role("button", name: "詳細")
    body = disclosure.get_by_text("本文です")

    expect(body).to be_hidden

    button.click

    expect(body).to be_visible
    expect(button).to have_attribute("aria-expanded", "true")
  end

  it "否定のマッチャーも、条件が成り立つまで待ってから判定する" do
    disclosure = mount(described_class.new(summary: "詳細")) { "本文です" }

    expect(disclosure.get_by_text("本文です")).not_to be_visible
    expect(disclosure.get_by_role("button", name: "存在しない")).not_to be_attached
  end
end
