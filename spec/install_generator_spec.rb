# frozen_string_literal: true

require "open3"
require "rails/generators"
require "tmpdir"

RSpec.describe "prova:install" do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Pathname.new(dir)
      example.run
    end
  end

  def generate(*options, **config)
    Rails::Generators.invoke("prova:install", ["--quiet", "--skip-install", *options], destination_root: @root.to_s, **config)
  end

  it "pins Playwright, keeps other packages and adds a Minitest example" do
    package = @root.join("package.json")
    package.write('{"devDependencies":{"esbuild":"0.25.0"}}')
    # It does not ask before it changes the file.
    expect_any_instance_of(Thor::Shell::Basic).not_to receive(:file_collision)
    generate
    expect(JSON.parse(package.read)["devDependencies"]).to eq(
      "esbuild" => "0.25.0", "playwright" => Playwright::COMPATIBLE_PLAYWRIGHT_VERSION
    )
    sample = @root.join("test/browser/prova_test.rb")
    expect(sample.read).to include("Prova::TestCase", "expect_element")
    sample.write("edited")
    generate
    expect(sample.read).to eq("edited")
    expect(@root.join("bin/prova")).to be_executable
    expect(@root.join("config/initializers/prova.rb")).not_to exist
  end

  it "installs the npm package, and stops if that fails" do
    @root.join("package.json").write("{}")
    @root.join("bin").mkdir
    commands = @root.join("commands")
    @root.join("bin/npm").write("#!/bin/sh\necho \"$@\" >> #{commands}\nexit $STATUS\n")
    @root.join("bin/npm").chmod(0o755)
    path = ENV.fetch("PATH")
    ENV["PATH"] = "#{@root.join("bin")}:#{path}"
    install = -> { Rails::Generators.invoke("prova:install", ["--quiet"], destination_root: @root.to_s) }
    ENV["STATUS"] = "0"
    install.call
    ENV["STATUS"] = "3"
    expect(&install).to raise_error(SystemExit)
    expect(commands.read.lines(chomp: true).uniq).to eq(["install --save-dev --save-exact playwright@#{Playwright::COMPATIBLE_PLAYWRIGHT_VERSION}"])
  ensure
    ENV["PATH"] = path
    ENV.delete("STATUS")
  end

  it "sets up RSpec and a dedicated layout once, preserving edits on a second run" do
    @root.join("spec").mkdir
    helper = @root.join("spec/rails_helper.rb")
    helper.write('require "rspec/rails"')
    generate("--layout")
    expect(@root.join("spec/browser/prova_spec.rb").read).to include('require "rails_helper"', "mount")
    expect(helper.read.lines.map(&:strip)).to eq(['require "rspec/rails"', 'require "prova/rspec"'])
    expect(JSON.parse(@root.join("package.json").read)).to include("private" => true)
    expect(@root.join(".gitignore").read).to eq("/node_modules\n/tmp/prova/\n")
    expect(@root.join("app/views/layouts/prova.html.erb").read).to include("stylesheet_link_tag", "javascript_importmap_tags", "yield")
    expect(@root.join("config/initializers/prova.rb").read).to include("Rails.env.test?", 'config.layout = "prova"')
    files = %w[bin/prova spec/browser/prova_spec.rb app/views/layouts/prova.html.erb config/initializers/prova.rb].map { |path| @root.join(path) }
    files.each { |file| file.write("edited") }
    generate("--layout")
    expect(files.map(&:read)).to all(eq("edited"))
    expect(helper.read.scan("prova/rspec").size).to eq(1)
  end

  it "keeps package.json when it is destroyed" do
    generate
    package = @root.join("package.json")
    package.write('{"devDependencies":{"playwright":"1.0.0"}}')
    generate(behavior: :revoke)
    expect(package.read).to eq('{"devDependencies":{"playwright":"1.0.0"}}')
    expect(@root.join("bin/prova")).not_to exist
  end

  it "uses the dummy app of an engine" do
    boot = @root.join("test/dummy/config/boot.rb")
    boot.dirname.mkpath
    boot.write("")
    generate("--layout")
    expect(@root.join("bin/prova").read).to include('require_relative "../test/dummy/config/boot"')
    expect(@root.join("test/dummy/app/views/layouts/prova.html.erb")).to exist
    expect(@root.join("test/dummy/config/initializers/prova.rb")).to exist
    expect(@root.join("app")).not_to exist
  end

  it "loads the dummy app of an engine in the command" do
    environment = @root.join("spec/dummy/config/environment.rb")
    environment.dirname.mkpath
    environment.write("abort 'loaded'")
    output, = Open3.capture2e(RbConfig.ruby, "-rprova", File.expand_path("../exe/prova", __dir__), "watch", chdir: @root.to_s)
    expect(output).to include("loaded")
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
