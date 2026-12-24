require "test_helper"
require "prova/minitest"

class SetupTest < Prova::TestCase
  setup do
    page.on("dialog", ->(dialog) { dialog.accept })
    page.viewport_size = { width: 400, height: 300 }
    @root = mount("<p>x</p>")
  end

  2.times do |index|
    test "belongs to test #{index + 1}" do
      assert_equal [true, 400], page.evaluate("[confirm('Sure?'), innerWidth]")
      assert_equal 1, @root.locator("p").count
    end
  end
end

class AfterSetupTest < Prova::TestCase
  test "starts without the setup of another class" do
    assert_equal [false, 1280], page.evaluate("[confirm('Sure?'), innerWidth]")
  end
end
