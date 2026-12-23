class ProfilesController < ApplicationController
  def new
    cookies[:name] = { value: params[:name], httponly: true }
    head :ok
  end

  def show
    name = cookies.signed[:name] or return head(:unauthorized)

    render html: helpers.turbo_frame_tag("profile") { name }
  end
end
