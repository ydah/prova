class ApplicationController < ActionController::Base
  helper_method def current_owner = @current_owner ||= request.env["warden"].user
end
