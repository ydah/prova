# frozen_string_literal: true

require "rails_helper"

RSpec.describe Prova::SourceMap do
  let(:map) do
    # Line 3 of the bundle: column 5 is a.js:3:3 and column 10 is a.js:3:10. Line 4: column 1 is broken_controller.js:2:1.
    { version: 3, sources: ["../src/a.js", "../../javascript/controllers/broken_controller.js"], mappings: ";;IAEE,KAAO;ACDT" }
  end
  let(:files) { { "/assets/app-1.js" => "x\n//# sourceMappingURL=/assets/app-2.js.map\n", "/assets/app-2.js.map" => JSON.generate(map) } }

  def resolve(text)
    app = ->(env) { files.key?(env["PATH_INFO"]) ? [200, {}, [files[env["PATH_INFO"]]]] : [404, {}, ["none"]] }
    described_class.new("http://127.0.0.1:1", app).resolve(text)
  end

  it "replaces a position in a bundle with the one in its source" do
    text = "boom\n    at go (http://127.0.0.1:1/assets/app-1.js:3:12)\n    at http://127.0.0.1:1/assets/app-1.js:3:5\n    at x@http://127.0.0.1:1/assets/app-1.js:4:1"
    expect(resolve(text)).to eq("boom\n    at go (src/a.js:3:10)\n    at src/a.js:3:3\n    at x@app/javascript/controllers/broken_controller.js:2:1")
  end

  it "reads a map inside the bundle" do
    files["/assets/app-1.js"] = "//# sourceMappingURL=data:application/json;base64,#{[JSON.generate(map)].pack("m0")}"
    expect(resolve("http://127.0.0.1:1/assets/app-1.js:3:5")).to eq("src/a.js:3:3")
  end

  it "reads the long lines of a minified bundle, including code without a source" do
    # Column 1001 is a.js:1:1001 and column 1033 is a.js:1:986.
    files["/assets/app-2.js.map"] = JSON.generate(map.merge(mappings: "A,w+BAAw+B,gCAAf"))
    positions = [1000, 1001, 1032, 1033].map { |column| resolve("http://127.0.0.1:1/assets/app-1.js:1:#{column}") }
    expect(positions).to eq(["http://127.0.0.1:1/assets/app-1.js:1:1000", "src/a.js:1:1001", "src/a.js:1:1001", "src/a.js:1:986"])
  end

  it "keeps a position whose source has no usable name" do
    [[nil, nil], ["~foo", "~foo"], []].each do |sources|
      files["/assets/app-2.js.map"] = JSON.generate(map.merge(sources:))
      expect(resolve("http://127.0.0.1:1/assets/app-1.js:3:5")).to end_with("app-1.js:3:5")
    end
  end

  it "does not request a page again for the position of an inline script" do
    files["/todos/1"] = files["/assets/app-1.js"]
    expect(resolve("http://127.0.0.1:1/todos/1:3:5")).to eq("http://127.0.0.1:1/todos/1:3:5")
  end

  it "keeps a position that no map covers" do
    ["http://127.0.0.1:1/assets/app-1.js:1:1", "http://127.0.0.1:1/assets/none.js:3:5", "https://example.com/assets/app-1.js:3:5"].each do |text|
      expect(resolve(text)).to eq(text)
    end
    files["/assets/app-2.js.map"] = "not json"
    expect(resolve("http://127.0.0.1:1/assets/app-1.js:3:5")).to end_with("app-1.js:3:5")
  end
end
