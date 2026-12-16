class DisclosureComponent < ViewComponent::Base
  def initialize(summary:)
    @summary = summary
  end
end
