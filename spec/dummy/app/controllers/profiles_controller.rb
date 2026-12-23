class ProfilesController < ApplicationController
  def show
    name = cookies.signed[:name] or return head(:unauthorized)

    render html: helpers.turbo_frame_tag("profile") { name }
  end
end
