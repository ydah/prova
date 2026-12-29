# frozen_string_literal: true

require "prova"
require "active_support/test_case"

module Prova
  module MinitestLifecycle
    extend ActiveSupport::Concern

    included do
      class_attribute :prova_isolation, :prova_context_options, instance_writer: false
      # The setup blocks belong to the test, and they need the fixtures.
      set_callback :setup, :before, :begin_prova_test, prepend: true
    end

    class_methods do
      def isolation(mode)
        self.prova_isolation = mode
      end

      def context_options(**options)
        self.prova_context_options = options
      end

      # The parent of parallel workers needs the classes of the errors that they send.
      def inherited(test_case)
        super
        require "playwright"
      end
    end

    def begin_prova_test
      Prova.session.context_options = prova_context_options
      Prova.session.begin_test("#{self.class.name}##{name}", unit: self.class.name, isolation: prova_isolation)
    end

    # Teardown blocks belong to the test too. Reset the page after them, before the transaction of the fixtures ends.
    def run_callbacks(kind, *)
      return super unless kind == :teardown

      capture_exceptions { super }
      finish_prova_test
    end

    private

    def finish_prova_test
      result = Prova.session.finish_test(failed: !passed? && !skipped?)
      result.notes.unshift(*CapybaraHint.for(failures.first&.error))
      result.lines.each { |line| puts line }
      result.raise_if_failed!(::Minitest::Assertion, method(name).source_location)
    end
  end

  class TestCase < ActiveSupport::TestCase
    include ActiveJob::TestHelper if defined?(ActiveJob::TestHelper)
    include Prova::DSL
    include Prova::MinitestLifecycle
  end
end
