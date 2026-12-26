require "rails_helper"

Prova.configure { |config| config.artifacts_dir = ENV.fetch("PROVA_TEST_ARTIFACTS") }

RSpec.describe "失敗の見え方", type: :browser do
  it "アサーションの失敗: スクリーンショットと DOM が残る" do
    counter = mount CounterComponent.new(start: 1)

    expect(counter.get_by_role("status")).to have_text("99", timeout: 300)
  end

  it "JavaScript のエラー: テストが失敗になる" do
    root = mount %(<button type="button" onclick="notDefinedFunction()">壊れたボタン</button>)

    root.get_by_role("button").click

    expect(root.get_by_role("button")).to be_visible
  end

  it "サーバー側の例外: テストに届く" do
    root = mount %(<turbo-frame id="boom" src="/todos?boom=1">読み込み中</turbo-frame>)

    expect(root.locator("turbo-frame#boom")).to be_attached
  end

  it "Capybara のメソッド: 代わりの書き方が分かる" do
    mount("<button>Save</button>").click_on("Save")
  end

  it "存在しない要素のクリック: 何を待っていたかが分かる" do
    root = mount CounterComponent.new

    root.get_by_role("button", name: "存在しない").click(timeout: 300)
  end

  it { expect(mount("<p>one</p>")).to have_text("two", timeout: 300) }
  it { expect(mount("<p>one</p>")).to have_text("three", timeout: 300) }

  %w[boom boom_on_connect boom_on_close].each do |name|
    it "raises in Action Cable: #{name}" do
      cookies[:name] = ActionDispatch::TestRequest.create.cookie_jar.tap { |jar| jar.signed[:name] = name }[:name]
      mount(inline: '<%= turbo_stream_from "greeting", channel: GreetingChannel %>')
    end
  end
end
