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
