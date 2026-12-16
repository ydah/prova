require "rails_helper"

class CounterComponentPreview < ViewComponent::Preview
  def with_start(start: 0)
    render CounterComponent.new(start: start)
  end
end

RSpec.describe "ViewComponent helpers" do
  it "mounts a parameterized preview without replacing the Playwright page" do
    root = mount_preview(:with_start, from: CounterComponentPreview, params: { start: 7 })
    root.get_by_role("button").click
    expect(page.get_by_role("status")).to have_text("8")
  end

  it "uses the selected request, controller and variant during rendering" do
    with_controller_class(TodosController) do
      with_request_url("/todos?x=1") do
        with_variant(:phone) do
          root = mount(inline: "<%= request.fullpath %> <%= controller.class %> <%= lookup_context.variants.first %>")
          expect(root).to have_text("/todos?x=1 TodosController phone")
        end
      end
    end

    expect(mount(inline: "<%= controller.class %>")).to have_text("ApplicationController")
  end
end
