module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :name

    def connect
      self.name = cookies.signed[:name] || "guest"
    end
  end
end
