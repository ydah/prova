class OwnersController < ApplicationController
  def show
    render html: helpers.turbo_frame_tag("owner") { current_owner&.title || "guest" }
  end
end
