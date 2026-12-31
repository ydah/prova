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
      updated = File.binread(path)
      expect(updated).not_to eq(baseline)

      mount "<button>Save</button>"
      ENV["PROVA_UPDATE_SCREENSHOTS"] = "true"
      check.call
      expect(File.binread(path)).not_to eq(updated)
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

    it "takes one image if it is the baseline" do
      compare("")
      box = page.locator("#box")
      images = 0
      box.define_singleton_method(:screenshot) { |**options| super(**options).tap { images += 1 } }
      expect(Prova::Screenshot.new("box", @file, 5_000).matches?(box)).to be(true)
      expect(images).to eq(1)
    end

    it "waits for the end of an animation that looks the same for a moment" do
      box = mount('<div id="box" style="width: 20px; height: 10px"></div>').locator("#box")
      box.evaluate(<<~JS)
        (box) => {
          const start = performance.now();
          const paint = () => {
            if (performance.now() - start < 300) return requestAnimationFrame(paint);
            box.style.background = "red";
          };
          paint();
        }
      JS
      expect(Prova::Screenshot.new("box", @file, 5_000).matches?(box)).to be(false)
      expect(box.evaluate("(box) => box.style.background")).to eq("red")
    end

    it "does not wait for an animation that never ends and changes nothing" do
      box = mount('<div id="box" style="width: 20px; height: 10px"></div>').locator("#box")
      box.evaluate("(box) => { const paint = () => { if (box.isConnected) requestAnimationFrame(paint) }; paint() }")
      screenshot = Prova::Screenshot.new("box", @file, 5_000)
      expect(screenshot.matches?(box)).to be(false)
      expect(screenshot.failure_message).to start_with("Created ")
      expect(Prova::Screenshot.new("box", @file, 5_000).matches?(box)).to be(true)
    end

    it "shows what keeps changing" do
      box = mount('<div id="box" style="width: 20px; height: 10px"></div>').locator("#box")
      box.evaluate(<<~JS)
        (box) => {
          let count = 0;
          const paint = () => {
            box.style.background = `rgb(${count++ % 256}, 0, 0)`;
            if (box.isConnected) requestAnimationFrame(paint);
          };
          paint();
        }
      JS
      screenshot = Prova::Screenshot.new("box", @file, 1_500)
      expect(screenshot.matches?(box)).to be(false)
      expect(screenshot.failure_message).to match(/did not stabilize within 1500ms \(200 pixels changed between the last two images\)/)
      expect(File).to exist(screenshot.failure_message[/red in (.+)/, 1])
      expect(Dir.glob("#{File.dirname(@file)}/__screenshots__/*")).to be_empty
    end

    {
      "that loads slowly" => ["%s", "img"],
      "with loading=lazy below the viewport" => ['<div><p style="height: 900px"></p>%s</div>', "div"],
      "in a shadow root" => ['<div style="height: 20px"><template shadowrootmode="open">%s</template></div>', "div"]
    }.each do |name, (html, selector)|
      it "waits for an image #{name}" do
        svg = '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><rect width="20" height="10"/></svg>'
        allow(Rails.application).to receive(:call).and_wrap_original do |call, env|
          next call.call(env) unless env["PATH_INFO"] == "/slow.svg"

          sleep 0.7
          [200, { "content-type" => "image/svg+xml" }, [svg]]
        end
        image = %(<img src="/slow.svg?#{name.hash}" width="20" height="10" #{"loading=lazy" if name.include?("lazy")}>)
        target = mount(format(html, image)).locator(selector)
        match = -> { Prova::Screenshot.new("image", @file, 5_000).matches?(target) }
        match.call
        page.wait_for_timeout(1_000)
        expect(match.call).to be(true)
      end
    end

    it "waits for an image that does not load only if the element has it, and then takes the element as it is" do
      page.route("**/never.png", ->(_route, _request) {})
      root = mount('<div id="other"><img src="/never.png" width="20" height="10"></div><div id="box">x</div>')
      images = %w[box other].map do |id|
        count = 0
        element = root.locator("##{id}")
        element.define_singleton_method(:screenshot) { |**options| super(**options).tap { count += 1 } }
        screenshot = Prova::Screenshot.new(id, @file, 3_000)
        screenshot.matches?(element)
        expect(screenshot.failure_message).to start_with("Created")
        count
      end
      expect(images.first).to be <= 3
      expect(images.last).to be > 1
    end

    it "reports an element that is not there" do
      mount("<p>Hi</p>")
      expect { Prova::Screenshot.new("box", @file, 200).matches?(page.locator("#box")) }.to raise_error(Playwright::TimeoutError, /#box/)
    end

    it "compares a whole page" do
      compare("")
      matches = -> { Prova::Screenshot.new("page", @file, 5_000).matches?(page) }
      matches.call
      expect(matches.call).to be(true)
      compare("background: #f00")
      expect(matches.call).to be(false)
    end

    it "removes the images of a difference that is gone" do
      compare("")
      images = compare("background: #000").last.scan(/(?:saved to|red in) (.+?\.png)/).flatten
      expect(images.map { |path| File.exist?(path) }).to eq([true, true])
      compare("")
      expect(images.map { |path| File.exist?(path) }).to eq([false, false])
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
