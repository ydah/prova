# frozen_string_literal: true

require "playwright"

module Prova
  # The client sends ignoreCase: false for the matchers without that option, which turns off the i of a regexp.
  module ExpectedValues
    private

    def to_expected_text_values(items, ignore_case: nil, **options)
      raise ArgumentError, "Expected an array of values, got #{items.inspect}" unless items.respond_to?(:each)

      super
    end
  end
  Playwright::LocatorAssertionsImpl.prepend(ExpectedValues)
  Playwright::PageAssertionsImpl.prepend(ExpectedValues)

  # The client searches for the text "5i" if it gets the number 5.
  module LocatorText
    private

    def escape_for_text_selector(text, exact)
      return super if text.is_a?(Regexp) || text.to_json.start_with?('"')

      raise ArgumentError, "Expected the text to find to be a string or regexp, got #{text.inspect}"
    end
  end
  Playwright::LocatorUtils.prepend(LocatorText)

  module Matchers
    def match_screenshot(name, timeout: Prova.config.expect_timeout, **options)
      Screenshot.new(name, caller_locations(1, 1).first.path, timeout, **options)
    end

    def be_accessible(**options) = Accessibility.new(**options)

    def self.assert(target, timeout, negated, name, *args, **kwargs)
      # The client takes the value of an attribute only as a keyword.
      *args, kwargs[:value] = args if name.end_with?("to_have_attribute") && args.length == 2
      if kwargs.key?(:value) && kwargs[:value].nil?
        raise ArgumentError, "have_attribute cannot compare with nil. To check that the attribute is missing, use not_to have_attribute(#{args.first.inspect})"
      end
      kwargs[:timeout] = Configuration.milliseconds(kwargs[:timeout]) if kwargs.key?(:timeout)
      check_target(target, name)
      if name.end_with?("to_have_css") && args.length == 1
        raise ArgumentError, "have_css compares a CSS property, such as have_css(\"color\", \"rgb(0, 0, 0)\"). " \
                             "To find an element, check that root.locator(#{args.first.inspect}) is visible"
      end
      target._assertions(timeout, negated, nil).public_send(name, *args, **kwargs)
    end

    def self.check_target(target, name)
      accepted = { Playwright::Locator => Playwright::LocatorAssertions, Playwright::Page => Playwright::PageAssertions }
                 .select { |_, assertions| assertions.method_defined?(name) }.keys
      return if accepted.empty? || accepted.any? { |type| target.is_a?(type) }

      subject = accepted.include?(Playwright::Locator) ? "an element. Pass the locator that `mount` returns" : "the page. Pass `page`"
      raise Error, "#{name.to_s.sub(/\A(?:not_)?to_/, "")} checks #{subject} instead of a #{target.class}"
    end
    private_class_method :check_target

    # RSpec evaluates the parts of a compound matcher again to build its failure message.
    # Repeat a failure instead of waiting for the element once more.
    module RememberFailure
      def matches?(actual)
        return false if failure_message && @failed_on.equal?(actual)

        super.tap { |matched| @failed_on = matched ? nil : actual }
      end
    end

    class Matcher
      attr_reader :failure_message
      alias failure_message_when_negated failure_message

      def initialize(method_name, args, kwargs)
        @method_name = method_name
        @args = args
        @kwargs = kwargs
      end

      def matches?(actual) = run(actual, false)
      def does_not_match?(actual) = run(actual, true)

      def description
        [@method_name.delete_prefix("to_").tr("_", " "), *@args.map(&:inspect)].join(" ")
      end

      private

      def run(actual, negated)
        # These matchers hide the ones that RSpec derives, such as be_empty for an array.
        predicate = "#{@method_name.delete_prefix("to_be_")}?"
        if @method_name.start_with?("to_be_") && !actual.respond_to?(:_assertions)
          @failure_message = "expected `#{actual.inspect}.#{predicate}` to be #{!negated}"
          return !!actual.public_send(predicate, *@args, **@kwargs) != negated
        end

        Matchers.assert(actual, Prova.config.expect_timeout, negated, @method_name, *@args, **@kwargs)
        true
      rescue Playwright::AssertionError => e
        @failure_message = e.message
        false
      end
    end

    names = Playwright::LocatorAssertions.instance_methods(false) + Playwright::PageAssertions.instance_methods(false)
    names.map(&:to_s).grep(/\Ato_/).uniq.each do |name|
      define_method(name.delete_prefix("to_")) { |*args, **kwargs| Matcher.new(name, args, kwargs) }
    end
  end
end
