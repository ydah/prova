Rails.application.routes.draw do
  resources :todos, only: :index
  resource :profile, only: :show
  get "up" => "rails/health#show", as: :rails_health_check
end
