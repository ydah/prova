require "rails_helper"

RSpec.describe CounterComponent do
  it "ボタンを押すと数が増える" do
    counter = mount described_class.new(start: 1)

    counter.get_by_role("button", name: "+1").click

    expect(counter.get_by_role("status", name: "カウント")).to have_text("2")
  end

  it "ブロックで渡した内容を描画する" do
    counter = mount(described_class.new) { "メモ" }

    expect(counter.get_by_text("メモ")).to be_visible
  end
end
