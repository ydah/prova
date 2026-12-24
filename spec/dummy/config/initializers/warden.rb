Rails.application.config.middleware.use Warden::Manager do |manager|
  manager.intercept_401 = false
  manager.serialize_into_session(&:id)
  manager.serialize_from_session { |id| Todo.find_by(id: id) }
end
