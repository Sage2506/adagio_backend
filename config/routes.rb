Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check
  match "*path", to: "application#options", via: :options
  namespace :api do
    namespace :v1 do
      resource :balance, only: [ :show ]
      resources :additional_incomes, only: [ :index, :create, :destroy ]
      resources :alumn_guardians
      resources :alumns do
        put "associate", on: :member
        get "birthdays_by_month", on: :collection
      end
      resources :assistances
      resources :classrooms
      resources :disciplines
      resources :expenses, only: [ :index, :create, :destroy ]
      resources :guardians do
        put "associate", on: :member
      end
      resources :lessons
      resources :movements, only: [ :index ]
      resources :orders
      resources :payments
      resources :plan_disciplines
      resources :plans
      resources :products
      resources :subscription_payments
      resources :subscriptions do
        collection do
          get :monthly_income
        end

        member do
          put :rehabilitate
          post :add_credit
        end
      end
      resources :user_disciplines
      get "permissions/users", to: "users_permissions#index"
      resources :permissions, only: [ :index, :create ], param: :key do
        delete "", action: :destroy, on: :member
      end
      get "users/:user_id/permissions", to: "users_permissions#show"
      put "users/:user_id/permissions", to: "users_permissions#update"
      resources :users do
        post :reset_password, on: :member
        collection do
          get :paginated
          get :cognito_orphans
          post :reconcile
        end
      end
      # post "/auth/login", to: "authentication#login"
      # config/routes.rb
      post "auth/login", to: "auth#login"
      post "auth/complete_new_password", to: "auth#complete_new_password"
      post "auth/forgot_password", to: "auth#forgot_password"
      post "auth/confirm_forgot_password", to: "auth#confirm_forgot_password"
      post "auth/refresh", to: "auth#refresh"
      post "auth/logout", to: "auth#logout"
      get "auth/me", to: "auth#me"
    end
  end
  # Defines the root path route ("/")
  # root "posts#index"
end
