class GreetingChannel < ApplicationCable::Channel
  def subscribed
    return reject if name == "rejected"
    raise "boom from channel" if name == "boom"

    transmit("<turbo-stream action='append' target='greeting'><template>Hello #{name}</template></turbo-stream>")
  end

  def unsubscribed
    return unless name == "writer"

    sleep 0.05
    Todo.create!(title: "written on unsubscribe")
  end
end
