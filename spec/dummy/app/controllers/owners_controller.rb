class OwnersController < ApplicationController
  def show
    render html: helpers.turbo_frame_tag("owner") { request.env["warden"].user&.title || "guest" }
  end
end
