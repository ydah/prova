require "test_helper"
require "prova/minitest"

class IsolationTest < Prova::TestCase
  isolation :context

  2.times do |index|
    test "starts test #{index + 1} with a fresh browsing context" do
      assert_nil page.evaluate("window.name || null")
      page.evaluate("window.name = 'previous context'")
    end
  end
end

class ContextOptionsTest < Prova::TestCase
  context_options hasTouch: true

  test "opens the browser context with the options of the class" do
    assert_equal true, page.evaluate("'ontouchend' in window")
  end
end
