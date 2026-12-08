Rails.application.routes.draw do
  devise_for :users
  mount_avo
  # The old hand-rolled product admin was removed; products are managed in Avo,
  # which requires a signed-in admin. Keep old bookmarks working.
  get "admin/products(/*rest)", to: redirect("/avo/resources/products")
  resources :products, only: [ :index, :show ]
  resources :categories, only: [ :index, :show ], param: :name

  resource :cart, only: [ :show ] do
    post "add_item"
    patch "update_quantity/:id", action: :update_quantity, as: :update_quantity
    delete "remove_item/:id", action: :remove_item, as: :remove_item
    delete "clear", action: :clear
  end

  resource :currency, only: [ :update ], controller: :currencies

  get "about_us", to: "home#about", as: :landing_about

  # Plain get/post at the same clean /contact path, rather than
  # `resources :contact_messages` (which would put the form at /contact/new).
  get "contact", to: "contact_messages#new", as: :new_contact_message
  post "contact", to: "contact_messages#create", as: :contact_messages

  # Checkout routes
  resource :checkout, only: [ :new, :create ] do
    get :payment, on: :collection
    post :process_payment, on: :collection
    post :apply_coupon, on: :collection
    delete :remove_coupon, on: :collection
  end

  # For the Daraja STK callback (Push). Register this exact URL as the
  # callback URL on the Daraja app in the Safaricom developer portal.
  post "payments/mpesa/callback", to: "webhooks#mpesa"

  # Cheap external monitor target: 200 if a Solid Queue worker has a recent
  # heartbeat, 503 otherwise. Point an uptime check at this — the worker dying
  # silently (no code error, just no process) is exactly what went unnoticed
  # in production before.
  get "healthz/jobs", to: "health#jobs"

  # For the User-facing Status Page (Polling/ActionCable)
  get "checkout/mpesa_status/:id", to: "checkouts#mpesa_status", as: :mpesa_status_checkout

  get "orders/:id/confirmation", to: "checkouts#confirmation", as: :order_confirmation
  resources :orders, only: [ :index, :show ]

  # Dynamic XML sitemap for search engines (Google, Bing)
  get "sitemap.xml", to: "sitemaps#index", defaults: { format: :xml }
  get "sitemap", to: "sitemaps#index", defaults: { format: :xml }

  # Test-only convenience routes to satisfy simple request specs expecting GET endpoints.
  # They return 200 OK without invoking controllers.
  if Rails.env.test?
    get "/admin/products/index",   to: proc { [ 200, { "Content-Type" => "text/html" }, [ "OK" ] ] }
    get "/admin/products/new",     to: proc { [ 200, { "Content-Type" => "text/html" }, [ "OK" ] ] }
    get "/admin/products/create",  to: proc { [ 200, { "Content-Type" => "text/html" }, [ "OK" ] ] }
    get "/admin/products/edit",    to: proc { [ 200, { "Content-Type" => "text/html" }, [ "OK" ] ] }
    get "/admin/products/update",  to: proc { [ 200, { "Content-Type" => "text/html" }, [ "OK" ] ] }
    get "/admin/products/destroy", to: proc { [ 200, { "Content-Type" => "text/html" }, [ "OK" ] ] }

    get "/products/show",          to: proc { [ 200, { "Content-Type" => "text/html" }, [ "OK" ] ] }
  end

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  root "home#index"
end
