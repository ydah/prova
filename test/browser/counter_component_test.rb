require "test_helper"
require "prova/minitest"

class CounterComponentBrowserTest < Prova::TestCase
  test "ボタンを押すと数が増える" do
    counter = mount CounterComponent.new(start: 1)

    counter.get_by_role("button", name: "+1").click

    expect_element(counter.get_by_role("status")).to_have_text("2")
  end

  test "Turbo Frame が未コミットのレコードを読み込む" do
    Todo.create!(title: "牛乳を買う")

    frame = mount TodoFrameComponent.new

    expect_element(frame.get_by_role("listitem")).to_have_text("牛乳を買う")
  end

  test "ジョブからのブロードキャストを受け取れる" do
    root = mount(inline: '<%= turbo_stream_from "todos" %><ul id="list"></ul>')
    perform_enqueued_jobs { Turbo::StreamsChannel.broadcast_append_later_to("todos", target: "list", html: "<li>届いた行</li>") }
    expect_element(root).to_contain_text("届いた行")
  end

  test "アクセシビリティを検査する" do
    expect_element(mount(CounterComponent.new)).to_be_accessible
    error = assert_raises(Minitest::Assertion) { expect_element(mount("<button></button>")).to_be_accessible }
    assert_includes error.message, "button-name"
  end

  test "続けて検査できる" do
    root = mount(CounterComponent.new)
    before = assertions
    expect_element(root).to_be_accessible.to_contain_text("0")
    assert_equal 2, assertions - before
  end

  test "スクリーンショットを比べる" do
    Dir.mktmpdir do |dir|
      root = mount("<p>Save</p>")
      check = ->(code) { instance_eval("->(root) { expect_element(root).#{code} }", File.join(dir, "a_test.rb")).call(root) }

      assert_includes assert_raises(Minitest::Assertion) { check.call('not_to_match_screenshot("a")') }.message, "Created"
      check.call('to_match_screenshot("a").to_have_text("Save")')
      assert_includes assert_raises(Minitest::Assertion) { check.call('not_to_match_screenshot("a")') }.message, "not to match"
      root.evaluate("(root) => { root.textContent = 'Changed' }")
      check.call('not_to_match_screenshot("a").to_have_text("Changed")')
      assert_includes assert_raises(Minitest::Assertion) { check.call('to_match_screenshot("a")') }.message, "differs"
    end
  end

  test "checks an attribute with its value" do
    link = mount('<a href="/up">up</a>').get_by_role("link")

    expect_element(link).to_have_attribute("href", "/up").not_to_have_attribute("href", "/down")
    expect_element(link, timeout: 100).to_have_attribute("href", value: "/up")
    error = assert_raises(Minitest::Assertion) { expect_element(link, timeout: 100).to_have_attribute("href", "/down") }
    assert_includes error.message, "timeout 100ms"
  end

  test "CSS で隠れている本文は見えない" do
    disclosure = mount(DisclosureComponent.new(summary: "詳細")) { "本文です" }

    expect_element(disclosure.get_by_text("本文です")).not_to_be_visible
  end
end
