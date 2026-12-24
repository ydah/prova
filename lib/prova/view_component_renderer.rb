# frozen_string_literal: true

require "view_component/test_helpers"

module Prova
  # Keep ViewComponent's Capybara page off the test instance.
  class ViewComponentRenderer < Renderer
    include ViewComponent::TestHelpers

    def vc_test_controller_class = @controller_class
    def vc_test_request = @vc_test_request ||= super.tap { |request| request.host = @host }

    def request = vc_test_request
    def controller = vc_test_controller

    private

    # The harness already has the layout. Its scripts would run again inside #prova-root.
    def __vc_test_helpers_build_controller(...)
      super.tap { |controller| controller.define_singleton_method(:determine_layout) { |*, **| { layout: false } } }
    end
  end
end
