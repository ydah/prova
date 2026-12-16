# frozen_string_literal: true

require "prova"
require "active_support/test_case"

module Prova
  module MinitestLifecycle
    def before_setup
      super
      Prova.session.begin_test("#{self.class.name}##{name}", unit: self.class.name)
    end

    def after_teardown
      result = Prova.session.finish_test(failed: !passed?)
      result.artifacts.each { |path| puts "[prova] #{path}" }
      raise result.server_errors.first if result.server_errors.any?
      if Prova.config.fail_on_js_errors && result.js_errors.any?
        raise ::Minitest::Assertion, "ページで JavaScript エラーが発生しました:\n#{result.js_errors.join("\n")}"
      end
    ensure
      super
    end
  end

  class TestCase < ActiveSupport::TestCase
    include Prova::DSL
    include Prova::MinitestLifecycle
  end
end
