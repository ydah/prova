# frozen_string_literal: true

require "prova"

[Prova::Matchers::Matcher, Prova::Screenshot].each { |matcher| matcher.include RSpec::Matchers::Composable }

RSpec.configure do |config|
  config.define_derived_metadata(file_path: %r{(?:\A|/)spec/browser/}) do |metadata|
    metadata[:type] ||= :browser
  end

  config.include Prova::DSL, type: :browser
  config.include Prova::Matchers, type: :browser

  config.prepend_before(:each, type: :browser) do |example|
    file = example.example_group.parent_groups.last.metadata[:file_path]
    Prova.session.begin_test(example.full_description, unit: file, isolation: example.metadata[:isolation])
  end

  # Run inside rspec-rails’ transaction, before it rolls back.
  config.after(:each, type: :browser) do |example|
    result = Prova.session.finish_test(failed: !example.exception.nil?)
    if result.artifacts.any?
      lines = (example.metadata[:extra_failure_lines] ||= [])
      result.artifacts.each { |path| lines << "[prova] #{path}" }
    end
    result.raise_if_failed!(Prova::JavaScriptError)
  end
end
