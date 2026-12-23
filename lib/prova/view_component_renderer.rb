# frozen_string_literal: true

require "view_component/test_helpers"

module Prova
  # Keep ViewComponent's Capybara page off the test instance.
  class ViewComponentRenderer < Renderer
    include ViewComponent::TestHelpers

    def vc_test_controller_class = @controller_class
    def vc_test_request = @vc_test_request ||= super.tap { |request| request.host = @host }

    def request = vc_test_request

    private

    def view_context = vc_test_controller.view_context
  end
end
