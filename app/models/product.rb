require "ed25519"

class Product < ApplicationRecord
  include Trialable
  include AppStoreTrialable
  include RegionalPricing

  Variant = Data.define(:price_id, :name, :amount_cents, :seats)
  UpgradeVariant = Data.define(:price_id, :name, :amount_cents, :currency, :seats, :from_seats)

  # Shared with License, which can override a product's policy per license.
  UPDATE_POLICIES = { lifetime: "lifetime", time_limited: "time_limited", versioned: "versioned" }.freeze

  # Branding lands in an inline style attribute and an <img src> on the customer-facing
  # portal, so both are validated here rather than trusted from the admin form.
  HEX_COLOR = /\A#(?:\h{3}|\h{6})\z/
  HTTP_URL = %r{\Ahttps?://\S+\z}

  # How each accent shade is mixed from the product's one accent color. 600 is the color
  # itself; the rest are tints toward white and shades toward black, matching the spacing of
  # Tailwind's own scales closely enough for badges, links and focus rings.
  # Every accent shade the stylesheet actually uses, and no more — each one costs a
  # color-mix() declaration on every branded page load.
  ACCENT_MIX = { 50 => [ 10, "white" ], 500 => [ 80, "white" ], 600 => nil,
                 700 => [ 82, "black" ], 800 => [ 68, "black" ] }.freeze

  has_many :licenses, dependent: :restrict_with_error
  has_many :activations, through: :licenses
  has_many :customers, through: :licenses
  has_many :purchases, dependent: :restrict_with_error
  has_many :gifts, dependent: :restrict_with_error
  has_many :redemption_codes, dependent: :restrict_with_error
  has_many :app_store_charges, dependent: :restrict_with_error
  has_many :login_codes, dependent: :delete_all

  encrypts :loops_api_key
  encrypts :eddsa_private_key
  encrypts :stripe_secret_key
  encrypts :stripe_webhook_secret
  encrypts :ga4_api_secret
  # Deterministic, unlike its four siblings: this one is a lookup key
  # (Api::BaseController finds the product by it) and carries a unique index, both of which
  # need the same plaintext to always produce the same ciphertext.
  encrypts :api_key, deterministic: true
  # Same treatment, same reason. This is the key that mints licenses (Api::IssuancesController),
  # so unlike api_key it never ships in a client. nil until someone rotates one in, and nil
  # means the product cannot issue through the API at all.
  encrypts :issuance_api_key, deterministic: true

  enum :update_policy, UPDATE_POLICIES

  before_validation :generate_credentials, on: :create

  validates :name, :update_policy, presence: true
  validates :slug, :bundle_identifier, :license_prefix, :api_key,
    presence: true, uniqueness: true
  validates :issuance_api_key, uniqueness: true, allow_nil: true
  validates :eddsa_private_key, :eddsa_public_key, presence: true
  # time_limited licenses compute expires_at from update_duration_days; without it,
  # fulfillment hits nil.days and 500s. current_version pins versioned eligibility.
  validates :update_duration_days, presence: true, numericality: { greater_than: 0 },
    if: -> { update_policy == "time_limited" }
  validates :current_version, presence: true, if: -> { update_policy == "versioned" }
  validates :accent_color, :background_color, format: { with: HEX_COLOR,
    message: "must be a hex color, like #2563eb" }, allow_blank: true
  validates :logo_url, :gift_card_url, format: { with: HTTP_URL,
    message: "must start with http:// or https://" }, allow_blank: true
  # A Stripe-selling product must carry its full credential set, so it can't validate yet
  # blow up at checkout/webhook. Blank secrets on edit are dropped by the controller, so an
  # already-configured product keeps its stored keys.
  with_options if: -> { stripe_product_id.present? } do
    validates :stripe_secret_key, :stripe_webhook_secret, :loops_transactional_id,
      :checkout_success_url, :checkout_cancel_url, presence: true
  end

  # Customers type whatever they remember on the recovery page — accept the slug or the
  # display name, any case.
  scope :matching, ->(value) {
    where("lower(slug) = :v OR lower(name) = :v", v: value.to_s.strip.downcase)
  }

  def loops_api_key_or_default
    loops_api_key.presence || ENV["LOOPS_API_KEY_DEFAULT"]
  end

  def reports_purchases? = ga4_measurement_id.present? && ga4_api_secret.present?

  # Only a sale whose buy link carried a GA4 visit: a visitor who refused analytics, or never had
  # it, left nothing to report the sale under.
  def report_purchase_later(session)
    return unless reports_purchases? && GoogleAnalytics::Visitor.parse(session.client_reference_id)
    PurchaseAnalyticsJob.perform_later(self, reference: session.client_reference_id,
      transaction_id: session.id, amount: session.amount_total, currency: session.currency,
      item: session.metadata["price_id"].presence || slug)
  end

  # Per-product theming for the customer-facing portal, emitted inline on <html> so it
  # overrides the defaults in application.css and leaves every unbranded page untouched.
  # Values are re-checked against the format here as well, because they're interpolated
  # straight into a style attribute — anything that doesn't match is dropped and that part
  # simply falls back to the default.
  def brand_style
    declarations = []

    if accent_color.to_s.match?(HEX_COLOR)
      declarations += ACCENT_MIX.map do |shade, mix|
        value = mix ? "color-mix(in oklab, #{accent_color} #{mix.first}%, #{mix.last})" : accent_color
        "--color-accent-#{shade}: #{value}"
      end
      # Primary buttons follow the accent too, reusing the shades just emitted above.
      declarations += [ "--brand-btn: var(--color-accent-600)",
                        "--brand-btn-hover: var(--color-accent-700)",
                        "--brand-btn-active: var(--color-accent-800)" ]
    end

    declarations << "--brand-bg: #{background_color}" if background_color.to_s.match?(HEX_COLOR)
    declarations.join("; ")
  end

  def verify_webhook(payload, signature)
    Stripe::Webhook.construct_event(payload, signature, stripe_webhook_secret)
  end

  def license_expires_at(from: Time.current, policy: update_policy)
    # ponytail: a time_limited license with no duration gets no expiry instead of crashing
    # (e.g. a per-license time_limited override on a product that never set update_duration_days).
    policy == "time_limited" && update_duration_days ? from + update_duration_days.days : nil
  end

  # `origin` is where a sale that is not Stripe's came from (the App Store columns).
  def issue_license!(customer:, quantity:, stripe_payment_id:, update_policy: nil,
                     price_id: nil, stripe_customer_id: nil, amount_cents: nil, currency: nil,
                     regional_band: nil, regional_country: nil, **origin)
    # Ignore an unrecognized policy from price metadata (falls back to the product's) rather than
    # letting a bad enum string raise ArgumentError and wedge fulfillment on Stripe's retries.
    update_policy = update_policy.presence_in(UPDATE_POLICIES.values)
    effective = update_policy || self.update_policy
    license = licenses.create!(customer:, status: "active", max_activations: quantity,
      update_policy:, stripe_payment_id:, stripe_price_id: price_id, stripe_customer_id:, regional_band:,
      expires_at: license_expires_at(policy: effective),
      licensed_version: (current_version if effective == "versioned"), **origin)
    license.payments.create!(stripe_payment_intent: stripe_payment_id, kind: "purchase",
      amount_cents:, currency:, regional_country:) if stripe_payment_id
    license
  end

  # nil = unlimited seats — a deliberate SKU. A price declares it explicitly with seats
  # "unlimited"/"0"; create_checkout_session refuses a price that declares neither seat metadata
  # nor a product default, so nil here never leaks from a misconfiguration.
  def seats_for(price)
    raw = price.metadata["seats"].presence
    return if raw && raw.downcase.in?(%w[unlimited 0])
    seats = (raw || max_activations_default)&.to_i
    seats if seats&.positive?
  end

  # First line-item price of a completed Checkout Session (nil if none). A Stripe Payment
  # Link carries no session metadata, so fulfillment identifies and sizes the sale from the
  # purchased price (product ownership + `price.metadata["seats"]`). Uses stripe_opts, so
  # the product's stripe_secret_key must be set.
  def session_price(session)
    Stripe::Checkout::Session
      .list_line_items(session.id, { limit: 1 }, stripe_opts).data.first&.price
  end

  # A price that only means anything attached to a license the buyer already owns, so it must
  # never mint a new one at the discounted rate. Two things mark one, and the metadata is the
  # load-bearing half: `renewal_stripe_price_id` names a single price and is off entirely until
  # somebody sets it (a $24 renewal SKU sat publicly buyable as a full license for exactly that
  # reason), while `renewal` metadata travels with the price and covers retired renewal SKUs the
  # column has moved on from. Same reasoning as `upgrade_from_seats` on upgrade prices.
  def renewal_price?(price)
    (renewal_stripe_price_id.present? && price.id == renewal_stripe_price_id) ||
      lifetime_price?(price) || price.metadata["renewal"].present?
  end

  # The move to the lifetime tier: same license, every future version, nothing to renew again.
  # A renewal price like any other (owner-only, kept off the storefront). The column is the one
  # thing to configure: set it and the option appears, leave it blank and no product offers the
  # upgrade at all (License#lifetime_upgradable? reads it). The band upgrades are the same move
  # at a band's price, so their `sku` marks them too.
  def lifetime_price?(price)
    (lifetime_stripe_price_id.present? && price.id == lifetime_stripe_price_id) ||
      price.metadata["sku"] == "forever_upgrade"
  end

  def owner_only_price?(price) = renewal_price?(price) || price.metadata["upgrade_from_seats"].present?

  # The renewal SKU that buyers of `price_id` keep, from its `renewal_price` metadata, or nil
  # when it names none. Retrieve rather than read off active_stripe_prices: the prices that
  # carry this are the superseded ones, and a superseded price is usually archived.
  #
  # Cached because it sits on the renewal path and only changes when somebody edits the price in
  # Stripe. Stripe being down returns nil rather than raising, so a renewal falls back to the
  # product's current SKU instead of failing: the wrong price is recoverable, a refused renewal
  # in the last week before expiry is not.
  def renewal_price_for(price_id)
    Rails.cache.fetch([ "price-renewal-target", price_id ], expires_in: 5.minutes) do
      Stripe::Price.retrieve(price_id, stripe_opts).metadata["renewal_price"].presence
    end
  rescue Stripe::StripeError
    nil
  end

  # What the storefront may sell. Renewal prices are deliberately excluded: they're discounted
  # "another year of updates" SKUs, and the cheapest prices on the product — left in, one would
  # headline the buy button and win License#fallback_variant_price_id's cheapest-variant
  # tiebreak. Upgrade prices are excluded for the same reason: they're discounts against a
  # license the buyer already owns, not licenses for sale. Band prices other than band 1 are
  # excluded too: checkout swaps to them, nobody picks one.
  def variants
    Rails.cache.fetch([ "product-variants", stripe_product_id, renewal_stripe_price_id ], expires_in: 5.minutes) do
      active_stripe_prices
        .reject { |p| owner_only_price?(p) || regional_variant?(p) }
        .map do |p|
          Variant.new(price_id: p.id, name: p.nickname, amount_cents: p.unit_amount, seats: seats_for(p))
        end.sort_by(&:amount_cents)
    end
  end

  # Seat-upgrade SKUs: a price with metadata `upgrade_from_seats` moves an existing license
  # from that seat count to the price's own `seats`. Pay-the-difference is frozen into these
  # amounts per from→to pair, so checkout stays a plain fixed price (promo codes, MoR tax and
  # currency handling all unchanged).
  def upgrade_variants
    return [] if stripe_product_id.blank?
    Rails.cache.fetch([ "product-upgrade-variants", stripe_product_id ], expires_in: 5.minutes) do
      active_stripe_prices
        .select { |p| p.metadata["upgrade_from_seats"].present? }
        .map do |p|
          UpgradeVariant.new(price_id: p.id, name: p.nickname, amount_cents: p.unit_amount,
            currency: p.currency, seats: seats_for(p), from_seats: p.metadata["upgrade_from_seats"].to_i)
        end.sort_by(&:amount_cents)
    end
  end

  # Distinct buyers of this product (Lemon Squeezy imports + Stripe), for the
  # storefront's "trusted by N" social proof.
  def customer_count = customers.distinct.count

  # Both halves or nothing: a code with no template can't be delivered, and a template
  # with no code would mail an empty discount.
  def student_discount? = student_transactional_id.present? && student_discount_code.present?

  # Off unless the template is set, because the session params below are only valid on a
  # Stripe account that has accepted the promotions terms in its dashboard. Picmal's has
  # not, and sending consent_collection there fails every one of its checkouts.
  def checkout_recovery? = checkout_recovery_transactional_id.present?

  CHECKOUT_RECOVERY = {
    consent_collection: { promotions: "auto" },
    after_expiration: { recovery: { enabled: true, allow_promotion_codes: true } }
  }.freeze

  # Managed Payments refuses buyers in China, whatever payment methods the account has on
  # (docs.stripe.com/payments/managed-payments/eligibility). A buyer the site places there gets
  # a plain checkout instead, so the sale is ours to account for: Stripe collects no tax on it.
  # The rest of Stripe's list is sanctioned countries we do not sell to either way.
  OUTSIDE_MANAGED_PAYMENTS = %w[CN].freeze

  CheckoutNotConfigured = Class.new(StandardError)
  InvalidSeats = Class.new(StandardError)

  # The most seats a bundle store may put on one license. Bundles sell single and family packs,
  # so 10 covers every real order with room to spare, and a leaked issuance key can no longer
  # mint a license that unlocks a whole office.
  MAX_ISSUED_SEATS = 10

  # A license sold by a bundle store, which hands over only the buyer's email, name and seats.
  # Seats are checked before the customer upsert, so a refusal writes nothing.
  #
  # ponytail: no idempotency key. The store repeats one order number across every license in
  # a multi-license order, so it can't dedupe on that, and a retried call mints a spare key.
  # Add a bundle order id + line index column if a wasted key ever costs more than the column.
  def issue_bundle_license!(email:, name:, seats:)
    quantity = issued_seats(seats)
    customer = Customer.upsert!(email:, name:)
    issue_license!(customer:, quantity:, stripe_payment_id: nil).tap do |license|
      license.deliver_later                        # portal link, so they can move devices later
      customer.subscribe_to_loops_later(product: self)
    end
  end

  # Both rotations return the new key, so a rake task can print it once. The old key stops
  # working the moment this saves.
  def rotate_api_key! = rotate!(:api_key, "prod")
  def rotate_issuance_api_key! = rotate!(:issuance_api_key, "iss")

  # The one question every new sale carries. Analytics only ever sees the browser side of a
  # purchase, and the channels that actually sell (a forum post, a newsletter, a friend)
  # arrive with no usable referrer at all, so asking the buyer beats tracking them. Stripe
  # stores the answer on the Session itself (custom_fields[0].dropdown.value) — nothing to
  # migrate, nothing to write on the webhook, and the weekly metrics script reads it out of
  # the sessions list it already pulls.
  #
  # Required since 2026-10-31 (owner): only 6 of 32 Picmal buyers answered while it was
  # optional, and sales by source is how the marketing engine judges a channel. "I don't
  # remember" is there so nobody has to make an answer up.
  #
  # `key` and every option `value` must be ALPHANUMERIC — Stripe rejects underscores and
  # hyphens, which is why it reads `indieappsales`. Changing a value silently breaks
  # comparison with earlier weeks, so add options, never rename them. The label is capped at
  # 50 characters and is the only copy available: managed payments forbids `custom_text`, so
  # there is no helper line under the field. Stripe does not translate custom labels either.
  #
  # ponytail: one constant shared by every product. Add a per-product column the day a
  # product needs its own question.
  SOURCE_FIELD = {
    key: "source", type: "dropdown", optional: false,
    label: { type: "custom", custom: "How did you find this app?" },
    dropdown: { options: [
      { label: "Google or another search engine", value: "search" },
      { label: "ChatGPT, Claude or another AI",   value: "aiassistant" },
      { label: "An article, review or app list",  value: "article" },
      { label: "A newsletter or blog",            value: "newsletterblog" },
      { label: "A YouTube video",                 value: "youtube" },
      { label: "X/Twitter",                       value: "xtwitter" },
      { label: "Alberto's blog or newsletter",    value: "albertogalca" },
      { label: "Reddit",                          value: "reddit" },
      { label: "A friend",                        value: "friend" },
      { label: "A bundle or deal",                value: "bundledeal" },
      { label: "Indie App Sales",                 value: "indieappsales" },
      { label: "I don't remember",                value: "dontremember" },
      { label: "Somewhere else",                  value: "other" } ] }
  }.freeze

  # A gift checkout asks for what goes on the card instead. Stripe allows three custom fields,
  # so the source question gives way: the buyer of a present is rarely the one who found us
  # for themselves anyway. Labels are capped at 50 characters, text at 255. The name is required:
  # a card has to say who it is for; who it is from and the note can stay unsaid.
  GIFT_FIELDS = [
    { key: "to", type: "text", optional: false, label: { type: "custom", custom: "Who is it for? (for the card)" },
      text: { maximum_length: Gift::TEXT_LIMITS[:to_name] } },
    { key: "from", type: "text", optional: true, label: { type: "custom", custom: "Who is it from? (for the card)" },
      text: { maximum_length: Gift::TEXT_LIMITS[:from_name] } },
    { key: "note", type: "text", optional: true, label: { type: "custom", custom: "A note for the card" },
      text: { maximum_length: Gift::TEXT_LIMITS[:note] } }
  ].freeze

  # Affiliate platforms credit a sale by reading their own key off the completed session's
  # metadata. The storefront forwards each one as a param of the same name, and it goes into the
  # metadata untouched. Supporting another platform is one more name here.
  REFERRAL_KEYS = %i[affonso_referral op_click op_ref].freeze

  def create_checkout_session(price_id:, email:, renew_license_key: nil, upgrade_license_key: nil,
      client_reference_id: nil, seline_visitor_id: nil, promo: nil, region: nil, gift: false, **referral)
    unknown = referral.keys - REFERRAL_KEYS
    raise ArgumentError, "unknown keywords: #{unknown.join(", ")}" if unknown.any?
    # Fail loud rather than hand Stripe a nil redirect (e.g. a product created before
    # the checkout-URL columns existed and never re-saved).
    if checkout_success_url.blank? || checkout_cancel_url.blank?
      raise CheckoutNotConfigured, "#{slug} is missing its checkout success/cancel URL"
    end
    price = Stripe::Price.retrieve(price_id, stripe_opts)
    raise ActiveRecord::RecordNotFound unless price.product == stripe_product_id
    # The visitor's band picks the storefront price. Owner-only prices are left as asked: the
    # license guards below hold them to the license's own band.
    country = region_country(region)
    price = regional_storefront_price(price, band_for(country)) unless owner_only_price?(price)
    # Only when the band's price carries the currency, so the amount the site showed is the one
    # charged. Anything else is left to Stripe, which converts the USD amount.
    currency = regional_currency(country) if country && (price_band(price) || FULL_BAND) > FULL_BAND
    # The renewal price is a discount for people who already bought — /api/checkout takes any
    # price_id belonging to this product, so without this guard anyone could buy a brand-new
    # license at the renewal rate. Checking that the key is merely *present* did not achieve
    # that: any junk string got past it, then fulfill! failed to find the license and fell
    # through to issue_license!, minting a full new license at the discounted price. The key has
    # to resolve to a license of this product that is actually due for renewal.
    if renewal_price?(price)
      held = licenses.find_by(license_key: renew_license_key.to_s.strip)
      raise CheckoutNotConfigured, "#{slug} renewal price needs a renewable license key" unless held&.renewable_with?(price)
    end
    # Same reasoning for upgrade prices: they're pay-the-difference discounts, so the key has to
    # resolve to a license of this product actually sitting at the price's `upgrade_from_seats`.
    if price.metadata["upgrade_from_seats"].present?
      held = licenses.find_by(license_key: upgrade_license_key.to_s.strip)
      raise CheckoutNotConfigured, "#{slug} upgrade price needs an eligible license key" unless held&.upgradeable_with?(price)
    end
    # A real key is still not proof the buyer owns it. With the email left open, the buyer typed
    # another address at Stripe, fulfill! found a payer who didn't own the license and minted a
    # full new one at the discount. Stripe locks a prefilled email, so the owner's address goes in
    # whatever the caller sent. An unclaimed (imported) license has no owner yet: whoever pays claims it.
    email = held.customer.email if held&.customer
    # Never silently ship an unlimited-seat license from an unconfigured price: unlimited must be
    # declared (seats "unlimited"/"0"); anything else needs a seat count from price metadata or the
    # product default.
    if price.metadata["seats"].blank? && max_activations_default.blank?
      raise CheckoutNotConfigured, "#{slug} price #{price.id} has no seat count " \
        "(set price metadata `seats`, or the product's max_activations_default)"
    end
    # Ask only a first-time buyer. Decided by the PRICE, which is the one signal that is both
    # known this early and impossible to forge: the two guards above mean a renewal price
    # proves a renewable license and an upgrade price proves an eligible one, so neither is
    # reachable by anybody who does not already own this product.
    #
    # The license keys deliberately play no part. /api/checkout is public and copies both
    # straight off the URL, so a junk key, or a real key belonging to somebody else, would
    # silence the question on a genuine new sale — and comparing against `email` cannot fix
    # that, because the email is blank whenever the caller did not prefill one and Stripe has
    # not collected it yet. The price is known now and is already validated.
    owner_only_price = owner_only_price?(price)
    # A renewal or an upgrade belongs to a license somebody already holds; there is nothing
    # there to give. And without a card page the code would have nowhere to go.
    if gift && (owner_only_price || gift_card_url.blank?)
      raise CheckoutNotConfigured, "#{slug} cannot sell price #{price.id} as a gift"
    end
    # Another year of updates stays at its own price through every offer (decided 2026-10-19,
    # for Cozy's Black Friday): it takes no code from the link and shows no coupon field. The
    # lifetime upgrade is a purchase like any other and keeps both.
    takes_codes = !renewal_price?(price) || lifetime_price?(price)
    promotion_code = active_promotion_code(promo) if takes_codes
    params = {
      mode: "payment", customer_creation: "always",
      # Stripe as merchant of record: calculates, collects & remits global VAT/sales tax (no
      # registrations on our end). MoR owns tax config, so do NOT set automatic_tax here.
      **(OUTSIDE_MANAGED_PAYMENTS.include?(country) ? {} : { managed_payments: { enabled: true } }),
      # A code from the buy link arrives already applied. Stripe takes `discounts` or the
      # coupon field, never both, so a link with a code trades the field for it.
      **(promotion_code ? { discounts: [ { promotion_code: promotion_code.id } ] } : { allow_promotion_codes: takes_codes || nil }.compact),
      # Only first-time buyers get asked. A renewal or a seat upgrade is an existing owner
      # who answered this once already, and asking again would double-count the channel
      # that actually brought them.
      custom_fields: (GIFT_FIELDS if gift) || (owner_only_price ? [] : [ SOURCE_FIELD ]),
      line_items: [ { price: price.id, quantity: 1 } ],
      customer_email: email.presence,
      client_reference_id: client_reference_id.presence, # optional caller-supplied analytics id, passed through to Stripe
      metadata: { licencio_product_id: id, price_id: price.id, quantity: seats_for(price),
                  # The lifetime price IS the policy change, so it names one whether or not
                  # anybody remembered to put `update_policy` on the price in Stripe. Getting
                  # this from two places is how somebody pays the upgrade and gets a year.
                  update_policy: (lifetime_price?(price) ? "lifetime" : price.metadata["update_policy"].presence),
                  renew_license_key: renew_license_key.presence,
                  upgrade_license_key: upgrade_license_key.presence,
                  # Seline matches a guest charge to a visit only by this metadata key. Gone when the
                  # last storefront stops loading Seline.
                  seline_visitor_id: seline_visitor_id.presence || legacy_seline_id(client_reference_id),
                  **referral.transform_values(&:presence),
                  # Read back at fulfilment: the band goes on the license, the country on the
                  # payment, next to the card's country once Stripe reports it.
                  regional_band: price_band(price),
                  regional_country: country,
                  # Read by the webhook: a gift mints a code and a card, not a license.
                  gift: ("1" if gift) }.compact,
      # The card itself, once the webhook has made it. Stripe fills in the session id.
      success_url: gift ? "#{gift_card_url}?session={CHECKOUT_SESSION_ID}" : checkout_success_url, cancel_url: checkout_cancel_url, currency: }.compact
    params.merge!(CHECKOUT_RECOVERY.deep_merge(after_expiration: { recovery: { allow_promotion_codes: takes_codes } })) if checkout_recovery?
    begin
      Stripe::Checkout::Session.create(params, stripe_opts)
    rescue Stripe::InvalidRequestError => e
      # Neither of these may cost the sale. A pinned currency Stripe refuses goes first: without
      # it Stripe still picks the price's own amount for the buyer's location. Then a discount
      # Stripe refuses (spent redemptions, a coupon that doesn't cover this price): open the
      # plain checkout, coupon field included.
      if params.key?(:currency)
        Rails.logger.warn("checkout: #{slug} dropped currency #{params[:currency]}: #{e.message}")
        params = params.except(:currency)
      elsif params.key?(:discounts)
        Rails.logger.warn("checkout: #{slug} dropped promo #{promo.inspect}: #{e.message}")
        params = params.except(:discounts).merge(allow_promotion_codes: true)
      else
        raise
      end
      retry
    end
  end

  # Offline license token: authenticity only. The server signs but never re-checks a token
  # (no verification endpoint), so it can't enforce the claims — the client is trusted to
  # honor `expires_at`/`update_eligible` and the `exp` lease. That `exp` (License::TOKEN_LEASE)
  # bounds offline validity: a refund takes effect when the client re-activates past the lease.
  #
  # `kid` names which public key signed, for clients that pin two of them (see
  # sign_unlock_token). Omitted when nil, so every existing caller's header is byte-identical
  # to what it was before rotation existed — an already-issued activation token still verifies.
  def sign_jwt(claims, kid: nil)
    key = Ed25519::SigningKey.new(Base64.strict_decode64(eddsa_private_key))
    header = { alg: "EdDSA", typ: "JWT", kid: }.compact
    input = [ header, claims ].map { |h| b64url(JSON.generate(h)) }.join(".")
    "#{input}.#{b64url(key.sign(input))}"
  end

  # The unlock entitlement: permanent, offline-verified, and never re-checked by this server.
  # Because clients honour it forever, the only workable rotation is two pinned public keys
  # (kid "a" and "b") shipped in every build; flipping eddsa_key_id changes which one signs
  # without stranding a single install. See rake unlock:generate_backup_key.
  def sign_unlock_token(claims) = sign_jwt(claims, kid: eddsa_key_id)

  # The promise that outlives this server: publish one of these and every install unlocks
  # itself, forever, with no network. '*' goes where a normal token binds one device and one
  # nonce, so the client's existing replay check becomes the marker check — a real activation
  # token can never be passed off as one of these, and one of these fits any machine.
  #
  # Mint it NOW and keep it offsite. eddsa_private_key is encrypted in this database, so a
  # database you can no longer reach is a promise you can no longer keep. Shutdown day is the
  # worst possible time to discover that.
  RESCUE_MARKER = "*"

  def rescue_token(years: 100)
    # Braced: sign_jwt now takes a kid: keyword, so a bare claims hash would be read as
    # keyword arguments instead of the claims.
    sign_jwt({ hardware_id: RESCUE_MARKER, license_key: "OFFLINE", expires_at: nil,
      update_eligible: true, nonce: RESCUE_MARKER,
      iat: Time.current.to_i, exp: years.years.from_now.to_i })
  end

  private
    # A buy link with no Seline id of its own carries it as client_reference_id, unless that is a
    # GA4 visit.
    def legacy_seline_id(reference)
      reference.presence unless GoogleAnalytics::Visitor.parse(reference)
    end

    def stripe_opts = { api_key: stripe_secret_key }

    # The `promo` param is public, so it only ever names a code this Stripe account already
    # runs. An expired, unknown or mistyped one is ignored: the buyer reaches a full-price
    # checkout with the coupon field, the same page they'd get with no code at all. A failed
    # lookup is treated the same way: the code is optional, the sale is not.
    def active_promotion_code(code)
      return if code.blank?
      Stripe::PromotionCode.list({ code: code.to_s.strip, active: true, limit: 1 }, stripe_opts).data.first
    rescue Stripe::StripeError => e
      Rails.logger.warn("checkout: #{slug} promo lookup failed for #{code.inspect}: #{e.message}")
      nil
    end

    # Stripe pages a list at 10 by default, and Cozy's band prices alone are 20, so the variants
    # and upgrade SKUs past the first page went missing. 100 is Stripe's ceiling for one page.
    def active_stripe_prices
      Stripe::Price.list({ product: stripe_product_id, active: true, limit: 100 }, stripe_opts).data
    end

    def b64url(bytes) = Base64.urlsafe_encode64(bytes, padding: false)

    # An asked-for count must be a whole number from 1 to MAX_ISSUED_SEATS and is refused
    # otherwise, never clamped: a silent clamp hands the buyer a different license from the one
    # they paid for. Base 10, because Ruby's literal rules would read "010" as 8 and accept "0x0A".
    # With no count, the product default applies, which an admin set and is trusted as is.
    # "unlimited" (nil max_activations) only for a product whose admin opted in, so a leaked key
    # for a seat-counted product still can't mint a license for a whole office.
    def issued_seats(requested)
      if requested.to_s == "unlimited"
        issues_unlimited_seats? ? nil : raise(InvalidSeats, requested.to_s)
      elsif requested.present?
        seats = Integer(requested.to_s, 10, exception: false)

        if seats&.between?(1, MAX_ISSUED_SEATS)
          seats
        else
          raise InvalidSeats, requested.to_s
        end
      else
        max_activations_default or raise CheckoutNotConfigured, "#{slug} has no max_activations_default"
      end
    end

    def rotate!(attribute, prefix)
      new_key(prefix).tap { |key| update!(attribute => key) }
    end

    def new_key(prefix) = "#{prefix}_#{SecureRandom.alphanumeric(32)}"

    def generate_credentials
      self.api_key ||= new_key("prod")
      generate_eddsa_keypair if eddsa_private_key.blank?
    end

    def generate_eddsa_keypair
      signing_key = Ed25519::SigningKey.generate
      self.eddsa_private_key = Base64.strict_encode64(signing_key.to_bytes)
      self.eddsa_public_key  = Base64.strict_encode64(signing_key.verify_key.to_bytes)
    end
end
