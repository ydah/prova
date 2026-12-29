# frozen_string_literal: true

require "json"
require "playwright"
require "rails/generators"

module Prova
  module Generators
    class InstallGenerator < Rails::Generators::Base
      class_option :layout, type: :boolean, desc: "Use a dedicated layout for browser tests"
      class_option :skip_install, type: :boolean, desc: "Edit package.json without running npm"

      def install_playwright
        return if behavior == :revoke

        version = Playwright::COMPATIBLE_PLAYWRIGHT_VERSION
        path = File.join(destination_root, "package.json")
        package = File.exist?(path) ? JSON.parse(File.read(path)) : { "private" => true }
        dependencies = package["devDependencies"] ||= {}
        if dependencies["playwright"] != version
          dependencies["playwright"] = version
          create_file "package.json", JSON.pretty_generate(package) + "\n", force: true
        end
        run "npm install --save-dev --save-exact playwright@#{version}", abort_on_failure: true unless options[:skip_install]
      end

      def create_binstub
        create_file "bin/prova", <<~RUBY, skip: true
          #!/usr/bin/env ruby
          require_relative "../#{app_dir}config/boot"
          load Gem.bin_path("prova", "prova")
        RUBY
        chmod "bin/prova", 0o755 if behavior == :invoke
      end

      def configure_tests
        helper = File.join(destination_root, "spec/rails_helper.rb")
        if File.exist?(helper)
          append_to_file helper, "\nrequire \"prova/rspec\"\n" unless File.read(helper).match?(%r{^\s*require\s+["']prova/rspec["']})
          create_file "spec/browser/prova_spec.rb", <<~RUBY, skip: true
            require "rails_helper"

            RSpec.describe "Browser rendering" do
              it "displays a button" do
                root = mount "<button>Save</button>"
                expect(root.get_by_role("button", name: "Save")).to be_visible
              end
            end
          RUBY
        else
          create_file "test/browser/prova_test.rb", <<~RUBY, skip: true
            require "test_helper"
            require "prova/minitest"

            class ProvaTest < Prova::TestCase
              test "displays a button" do
                root = mount "<button>Save</button>"
                expect_element(root.get_by_role("button", name: "Save")).to_be_visible
              end
            end
          RUBY
        end
      end

      def ignore_files
        path = File.join(destination_root, ".gitignore")
        ignored = File.exist?(path) ? File.read(path) : ""
        lines = { "/node_modules" => %r{^(?:\*\*)?/?node_modules/?\*?$}, "/tmp/prova/" => %r{^/?tmp(?:/prova)?/?\*?$} }
                .filter_map { |line, pattern| "#{line}\n" unless ignored.match?(pattern) }.join
        return create_file(".gitignore", lines) unless File.exist?(path)

        append_to_file ".gitignore", "\n#{lines}" unless lines.empty?
      end

      def create_layout
        return unless options[:layout]

        # Turbo drops a response whose tracked asset tags differ from those on the page.
        path = File.join(destination_root, app_dir, "app/views/layouts/application.html.erb")
        tags = File.exist?(path) ? File.readlines(path, chomp: true).map(&:strip).grep(/\A<%= *(?:stylesheet|javascript|vite)_\w+.*%>\z/) : []
        if tags.empty?
          tags = ['<%= stylesheet_link_tag :app, "data-turbo-track": "reload" %>',
                  '<%= respond_to?(:javascript_importmap_tags) ? javascript_importmap_tags : javascript_include_tag("application", defer: true) %>']
        end
        create_file "#{app_dir}app/views/layouts/prova.html.erb", <<~ERB, skip: true
          <!doctype html>
          <html>
            <head>
              #{tags.join("\n    ")}
            </head>
            <body><%= yield %></body>
          </html>
        ERB
        create_file "#{app_dir}config/initializers/prova.rb", <<~RUBY, skip: true
          if Rails.env.test?
            Prova.configure { |config| config.layout = "prova" }
          end
        RUBY
      end

      private

      # An engine has its application in a directory of its tests.
      def app_dir = %w[test/dummy/ spec/dummy/].find { |dir| File.exist?(File.join(destination_root, dir, "config/boot.rb")) }.to_s
    end
  end
end
