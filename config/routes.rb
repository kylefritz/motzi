Rails.application.routes.draw do
  devise_for :users, controllers: { registrations: "registrations" }
  ActiveAdmin.routes(self)

  root to: "home#show"

  # Liveness check for the host's healthcheck (Railway): 200 once Rails boots.
  get "/up", to: "rails/health#show", as: :rails_health_check

  get  "/about",     to: "about#show"
  get  "/subscribe", to: "subscribe#show"
  get  "/contact",   to: "contact#show"
  post "/contact",   to: "contact#create"

  get "/robots.txt",  to: "seo#robots",  format: false, defaults: { format: :text }
  get "/sitemap.xml", to: "seo#sitemap", format: false, defaults: { format: :xml }

  # admin-only: leave marketing-site preview mode
  delete "/marketing_preview", to: "marketing_preview#destroy", as: :marketing_preview

  # pay for credit items
  resources :credit_items, only: [ :new, :create ]

  # preview other menus
  resources :menus, only: [ :show ]

  # get the menu for the week
  get "/menu", to: "menus#show", as: :current_menu

  # pizza night and other pre-orders (#449): one link that stays the same
  # every week (the Instagram bio), showing the next pre-order menu
  get "/pizza", to: "preorders#show", as: :preorder
  get "/preorder", to: redirect("/pizza")

  # one-click unsubscribe: mailbox providers POST to the List-Unsubscribe URL
  # in our emails, which is the menu link (ApplicationMailer)
  post "/menu", to: "email_preferences#unsubscribe"

  # token-guarded uptime probe target (404s unless UPTIME_PROBE_TOKEN matches)
  get "/health/admin", to: "health#admin"

  # create/update order for a menu
  resources :orders, only: [ :create, :update ]

  # email preference settings
  resource :email_preferences, only: [ :update ]

  # sign in
  get "/auth" => redirect("/users/sign_in")
  get "/login" => redirect("/users/sign_in")
  get "/signin" => redirect("/users/sign_in")

  # sign out
  get "/logout" => redirect("/signout")
  get "/signout" => "home#signout"

  # mounted admin-only apps
  authenticate :user, ->(user) { user.is_admin? } do
    get "/admin/pickup_lists/:date", to: "admin/pickup_lists#show", as: :admin_pickup_list

    mount Blazer::Engine, at: "/blazer"
    mount MissionControl::Jobs::Engine, at: "/jobs"
  end

  # admin error tracking — auth is enforced in the controller via
  # redirect_unless_user_is_admin! so non-admin users see a redirect
  # rather than a 404 from a route-level constraint.
  namespace :admin do
    resources :error_events, only: [ :index, :show ] do
      member do
        post :resolve
        post :unresolve
      end
    end
  end

  # browser error ingest — accepts a session, posts errors to error_events
  resources :error_events, only: [ :create ]

  post "/reply_ingress", to: "reply_ingress#create"

  # Stripe payment_intent.succeeded (#412)
  post "/stripe/webhooks", to: "stripe_webhooks#create"

  # Error feedback API (used by error pages)
  namespace :api do
    resources :feedbacks, only: [ :create ]
  end

  # Custom error pages (404/422 are controller-rendered; 500 falls through to public/500.html)
  match "/404", to: "errors#not_found", via: :all
  match "/422", to: "errors#unprocessable", via: :all
  match "/500", to: "errors#internal_server_error", via: :all

  # review emails in development
  if Rails.env.development?
    mount LetterOpenerWeb::Engine, at: "/letter_opener"
    get "/dev/login_as_admin", to: "dev#login_as_admin"
  end
end
