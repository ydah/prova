module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :name

    def connect
      self.name = cookies.signed[:name] || "guest"
      raise "boom from connect" if name == "boom_on_connect"
      reject_unauthorized_connection if name == "stranger"
    end
  end
end
