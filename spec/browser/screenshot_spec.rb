require "rails_helper"
require "tmpdir"
require "chunky_png"

RSpec.describe "Screenshot comparison" do
  it "creates a baseline, detects a change and updates only when requested" do
    original = ENV.delete("PROVA_UPDATE_SCREENSHOTS")
    Dir.mktmpdir do |dir|
      button = mount("<button>Save</button>").get_by_role("button")
      check = lambda do
        instance_eval('expect(button).to match_screenshot("save")', File.join(dir, "button_spec.rb"))
      end

      expect { check.call }.to raise_error(RSpec::Expectations::ExpectationNotMetError, /Created/)
      path = Dir.glob("#{dir}/__screenshots__/*-#{Prova.config.browser}-*.png").fetch(0)
      baseline = File.binread(path)
      check.call

      mount "<button>Save as draft</button>"
      expect { check.call }.to raise_error(RSpec::Expectations::ExpectationNotMetError, /differs/)
      expect(File.binread(path)).to eq(baseline)
      ENV["PROVA_UPDATE_SCREENSHOTS"] = "1"
      check.call
      expect(File.binread(path)).not_to eq(baseline)
    end
  ensure
    ENV["PROVA_UPDATE_SCREENSHOTS"] = original
  end

  describe "with a baseline" do
    around do |example|
      Dir.mktmpdir do |dir|
        @file = File.join(dir, "box_spec.rb")
        original = Prova.config.artifacts_dir
        Prova.config.artifacts_dir = dir
        example.run
      ensure
        Prova.config.artifacts_dir = original
      end
    end

    def compare(style, **options)
      box = mount(%(<div id="box" style="width: 20px; height: 10px; background: #fff; #{style}"><i></i></div>)).locator("#box")
      screenshot = Prova::Screenshot.new("box", @file, 5_000, **options)
      [screenshot.matches?(box), screenshot.failure_message]
    end

    it "keeps the actual images of files with the same name in different directories" do
      actual = %w[a b].map do |directory|
        @file = File.join(Prova.config.artifacts_dir, directory, "box_spec.rb")
        compare("")
        compare("border-left: 2px solid #000").last[/Actual image saved to (.+?\.png)/, 1]
      end
      expect(actual.uniq.size).to eq(2)
    end

    it "marks changed pixels and accepts up to max_diff_pixels" do
      compare("")
      changed = "border-left: 2px solid #000; box-sizing: border-box"
      matched, message = compare(changed)
      expect(matched).to be(false)
      expect(message).to include("20 pixels changed")
      diff = ChunkyPNG::Image.from_file(message[/red in (.+)/, 1])
      expect(diff.pixels.count(ChunkyPNG::Color.rgb(255, 0, 0))).to eq(20)
      expect(compare(changed, max_diff_pixels: 19).first).to be(false)
      expect(compare(changed, max_diff_pixels: 20).first).to be(true)
    end

    it "keeps a copy of a new baseline with the artifacts" do
      copy = compare("").last[/A copy is in (.+)/, 1]
      expect(copy).to start_with(Prova.config.artifacts_dir)
      expect(File.binread(copy)).to eq(File.binread(Dir.glob("#{File.dirname(@file)}/__screenshots__/*").first))
    end

    it "compares a whole page" do
      compare("")
      matches = -> { Prova::Screenshot.new("page", @file, 5_000).matches?(page) }
      matches.call
      expect(matches.call).to be(true)
      compare("background: #f00")
      expect(matches.call).to be(false)
    end

    it "names the characters that a name can have" do
      expect { match_screenshot("保存-button_1") }.not_to raise_error
      expect { match_screenshot("save button") }.to raise_error(ArgumentError, /letters, digits, - and _.*"save button"/)
    end

    it "describes itself and a match that was not expected" do
      compare("")
      matcher = Prova::Screenshot.new("box", @file, 5_000)
      expect(matcher.description).to eq('match screenshot "box"')
      expect(matcher.failure_message_when_negated).to include("not to match")
    end

    it "expects a difference from an existing baseline when negated" do
      box = mount('<div id="box" style="width: 20px; height: 10px"></div>').locator("#box")
      check = -> { expect(box).not_to Prova::Screenshot.new("box", @file, 5_000) }
      expect(&check).to raise_error(RSpec::Expectations::ExpectationNotMetError, /Created/)
      expect(&check).to raise_error(RSpec::Expectations::ExpectationNotMetError, /not to match/)
      box.evaluate("(box) => { box.style.background = '#f00' }")
      check.call
    end

    it "reports a size change" do
      compare("")
      expect(compare("width: 30px")).to match([false, /size changed from 20x10 to 30x10/])
    end

    it "passes capture options to Playwright" do
      compare("", style: "#box { background: #00f !important }")
      expect(compare("background: #f00", style: "#box { background: #00f !important }").first).to be(true)
    end
  end
end
