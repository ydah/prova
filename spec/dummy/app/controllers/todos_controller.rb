class TodosController < ApplicationController
  def index
    raise "boom from server" if params[:boom]

    @todos = Todo.order(:id)
  end
end
