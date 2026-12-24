# frozen_string_literal: true

require_relative "lib/prova/version"

Gem::Specification.new do |spec|
  spec.name = "prova"
  spec.version = Prova::VERSION
  spec.authors = ["Yudai Takada"]
  spec.email = ["t.yudai92@gmail.com"]
  spec.summary = "Test Rails components in a real browser with RSpec or Minitest"
  spec.homepage = "https://ydah.github.io/prova/"
  spec.metadata = {
    "source_code_uri" => "https://github.com/ydah/prova",
    "changelog_uri" => "https://github.com/ydah/prova/blob/master/CHANGELOG.md"
  }
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir["exe/prova", "lib/**/*", "README.md", "CHANGELOG.md", "LICENSE.txt"]
  spec.bindir = "exe"
  spec.executables = ["prova"]

  spec.add_dependency "actionpack", ">= 8.0"
  spec.add_dependency "chunky_png", "~> 1.4"
  spec.add_dependency "listen", "~> 3.9"
  spec.add_dependency "playwright-ruby-client", "~> 1.65.1"
  spec.add_dependency "puma", ">= 6.0"
  spec.add_dependency "railties", ">= 8.0"
end
