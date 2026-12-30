require "rails_helper"

RSpec.describe "Cookies" do
  # The helper from bin/rails generate authentication sets a signed cookie this way.
  def sign_in_as(name)
    ActionDispatch::TestRequest.create.cookie_jar.tap do |jar|
      jar.signed[:name] = name
      cookies["name"] = jar[:name]
    end
  end

  let(:profile) { { inline: '<p><%= cookies.signed[:name] %></p><%= turbo_frame_tag "profile", src: profile_path %>' } }

  it "sends a signed cookie while rendering and from the browser" do
    sign_in_as("Alice & Bob/日本")
    root = mount(**profile)
    expect(root.locator("p")).to have_text("Alice & Bob/日本")
    expect(root.locator("turbo-frame")).to have_text("Alice & Bob/日本")
  end

  %w[Alice Bob].each do |name|
    it "connects Action Cable as #{name}" do
      sign_in_as(name)
      root = mount(inline: '<p id="greeting"></p><%= turbo_stream_from "greeting", channel: GreetingChannel %>')
      expect(root.locator("p")).to have_text("Hello #{name}")
    end
  end

  it "returns at once if Action Cable rejects the subscription" do
    sign_in_as("rejected")
    expect { mount(inline: '<%= turbo_stream_from "greeting", channel: GreetingChannel %>') }.not_to output.to_stderr
  end

  it "prints no Ruby warnings for Action Cable" do
    verbose, $VERBOSE = $VERBOSE, true
    sign_in_as("alice")
    expect { mount(inline: '<%= turbo_stream_from "greeting", channel: GreetingChannel %>') }.not_to output.to_stderr
  ensure
    $VERBOSE = verbose
  end

  it "waits for a subscription that replaces a rejected one" do
    sign_in_as("rejected")
    mount(inline: '<div id="source"><%= turbo_stream_from "greeting", channel: GreetingChannel %></div>')
    slow = ApplicationController.render(inline: '<%= turbo_stream_from "slow", channel: SlowChannel %>', layout: false)
    render_turbo_stream(%(<turbo-stream action="update" target="source"><template>#{slow}</template></turbo-stream>))
    expect(page.locator("[channel=SlowChannel]").get_attribute("connected")).to eq("")
  end

  it "leaves out cookies of other sites" do
    page.context.add_cookies([{ name: "other", value: "1", url: "https://example.com" }])
    expect(cookies[:other]).to be_nil
    expect(mount(inline: "<%= cookies[:other].inspect %>")).to have_text("nil")
  end

  # WebKit can take a few milliseconds to share a cookie of the page.
  def wait_for_cookie(name) = 100.times { cookies[name] ? break : sleep(0.01) }

  it "reads cookies that the page changed while rendering the next component" do
    cookies["first"] = "1"
    page.evaluate("document.cookie = 'first=; max-age=0; path=/'; document.cookie = 'second=2; path=/'")
    wait_for_cookie("second")
    expect(mount(inline: "<%= [cookies[:first], request.cookies['second']].inspect %>")).to have_text('[nil, "2"]')
  end

  it "does not store the options of a cookie as its value" do
    expect { cookies[:name] = { value: "Bob", httponly: true } }.to raise_error(ArgumentError, /page\.context\.add_cookies/)
    expect(cookies[:name]).to be_nil
  end

  it "starts each test without cookies" do
    expect(cookies["name"]).to be_nil
    expect { mount(**profile) }.to output(/"profile" did not load/).to_stderr
  end

  it "replaces a cookie that the server set as HttpOnly" do
    page.goto("/profile/new?name=Alice")
    cookies["name"] = "Bob"
    expect(page.context.cookies.map { |cookie| cookie.values_at("name", "value") }).to eq([%w[name Bob]])
  end

  it "reads and deletes cookies" do
    cookies[:theme] = "dark mode"
    page.evaluate("document.cookie = 'from_page=a%20b'")
    wait_for_cookie("from_page")
    expect([cookies[:theme], cookies["from_page"]]).to eq(["dark mode", "a b"])
    cookies.delete(:theme)
    expect(cookies[:theme]).to be_nil
    expect(mount(inline: "<%= cookies[:theme].inspect %>")).to have_text("nil")
    cookies.store("theme=a==; path=/")
    expect(cookies[:theme]).to eq("a==")
    cookies.store("theme=; path=/; max-age=0; expires=Thu, 01 Jan 1970 00:00:00 GMT")
    expect(cookies[:theme]).to be_nil
  end
end
