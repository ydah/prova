class GreetingChannel < ApplicationCable::Channel
  def subscribed
    transmit("<turbo-stream action='append' target='greeting'><template>Hello #{name}</template></turbo-stream>")
  end
end
