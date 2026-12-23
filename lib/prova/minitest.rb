# frozen_string_literal: true

require "prova"
require "active_support/test_case"

module Prova
  module MinitestLifecycle
    extend ActiveSupport::Concern

    included do
      class_attribute :prova_isolation, instance_writer: false
    end

    class_methods do
      def isolation(mode)
        self.prova_isolation = mode
      end
    end

    def before_setup
      super
      Prova.session.begin_test("#{self.class.name}##{name}", unit: self.class.name, isolation: prova_isolation)
    end

    def after_teardown
      result = Prova.session.finish_test(failed: !passed? && !skipped?)
      result.artifacts.each { |path| puts "[prova] #{path}" }
      result.raise_if_failed!(::Minitest::Assertion)
    ensure
      super
    end
  end

  class TestCase < ActiveSupport::TestCase
    include Prova::DSL
    include Prova::MinitestLifecycle
  end
end
