# frozen_string_literal: true

require "prova"
require "active_support/test_case"

module Prova
  module MinitestLifecycle
    extend ActiveSupport::Concern

    included do
      class_attribute :prova_isolation, instance_writer: false
      # The setup blocks belong to the test, and they need the fixtures.
      set_callback :setup, :before, :begin_prova_test, prepend: true
    end

    class_methods do
      def isolation(mode)
        self.prova_isolation = mode
      end
    end

    def begin_prova_test
      Prova.session.begin_test("#{self.class.name}##{name}", unit: self.class.name, isolation: prova_isolation)
    end

    def after_teardown
      result = Prova.session.finish_test(failed: !passed? && !skipped?)
      result.notes.unshift(*CapybaraHint.for(failures.first&.error))
      result.lines.each { |line| puts line }
      result.raise_if_failed!(::Minitest::Assertion, method(name).source_location)
    ensure
      super
    end
  end

  class TestCase < ActiveSupport::TestCase
    include ActiveJob::TestHelper if defined?(ActiveJob::TestHelper)
    include Prova::DSL
    include Prova::MinitestLifecycle
  end
end
