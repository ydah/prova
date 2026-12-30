require "rails_helper"

class CounterComponentPreview < ViewComponent::Preview
  def with_start(start: 0)
    render CounterComponent.new(start: start)
  end
end

class LaidOutComponentPreview < ViewComponent::Preview
  layout "application"

  def counter = render(CounterComponent.new)
end

class CookieComponent < ViewComponent::Base
  def call = tag.p(helpers.cookies[:name])
end

class CookieComponentPreview < ViewComponent::Preview
  def with_cookie = render(CookieComponent.new)
end

RSpec.describe "ViewComponent helpers" do
  it "mounts a parameterized preview without replacing the Playwright page" do
    root = mount_preview(:with_start, from: CounterComponentPreview, params: { start: 7 })
    root.get_by_role("button").click
    expect(page.get_by_role("status")).to have_text("8")
  end

  it "mounts a preview without the layout, whose scripts would run again" do
    [mount_preview(:with_start, from: CounterComponentPreview), mount_preview(:counter, from: LaidOutComponentPreview)].each do |root|
      expect(root.locator("script, link, footer")).to have_count(0)
    end
  end

  it "renders a preview with the cookies of the browser" do
    cookies[:name] = "Alice"
    expect(mount_preview(:with_cookie, from: CookieComponentPreview)).to have_text("Alice")
  end

  it "rejects a block for a preview" do
    expect { mount_preview(:with_start, from: CounterComponentPreview) { "text" } }.to raise_error(ArgumentError, /block/)
  end

  it "takes the name of a variant as a string or in an array" do
    [["phone"], [[:phone]], [:phone]].each do |variants|
      with_variant(*variants) { expect(mount(inline: "<%= lookup_context.variants.inspect %>")).to have_text("[:phone]") }
    end
  end

  it "names a parameter that the preview does not take" do
    expect { mount_preview(:with_start, from: CounterComponentPreview, params: { "start" => 7, first: 7 }) }
      .to raise_error(ArgumentError, "CounterComponentPreview#with_start does not take first")
    expect(mount_preview(:with_start, from: CounterComponentPreview, params: { "start" => 7 })).to contain_text("7")
    expect { mount_preview(:with_first, from: CounterComponentPreview, params: { start: 7 }) }.to raise_error(/with_first is not a valid preview/)
  end

  it "loads a full page for a preview" do
    root = mount_preview(:with_start, from: CounterComponentPreview, params: { start: 7 }, navigate: true, layout: "application")
    root.get_by_role("button").click
    expect(root.get_by_role("status")).to have_text("8")
    expect(page.url).to include("/__prova__/mounts/")
    expect(page.locator("#account")).to have_count(1)
  end

  it "uses the selected request, controller and variant during rendering" do
    root = with_controller_class(TodosController) do
      with_request_url("/todos?x=1") do
        with_variant(:phone) do
          mount(inline: "<%= request.fullpath %> <%= controller.class %> <%= lookup_context.variants.first %>")
        end
      end
    end
    expect(root).to have_text("/todos?x=1 TodosController phone")

    expect(mount(inline: "<%= controller.class %>")).to have_text("ApplicationController")
  end
end
