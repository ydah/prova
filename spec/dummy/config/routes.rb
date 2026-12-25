Rails.application.routes.draw do
  resources :todos, only: %i[index create]
  resource :profile, only: %i[new show]
  resource :owner, only: :show
  get "up" => "rails/health#show", as: :rails_health_check
end
