require "test_helper"
require "prova/minitest"

class SkipTest < Prova::TestCase
  test "does not save failure artifacts for a skipped test" do
    original = Prova.config.artifacts_dir
    Dir.mktmpdir do |dir|
      Prova.config.artifacts_dir = dir
      skipped = Class.new(Prova::TestCase) { define_method(:test_later) { mount("<p>x</p>") && skip("later") } }
      assert_predicate skipped.new(:test_later).run, :skipped?
      assert_empty Dir.children(dir)
    end
  ensure
    Prova.config.artifacts_dir = original
  end
end
