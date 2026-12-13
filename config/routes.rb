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

  # the on-page marketing editor (#544): an admin saves a page's words and
  # sections, and uploads photos for it
  resources :marketing_pages, only: [ :update ], param: :slug do
    post :photos, on: :member
  end

  # "Ask Kyle to change something" (#544): admins and pizza chefs
  resources :change_requests, only: [ :index, :create ] do
    get :picture, on: :member
  end

  # admin-only: leave marketing-site preview mode
  delete "/marketing_preview", to: "marketing_preview#destroy", as: :marketing_preview

  # pay for credit items
  resources :credit_items, only: [ :new, :create ]

  # preview other menus
  resources :menus, only: [ :show ]

  # get the menu for the week
  get "/menu", to: "menus#show", as: :current_menu

  # pizza night and other pre-orders (#449): one link that stays the same
  # every week (the Instagram bio). Since #489 it's a link preview card that
  # sends the browser on to the Pizza tab at /menu#pizza; /pizza.json is the
  # tab's data.
  get "/pizza", to: "preorders#show", as: :preorder
  get "/preorder", to: redirect("/menu#pizza")

  # one-click unsubscribe: mailbox providers POST to the List-Unsubscribe URL
  # in our emails, which is the menu link (ApplicationMailer)
  post "/menu", to: "email_preferences#unsubscribe"

  # token-guarded uptime probe target (404s unless UPTIME_PROBE_TOKEN matches)
  get "/health/admin", to: "health#admin"

  # create/update order for a menu
  resources :orders, only: [ :create, :update ]

  # Comp links: someone given dollars to trade opens the link, gives their
  # name and email, and orders with it (CompLink)
  get "/comp/:token", to: "comp_links#show", as: :comp_link
  post "/comp/:token", to: "comp_links#claim", as: :claim_comp_link
  # "Email me my link again" for a claimed link (goes to the claimer only)
  post "/comp/:token/resend", to: "comp_links#resend", as: :resend_comp_link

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

  # Ezra's pizza kitchen (#489): Menu, Prep, Orders, Accounting and labels, for
  # pizza chefs and admins (Pizza::BaseController checks; not ActiveAdmin).
  get "/admin/pizza", to: "pizza/weeks#index", as: :pizza_kitchen
  scope "/admin/pizza", module: :pizza, as: :pizza_kitchen do
    resources :weeks, only: [ :show, :new, :create ] do
      post :copy_last_week, on: :member
      # the note customers see under the banner on the Pizza tab
      patch :note, on: :member, action: :update_note, as: :note
      # ordering during service: the switch, grace period, cutoff and note
      patch :service, on: :member, action: :update_service, as: :service
      # admins only: email the pizza menu in a week with no bread menu
      post :send, on: :member, action: :send_menu, as: :send
      resources :days, only: [ :new, :create, :edit, :update, :destroy ]
      resources :pizzas, only: [ :new, :create, :edit, :update, :destroy ] do
        post :toggle, on: :member
      end
      resources :toppings, only: [ :new, :create, :edit, :update, :destroy ] do
        post :toggle, on: :member
      end
      # Comp an order: pizza on the house for a customer, kept out of the payout
      resources :comps, only: [ :new, :create ]
    end
    # Comp links: dollars of pizza to give someone as a link (CompLink)
    resources :comp_links, only: [ :index, :new, :create, :show ] do
      post :cancel, on: :member
    end
    # the chef's logo, in the site header on the Pizza tab (every week)
    resource :logo, only: [ :update, :destroy ]
    # What to make: pies and toppings per night, with the 86 switches
    get "prep", to: "prep#show", as: :prep
    get "tonight", to: "tonight#show", as: :tonight
    post "orders/:id/picked_up", to: "tonight#picked_up", as: :picked_up
    # the kitchen has seen an order placed during service (its NEW badge)
    post "orders/:id/seen", to: "tonight#seen", as: :seen_order
    # the kitchen moves an order to another pickup time, full or not
    patch "orders/:id/pickup_time", to: "tonight#move", as: :move_order
    # a customer comped without an email gives one: their orders go to it
    patch "orders/:id/email", to: "comps#add_email", as: :order_email
    get "labels", to: "labels#show", as: :labels
    # Accounting: a week's sales, Motzi's cut and the chef's payout (Past weeks before)
    get "accounting", to: "accounting#show", as: :accounting
    patch "accounting/:id", to: "accounting#update", as: :accounting_cut
    get "past", to: redirect("/admin/pizza/accounting")
    # What's New, the entries a pizza chef may read (staff: /admin/whats_new)
    get "whats_new", to: "whats_new#index", as: :whats_new
  end
  # The kitchen lived at /pizza/admin until Dec 2026: old links and bookmarks
  # land on the same page (and query) under /admin/pizza.
  get "/pizza/admin(/*rest)", format: false, to: redirect { |params, req|
    path = [ "/admin/pizza", params[:rest] ].compact.join("/")
    req.query_string.present? ? "#{path}?#{req.query_string}" : path
  }

  # What's New screenshots, served behind their entry's audience check
  # (config/whats_new.yml; never from public/)
  get "whats_new/screenshots/:key/:file", to: "whats_new#screenshot", as: :whats_new_screenshot,
      constraints: { key: /[a-z0-9-]+/, file: /[a-z0-9-]+\.webp/ }, format: false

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

  # Marketing pages an admin added (/holiday-hours). Last, and only for a slug
  # that is a page, so it can never shadow another route (#544).
  get "/:slug", to: "pages#show", format: false,
                constraints: ->(req) { MarketingPage.custom.exists?(slug: req.params[:slug]) }
end
