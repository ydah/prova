# frozen_string_literal: true

require "rails/generators"
require "tmpdir"

RSpec.describe "prova:install" do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Pathname.new(dir)
      example.run
    end
  end

  def generate(*options)
    Rails::Generators.invoke("prova:install", ["--quiet", "--skip-install", *options], destination_root: @root.to_s)
  end

  it "pins Playwright, keeps other packages and adds a Minitest example" do
    package = @root.join("package.json")
    package.write('{"devDependencies":{"esbuild":"0.25.0"}}')
    generate
    expect(JSON.parse(package.read)["devDependencies"]).to eq(
      "esbuild" => "0.25.0", "playwright" => Playwright::COMPATIBLE_PLAYWRIGHT_VERSION
    )
    expect(@root.join("test/browser/prova_test.rb").read).to include("Prova::TestCase", "expect_element")
    expect(@root.join("bin/prova")).to be_executable
    expect(@root.join("config/initializers/prova.rb")).not_to exist
  end

  it "sets up RSpec and a dedicated layout once, preserving edits on a second run" do
    @root.join("spec").mkdir
    helper = @root.join("spec/rails_helper.rb")
    helper.write('require "rspec/rails"')
    generate("--layout")
    sample = @root.join("spec/browser/prova_spec.rb")
    expect(sample.read).to include('require "rails_helper"', "mount")
    sample.write("edited")
    generate("--layout")
    expect(sample.read).to eq("edited")
    expect(helper.read.lines.map(&:strip)).to eq(['require "rspec/rails"', 'require "prova/rspec"'])
    expect(@root.join(".gitignore").read).to eq("/node_modules\n/tmp/prova/\n")
    expect(@root.join("app/views/layouts/prova.html.erb").read).to include("stylesheet_link_tag", "javascript_importmap_tags", "yield")
    expect(@root.join("config/initializers/prova.rb").read).to include("Rails.env.test?", 'config.layout = "prova"')
  end

  it "ignores only what the app does not ignore yet" do
    ignore = @root.join(".gitignore")
    ignore.write("/tmp/*\n")
    2.times { generate }
    expect(ignore.read).to eq("/tmp/*\n\n/node_modules\n")
  end

  it "copies the asset tags of the application layout, because Turbo compares them" do
    layout = @root.join("app/views/layouts/application.html.erb")
    layout.dirname.mkpath
    tags = ['<%= stylesheet_link_tag "application", "data-turbo-track": "reload" %>',
            '<%= javascript_include_tag "application", "data-turbo-track": "reload", type: "module" %>', '<%= vite_client_tag %>']
    layout.write("<head>\n<%= csrf_meta_tags %>\n#{tags.map { |tag| "    #{tag}\n" }.join}</head><body><%= current_user.name %></body>\n")
    generate("--layout")
    copied = @root.join("app/views/layouts/prova.html.erb").read
    expect(copied.scan(/<%=.*%>/)).to eq([*tags, "<%= yield %>"])
  end
end
