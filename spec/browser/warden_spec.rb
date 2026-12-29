require "rails_helper"

RSpec.describe "Warden" do
  include Warden::Test::Helpers

  after { Warden.test_reset! }

  let(:owner) do
    { inline: '<p><%= current_owner&.title || "guest" %></p><%= turbo_frame_tag "owner", src: owner_path %>' }
  end

  def expect_owner(name)
    root = mount(**owner)
    expect(root.locator("p")).to have_text(name)
    expect(root.locator("turbo-frame")).to have_text(name)
  end

  it "renders a component for a guest" do
    expect_owner("guest")
  end

  it "signs in while rendering and in the browser, and signs out again" do
    expect_owner("guest")
    login_as Todo.create!(title: "Alice")
    2.times { expect_owner("Alice") }
    logout
    expect_owner("guest")
  end

  it "signs in every Turbo Frame that loads at once" do
    login_as Todo.create!(title: "Alice")
    frame = '<turbo-frame id="owner" src="/owner"></turbo-frame>'
    3.times { expect(mount(frame * 3).locator("turbo-frame").all_inner_texts).to eq(%w[Alice Alice Alice]) }
  end

  it "loads the routes before a component renders, because Devise adds its helpers with them" do
    page
    loaded = false
    allow(Rails.application.routes_reloader).to receive(:execute_unless_loaded) { loaded = true }
    expect(mount(inline: "<%= routes.call %>", locals: { routes: -> { loaded } })).to have_text("true")
  end

  it "loads the routes before it renders the layout for the first time" do
    loaded = false
    errors = []
    allow(Rails.application.routes_reloader).to receive(:execute_unless_loaded) { loaded = true }
    allow(Prova.config).to receive(:layout).and_return(-> { loaded ? "layouts/application" : raise("no routes") })
    session = Prova::Session.new(Prova.config)
    ActiveSupport::Notifications.subscribed(->(event) { errors << event.payload[:exception] }, "process_action.action_controller") { session.start }
    expect(errors).to eq([nil])
  ensure
    session&.stop
  end

  it "renders the layout for the user" do
    login_as Todo.create!(title: "Alice")
    mount("<p>x</p>", navigate: true)
    expect(page.locator("#account")).to have_text("Alice")
    mount("<p>x</p>")
    expect(page.locator("#account")).to have_text("Alice")
  end

  it "starts each test signed out" do
    mount("<p>x</p>")
    expect(page.locator("#account")).to have_text("")
    expect_owner("guest")
  end

  it "keeps Current attributes set by the test" do
    Current.person = "Alice"
    expect(mount(inline: "<%= Current.person %>")).to have_text("Alice")
  end
end
