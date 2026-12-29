# frozen_string_literal: true

require "prova"

RSpec.configure do |config|
  config.define_derived_metadata(file_path: %r{(?:\A|/)spec/browser/}) do |metadata|
    metadata[:type] ||= :browser
  end

  # The browser client, and what a request passes before it reaches the app.
  config.filter_gems_from_backtrace "playwright-ruby-client", "concurrent-ruby", "puma", "rack", "rack-session", "railties", "propshaft"
  config.backtrace_exclusion_patterns << %r{/lib/prova/(?:rspec|watch)\.rb|/(?:exe|bin)/prova\b}
  # The helpers of the other types in rspec-rails.
  config.include RSpec::Rails::RailsExampleGroup, type: :browser if defined?(RSpec::Rails::RailsExampleGroup)
  # For perform_enqueued_jobs. RailsExampleGroup includes it since rspec-rails 8.0.5.
  config.include ActiveJob::TestHelper, type: :browser if defined?(ActiveJob::TestHelper)
  config.include Prova::DSL, type: :browser
  # RSpec has a matcher of this name. It ignores the block, and the test passes without the expectations in it.
  config.include(Module.new do
    def within(*, &block)
      return super if block.nil? || method(:within).super_method.owner != RSpec::Matchers

      raise NoMethodError.new("undefined method 'within'", :within, receiver: self)
    end
  end, type: :browser)
  # Reserve the place of the matchers here, so that modules included later take precedence.
  matchers = Module.new
  config.include matchers, type: :browser
  config.when_first_matching_example_defined(type: :browser) do
    [Prova::Matchers::Matcher, Prova::Accessibility, Prova::Screenshot].each do |matcher|
      matcher.include RSpec::Matchers::Composable
      matcher.prepend Prova::Matchers::RememberFailure
    end
    matchers.include Prova::Matchers
  end

  # The around hooks of the example run inside this one, before begin_test.
  config.around(:each, type: :browser) do |example|
    Prova.session.context_options = example.metadata[:context_options]
    Prova.session.track_changes
    example.run
  end

  config.prepend_before(:each, type: :browser) do |example|
    file = example.example_group.parent_groups.last.metadata[:file_path]
    # RSpec describes a one-liner after it runs. Until then, only its location tells it from the others.
    name = example.full_description
    name += example.description if example.metadata[:description].empty?
    Prova.session.begin_test(name, unit: file, isolation: example.metadata[:isolation])
  end

  # Run inside rspec-rails’ transaction, before it rolls back.
  config.after(:each, type: :browser) do |example|
    # With :aggregate_failures, RSpec sets the exception after this hook.
    error = example.exception || RSpec::Support.failure_notifier.try(:failures)&.first
    result = Prova.session.finish_test(failed: !error.nil?)
    result.notes.unshift(*Prova::CapybaraHint.for(error))
    result.notes.unshift(*Prova::CapybaraHint.conflict(self)) if error
    (example.metadata[:extra_failure_lines] ||= []).concat(result.lines) if result.lines.any?
    result.raise_if_failed!(Prova::JavaScriptError, example.metadata.values_at(:absolute_file_path, :line_number))
  end
end
