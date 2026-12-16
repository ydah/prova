class CounterComponent < ViewComponent::Base
  def initialize(start: 0, label: "カウント")
    @start = start
    @label = label
  end
end
