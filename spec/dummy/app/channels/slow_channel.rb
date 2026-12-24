class SlowChannel < ApplicationCable::Channel
  def subscribed = sleep(0.3)
end
