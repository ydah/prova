class PhlexCounter < Phlex::HTML
  def initialize(start: 0)
    @start = start
  end

  def view_template
    div(data: { controller: "counter", counter_count_value: @start }) do
      output(role: "status", data: { counter_target: "output" }) { @start.to_s }
      button(type: "button", data: { action: "counter#increment" }) { "+1" }
    end
  end
end
