Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check
  get "health" => "rails/health#show"

  namespace :api do
    get    "products/:product_slug/variants" => "products#variants"
    get    "products/:product_slug/stats"    => "products#stats"
    get    "checkout"            => "checkouts#new"    # buy button → 302 to Stripe Checkout
    post   "checkout"            => "checkouts#create" # same session as JSON { url }
    post   "licenses/activate"   => "activations#create"
    delete "licenses/deactivate" => "activations#destroy"
    post   "licenses/recover"    => "recoveries#create"
    # A bundle store posts a buyer here after each sale; the reply is the bare license key.
    post   "licenses/issue"      => "issuances#create"
    # The app posts an email here once its trial is over and a discount code is mailed to it.
    post   "trials/discount"     => "trials#discount"
    # Public (no API key): lets an App Store binary check a desktop key without shipping
    # the credential that mints licenses. Read-only — no activation, no seat.
    post   "licenses/validate"   => "validations#create"
    match  "licenses/validate"   => "validations#preflight", via: :options
    # Public: a storefront posts a school email here and the discount code is mailed to it.
    post   "students/discount"   => "students#create"
    match  "students/discount"   => "students#preflight", via: :options

    namespace :admin do
      post "migrations/import" => "migrations#import"
      get  "products/:product_slug/trials" => "trials#index"
      get  "products/:product_slug/trials/cohorts" => "trial_cohorts#index"
      # A deal site's refund: revoke the code, take back its seat.
      post "redemption_codes/revoke" => "redemption_codes#revoke"
    end
  end

  # Unlock by email: no accounts, no keys, no device limit. Public and CORS-wildcard,
  # because Cozy for iPhone posts from capacitor://localhost.
  namespace :v1 do
    post  "unlock/request" => "unlocks#request_code"
    match "unlock/request" => "unlocks#preflight", via: :options
    post  "unlock/verify"  => "unlocks#verify"
    match "unlock/verify"  => "unlocks#preflight", via: :options
    # An iPhone purchase, claimed for the desktop license it includes.
    post  "iap/claim" => "iap_claims#create"
    match "iap/claim" => "iap_claims#preflight", via: :options
    # A gift card: the code on it is the credential. The card page on the storefront reads it,
    # finds it again from the checkout it came from, and redeems it for an address.
    get   "gifts/checkout/:session_id" => "gifts#from_checkout"
    get   "gifts/:code"               => "gifts#show"
    post  "gifts/:code/redeem"        => "gifts#redeem"
    match "gifts/*path"               => "gifts#preflight", via: :options
    # Shared-secret (X-Admin-Token), for answering "what did this address buy?" by hand.
    post  "support/lookup" => "support#lookup"
  end

  namespace :admin do
    resource  :session, only: [ :new, :create, :destroy ]
    resources :products, only: [ :new, :create, :edit, :update ]
    resources :licenses, only: [ :index, :new, :create, :edit, :update ] do
      resources :emails, only: :create # resend a lifecycle email (kind param)
    end
    resources :customers, only: [ :index, :show ]
    resources :activations, only: [ :index, :destroy ]
    resources :redemption_codes, only: :index do
      post :revoke, on: :member
    end
    root to: "dashboard#show"
  end

  namespace :portal do
    get    "session", to: "sessions#create"      # magic-link consume (GET link)
    delete "session", to: "sessions#destroy"     # logout
    resources :activations, only: :destroy       # deactivate a device
    resources :renewals, only: [ :new, :create ] # renew a license via Stripe checkout (public, keyed on the license key)
    resources :upgrades, only: [ :new, :create ] # add seats to a license via Stripe checkout (public, keyed on the license key)
    resources :recoveries, only: [ :new, :create ] # public recovery form
    root to: "dashboard#show"
  end

  # A deal-site code (AppSumo) becomes a license, or one more seat on the buyer's license.
  get  "redeem" => "redemptions#new", as: :redeem
  post "redeem" => "redemptions#create"

  # Each Stripe account POSTs to its own product's endpoint; verified with that
  # product's stripe_webhook_secret.
  post "webhooks/stripe/:product_id" => "webhooks/stripe#create", as: :webhooks_stripe
  # Each app's App Store Server Notifications V2 URL; verified against Apple's root.
  post "webhooks/app_store/:product_id" => "webhooks/app_store#create", as: :webhooks_app_store

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # No public landing page — send the bare domain to the admin.
  root to: redirect("/admin")
end
