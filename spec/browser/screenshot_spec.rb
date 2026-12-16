require "rails_helper"
require "tmpdir"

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
end
