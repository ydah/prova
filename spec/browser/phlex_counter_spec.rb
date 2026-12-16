require "rails_helper"

RSpec.describe PhlexCounter do
  it "Phlex のコンポーネントも同じ書き方で試せる" do
    root = mount described_class.new(start: 4)

    root.get_by_role("button", name: "+1").click

    expect(root.get_by_role("status")).to have_text("5")
  end
end
