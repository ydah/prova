class TodosController < ApplicationController
  def index
    raise "boom from server" if params[:boom]
    sleep 0.2 if params.key?(:slow)
    return render(html: helpers.turbo_frame_tag("todos") { "invalid" }, status: :unprocessable_content) if params[:invalid]

    @todos = Todo.order(:id)
  end

  def create
    render inline: "<h1>invalid</h1>", layout: "application", formats: [:html], content_type: "text/html", status: :unprocessable_content
  end
end
