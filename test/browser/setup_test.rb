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

class TeardownTest < Prova::TestCase
  test "runs the teardown blocks on the page of the test, and resets it even if one fails" do
    texts = []
    failing = Class.new(Prova::TestCase) do
      teardown { texts << page.locator("p").inner_text && raise("broken teardown") }
      define_method(:test_mount) { mount("<p>x</p>") }
    end
    original = Prova.config.artifacts_dir
    result = Dir.mktmpdir do |dir|
      Prova.config.artifacts_dir = dir
      failing.new(:test_mount).tap { |test| capture_io { test.run } }
    end
    assert_equal ["x"], texts
    assert_includes result.failures.first.message, "broken teardown"
    assert_equal 0, page.locator("p").count
  ensure
    Prova.config.artifacts_dir = original
  end
end
