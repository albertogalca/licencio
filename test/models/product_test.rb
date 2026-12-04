require "test_helper"

class ProductTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "fixtures are valid" do
    assert products(:cozy).valid?
    assert products(:picmal).valid?
  end

  test "a Plausible domain is a bare domain" do
    product = Product.find_by!(update_policy: "time_limited")
    [ "example.com", "shop.example.co.uk" ].each do |domain|
      product.plausible_domain = domain
      assert product.valid?, domain
    end
    [ "https://example.com", "example.com/", "localhost", "exa mple.com" ].each do |domain|
      product.plausible_domain = domain
      assert_not product.valid?, domain
    end
  end

  test "a sale is reported as what its checkout says it was" do
    product = Product.find_by!(update_policy: "time_limited")
    product.update!(plausible_domain: "example.com")
    session = Struct.new(:id, :amount_total, :currency, :metadata)
    {
      {} => "purchase",
      { "renew_license_key" => "KEY" } => "renewal",
      { "upgrade_license_key" => "KEY" } => "upgrade",
      { "gift" => "1" } => "gift"
    }.each do |metadata, kind|
      product.report_purchase_later(session.new("cs_1", 3900, "usd", { "price_id" => "price_1", **metadata }))
      assert_equal kind, enqueued_jobs.last[:args].last["kind"], metadata.inspect
    end
  end

  test "customer_count counts distinct buyers, ignoring unclaimed licenses" do
    # cozy has two licenses (one claimed by alberto, one unclaimed/nil customer)
    assert_equal 1, products(:cozy).customer_count
  end

  test "requires name, slug, and update_policy" do
    product = Product.new
    assert_not product.valid?
    assert_includes product.errors.attribute_names, :name
    assert_includes product.errors.attribute_names, :slug
    assert_includes product.errors.attribute_names, :update_policy
  end

  test "time_limited policy requires a positive update_duration_days" do
    product = products(:picmal) # time_limited
    product.update_duration_days = nil
    assert_not product.valid?
    assert_includes product.errors.attribute_names, :update_duration_days
  end

  test "license_expires_at returns nil for a time_limited policy with no duration (no crash)" do
    product = products(:cozy) # lifetime, so update_duration_days is nil
    assert_nil product.update_duration_days
    assert_nil product.license_expires_at(policy: "time_limited")
  end

  test "create_checkout_session fails loud when the redirect URLs are blank" do
    product = products(:picmal)
    product.update_columns(checkout_success_url: nil) # bypass validation, mimic a pre-migration row
    assert_raises(Product::CheckoutNotConfigured) do
      product.create_checkout_session(price_id: "price_x", email: "a@b.com")
    end
  end

  test "create_checkout_session refuses a referral key it does not know" do
    error = assert_raises(ArgumentError) do
      Product.new.create_checkout_session(price_id: "price_x", email: "a@b.com", afonso_referral: "typo")
    end
    assert_match "afonso_referral", error.message
  end

  test "a Stripe product id requires its secrets, checkout URLs, and a Loops template" do
    product = products(:cozy) # no stripe_product_id → creds optional
    assert product.valid?

    product.stripe_product_id = "prod_x"
    product.stripe_secret_key = product.stripe_webhook_secret = product.loops_transactional_id = nil
    assert_not product.valid?
    assert_includes product.errors.attribute_names, :stripe_secret_key
    assert_includes product.errors.attribute_names, :stripe_webhook_secret
    assert_includes product.errors.attribute_names, :loops_transactional_id
    assert_includes product.errors.attribute_names, :checkout_success_url
    assert_includes product.errors.attribute_names, :checkout_cancel_url

    product.stripe_secret_key = "sk_test"
    product.stripe_webhook_secret = "whsec_test"
    product.loops_transactional_id = "tmpl_test"
    product.checkout_success_url = "https://x.example/thanks"
    product.checkout_cancel_url = "https://x.example/pricing"
    assert product.valid?
  end

  test "slug, bundle_identifier, license_prefix, and api_key are unique" do
    existing = products(:cozy)
    dup = existing.dup
    assert_not dup.valid?
    assert_includes dup.errors.attribute_names, :slug
    assert_includes dup.errors.attribute_names, :bundle_identifier
    assert_includes dup.errors.attribute_names, :license_prefix
    assert_includes dup.errors.attribute_names, :api_key
  end

  test "update_policy enum" do
    assert products(:cozy).lifetime?
    assert products(:picmal).time_limited?
  end

  test "encrypts loops_api_key and eddsa_private_key at rest" do
    product = products(:cozy)
    ciphertext = Product.connection.select_value(
      "select eddsa_private_key from products where id = '#{product.id}'"
    )
    assert_not_equal "cozy_private_key", ciphertext
    assert_equal "cozy_private_key", product.reload.eddsa_private_key
  end

  test "has many licenses" do
    assert_equal 2, products(:cozy).licenses.count
  end

  test "generates api_key and an Ed25519 keypair on create" do
    product = create_product
    assert product.api_key.present?
    assert product.eddsa_private_key.present?
    assert product.eddsa_public_key.present?
  end

  test "keys are unique across products" do
    a = create_product
    b = create_product
    assert_not_equal a.api_key, b.api_key
    assert_not_equal a.eddsa_private_key, b.eddsa_private_key
    assert_not_equal a.eddsa_public_key, b.eddsa_public_key
  end

  test "private key decrypts to a valid Ed25519 key that derives the public key" do
    product = create_product
    signing = Ed25519::SigningKey.new(Base64.strict_decode64(product.reload.eddsa_private_key))
    derived = Base64.strict_encode64(signing.verify_key.to_bytes)
    assert_equal product.eddsa_public_key, derived
  end

  # If these break, the shutdown plan breaks with them: a rescue token that doesn't verify
  # is discovered on the one day nobody can fix it.
  test "rescue token verifies against the public key the app pins" do
    product = create_product
    head, body, sig = product.rescue_token.split(".")
    verify_key = Ed25519::VerifyKey.new(Base64.strict_decode64(product.eddsa_public_key))
    assert verify_key.verify(Base64.urlsafe_decode64(sig), "#{head}.#{body}")
  end

  test "rescue token fits any machine and never expires in a lifetime" do
    claims = JSON.parse(Base64.urlsafe_decode64(create_product.rescue_token.split(".")[1]))
    assert_equal "*", claims["hardware_id"]
    assert_equal "*", claims["nonce"]
    assert claims["update_eligible"]
    assert_nil claims["expires_at"]
    assert_operator claims["exp"], :>, 50.years.from_now.to_i
  end

  # Existing activation tokens are verified by installs that will never be updated. The
  # header they check has to keep hashing to the same bytes it always did.
  test "sign_jwt without a kid produces the header it always produced" do
    token = create_product.sign_jwt({ hardware_id: "h", nonce: "n" })
    assert_equal "eyJhbGciOiJFZERTQSIsInR5cCI6IkpXVCJ9", token.split(".").first
    assert_equal({ "alg" => "EdDSA", "typ" => "JWT" },
      JSON.parse(Base64.urlsafe_decode64(token.split(".").first)))
  end

  test "sign_jwt with a kid names the key, so a client can pin two of them" do
    product = create_product
    header = JSON.parse(Base64.urlsafe_decode64(product.sign_jwt({ a: 1 }, kid: "b").split(".").first))
    assert_equal({ "alg" => "EdDSA", "typ" => "JWT", "kid" => "b" }, header)
  end

  test "sign_unlock_token signs with the product's current key id" do
    product = create_product
    assert_equal "a", product.eddsa_key_id, "the key already in eddsa_public_key"

    token = product.sign_unlock_token({ v: 1 })
    header, claims, signature = token.split(".")
    assert_equal "a", JSON.parse(Base64.urlsafe_decode64(header))["kid"]

    verify_key = Ed25519::VerifyKey.new(Base64.strict_decode64(product.eddsa_public_key))
    assert verify_key.verify(Base64.urlsafe_decode64(signature), "#{header}.#{claims}")
  end

  test "variants maps Stripe prices, sorts by amount, and reads seats from metadata" do
    list = Struct.new(:data).new([
      fake_price("price_c", "3 seats", 4077, { "seats" => "3" }),
      fake_price("price_a", "1 seat",  1599, { "seats" => "1" }),
      fake_price("price_b", "2 seats", 2878, { "seats" => "2" })
    ])
    Stripe::Price.stub(:list, list) do
      variants = products(:picmal).variants
      assert_equal %w[price_a price_b price_c], variants.map(&:price_id) # amount-sorted
      assert_equal [ 1, 2, 3 ], variants.map(&:seats)
      assert_equal "1 seat", variants.first.name
      assert_equal 1599, variants.first.amount_cents
    end
  end

  # api_key authenticates every desktop client, so a database dump must not hand it over in the
  # clear. Deterministic, or the unique index and Api::BaseController's find_by would break.
  test "api_key is stored encrypted and still resolves a product" do
    product = products(:picmal)
    stored = Product.connection.select_value(
      Product.sanitize_sql([ "SELECT api_key FROM products WHERE id = ?", product.id ]))

    assert_not_equal product.api_key, stored, "api_key is sitting in the clear"
    assert product.api_key.start_with?("prod_"), "it must still decrypt for the app"
    assert_equal product, Product.find_by(api_key: product.api_key)
  end

  test "a new product has no issuance key, so it cannot mint through the API" do
    assert_nil create_product.issuance_api_key
  end

  test "rotate_issuance_api_key! returns a fresh key, stored encrypted, that resolves the product" do
    product = products(:picmal)
    first = product.rotate_issuance_api_key!
    second = product.rotate_issuance_api_key!

    assert first.start_with?("iss_")
    assert_not_equal first, second
    assert_not_equal product.api_key, second
    assert_equal product, Product.find_by(issuance_api_key: second)
    assert_nil Product.find_by(issuance_api_key: first)

    stored = Product.connection.select_value(
      Product.sanitize_sql([ "SELECT issuance_api_key FROM products WHERE id = ?", product.id ]))
    assert_not_equal second, stored, "issuance_api_key is sitting in the clear"
  end

  test "rotate_api_key! replaces the client key and the old one stops resolving" do
    product = products(:picmal)
    old_key = product.api_key
    new_key = product.rotate_api_key!

    assert new_key.start_with?("prod_")
    assert_not_equal old_key, new_key
    assert_equal product, Product.find_by(api_key: new_key)
    assert_nil Product.find_by(api_key: old_key)
  end

  test "issuance_api_key is unique across products" do
    key = products(:picmal).rotate_issuance_api_key!
    other = products(:cozy)
    other.issuance_api_key = key
    assert_not other.valid?
    assert_includes other.errors.attribute_names, :issuance_api_key
  end

  # The renewal SKU is a discount for existing owners and the cheapest price on the product —
  # left in, it would headline the storefront and win the cheapest-variant fallback.
  test "variants asks Stripe for a full page, not its default of 10" do
    asked = nil
    list = ->(params, *_) { asked = params; Struct.new(:data).new([]) }
    Stripe::Price.stub(:list, list) { products(:picmal).variants }
    assert_equal 100, asked[:limit]
  end

  test "variants hides the renewal price from the storefront" do
    product = products(:picmal)
    product.update!(renewal_stripe_price_id: "price_renew")
    list = Struct.new(:data).new([
      fake_price("price_renew", "Renew", 1700, { "seats" => "1" }),
      fake_price("price_full",  "Full",  3500, { "seats" => "1" })
    ])

    Stripe::Price.stub(:list, list) do
      assert_equal [ "price_full" ], product.variants.map(&:price_id)
    end
  end

  test "create_checkout_session refuses the renewal price outside a renewal" do
    product = products(:picmal)
    product.update!(renewal_stripe_price_id: "price_renew")
    price = Struct.new(:id, :product, :metadata)
      .new("price_renew", product.stripe_product_id, { "seats" => "1" })

    Stripe::Price.stub(:retrieve, ->(*_) { price }) do
      assert_raises(Product::CheckoutNotConfigured) do
        product.create_checkout_session(price_id: "price_renew", email: "a@b.com")
      end

      # A key that resolves to nothing is the whole attack: presence alone used to pass, and
      # fulfillment then minted a full license at the discounted price.
      assert_raises(Product::CheckoutNotConfigured) do
        product.create_checkout_session(price_id: "price_renew", email: "a@b.com",
          renew_license_key: "PICM-NOT-A-REAL-KEY")
      end

      Stripe::Checkout::Session.stub(:create, ->(*_) { :session }) do
        assert_equal :session, product.create_checkout_session(price_id: "price_renew",
          email: "a@b.com", renew_license_key: licenses(:picmal_expired).license_key)
      end
    end
  end

  # The column names one price and starts out unset, which is how a $24 renewal SKU came to sit
  # publicly buyable as a full license. The flag on the price itself is the half that can't be
  # left switched off, and it still refuses once the column has moved to a newer renewal SKU.
  test "create_checkout_session refuses a flagged renewal price the column doesn't name" do
    product = products(:picmal)
    product.update!(renewal_stripe_price_id: nil)
    price = Struct.new(:id, :product, :metadata)
      .new("price_renew", product.stripe_product_id, { "seats" => "1", "renewal" => "1" })

    Stripe::Price.stub(:retrieve, ->(*_) { price }) do
      assert_raises(Product::CheckoutNotConfigured) do
        product.create_checkout_session(price_id: "price_renew", email: "a@b.com")
      end

      Stripe::Checkout::Session.stub(:create, ->(*_) { :session }) do
        assert_equal :session, product.create_checkout_session(price_id: "price_renew",
          email: "a@b.com", renew_license_key: licenses(:picmal_expired).license_key)
      end
    end
  end

  # A valid key used to be enough: the buyer typed another address at Stripe, fulfill! saw a
  # customer who didn't own the license, and minted a brand-new full license at the discount.
  # Prefilling the owner's address locks Stripe's email field, so the payment lands on the owner.
  test "create_checkout_session locks owner-only prices to the license owner's email" do
    product = products(:picmal)
    product.update!(renewal_stripe_price_id: "price_renew")
    fake = Struct.new(:id, :product, :metadata)
    renewal = fake.new("price_renew", product.stripe_product_id, { "seats" => "1" })
    upgrade = fake.new("price_up", product.stripe_product_id, { "seats" => "5", "upgrade_from_seats" => "2" })
    owned = licenses(:picmal_expired)
    upgradable = product.licenses.create!(status: "active", max_activations: 2, customer: owned.customer)
    unclaimed = product.licenses.create!(status: "active", max_activations: 2)

    email_for = lambda do |price, **keys|
      captured = nil
      Stripe::Price.stub(:retrieve, ->(*_) { price }) do
        Stripe::Checkout::Session.stub(:create, ->(params, *_) { captured = params; :session }) do
          product.create_checkout_session(price_id: price.id, email: "someone-else@example.com", **keys)
        end
      end
      captured[:customer_email]
    end

    assert_equal owned.customer.email, email_for.call(renewal, renew_license_key: owned.license_key)
    assert_equal owned.customer.email, email_for.call(upgrade, upgrade_license_key: upgradable.license_key)
    assert_equal "someone-else@example.com", email_for.call(upgrade, upgrade_license_key: unclaimed.license_key),
      "an imported license has no owner yet, so whoever pays claims it"
  end

  test "variants hides a flagged renewal price the column doesn't name" do
    product = products(:picmal)
    product.update!(renewal_stripe_price_id: nil)
    list = Struct.new(:data).new([
      fake_price("price_renew", "Renew", 1700, { "seats" => "1", "renewal" => "1" }),
      fake_price("price_full",  "Full",  3500, { "seats" => "1" })
    ])

    Stripe::Price.stub(:list, list) do
      assert_equal [ "price_full" ], product.variants.map(&:price_id)
    end
  end

  # Upgrade SKUs are pay-the-difference discounts against a license the buyer already owns —
  # on the storefront they'd headline the buy button at $15.
  test "variants hides upgrade prices from the storefront" do
    list = Struct.new(:data).new([
      fake_price("price_up",   "1 to 2", 1500, { "seats" => "2", "upgrade_from_seats" => "1" }),
      fake_price("price_full", "Full",   3900, { "seats" => "2" })
    ])
    Stripe::Price.stub(:list, list) do
      assert_equal [ "price_full" ], products(:picmal).variants.map(&:price_id)
    end
  end

  test "upgrade_variants lists only upgrade prices, with their from-seat gate" do
    list = Struct.new(:data).new([
      fake_price("price_up",   "1 to 2", 1500, { "seats" => "2", "upgrade_from_seats" => "1" }),
      fake_price("price_full", "Full",   3900, { "seats" => "2" })
    ])
    Stripe::Price.stub(:list, list) do
      variants = products(:picmal).upgrade_variants
      assert_equal [ "price_up" ], variants.map(&:price_id)
      assert_equal 1, variants.first.from_seats
      assert_equal 2, variants.first.seats
    end
    assert_equal [], products(:cozy).upgrade_variants, "no Stripe product, no upgrades, no Stripe call"
  end

  test "create_checkout_session refuses an upgrade price without an eligible license" do
    product = products(:picmal)
    price = Struct.new(:id, :product, :metadata)
      .new("price_up", product.stripe_product_id, { "seats" => "5", "upgrade_from_seats" => "2" })

    Stripe::Price.stub(:retrieve, ->(*_) { price }) do
      # No key, junk key, or a license at the wrong seat count — all the same attack as the
      # renewal price: buying a full license at the discounted upgrade rate.
      assert_raises(Product::CheckoutNotConfigured) do
        product.create_checkout_session(price_id: "price_up", email: "a@b.com")
      end
      assert_raises(Product::CheckoutNotConfigured) do
        product.create_checkout_session(price_id: "price_up", email: "a@b.com",
          upgrade_license_key: "PICM-NOT-A-REAL-KEY")
      end
      wrong_seats = product.licenses.create!(status: "active", max_activations: 5)
      assert_raises(Product::CheckoutNotConfigured) do
        product.create_checkout_session(price_id: "price_up", email: "a@b.com",
          upgrade_license_key: wrong_seats.license_key)
      end

      eligible = product.licenses.create!(status: "active", max_activations: 2)
      captured = nil
      Stripe::Checkout::Session.stub(:create, ->(params, *_) { captured = params; :session }) do
        assert_equal :session, product.create_checkout_session(price_id: "price_up",
          email: "a@b.com", upgrade_license_key: eligible.license_key)
      end
      assert_equal eligible.license_key, captured[:metadata][:upgrade_license_key]
    end
  end

  # The question only earns its place if it never blocks a sale, and the weekly tally is only
  # readable if it counts first-time buyers alone.
  test "checkout asks how they found us, at first-time prices only" do
    product = products(:picmal)
    product.update!(renewal_stripe_price_id: "price_renew")
    fake = Struct.new(:id, :product, :metadata)
    owned = licenses(:picmal_expired)
    captured = nil

    ask = lambda do |price, **args|
      Stripe::Price.stub(:retrieve, ->(*_) { price }) do
        Stripe::Checkout::Session.stub(:create, ->(params, *_) { captured = params; :session }) do
          product.create_checkout_session(email: nil, **args, price_id: price.id)
        end
      end
      captured[:custom_fields]
    end

    full = fake.new("price_full", product.stripe_product_id, { "seats" => "1" })
    field = ask.call(full).sole
    assert_equal "source", field[:key]
    assert_not field[:optional], "sales by source needs every first-time buyer's answer"
    assert_equal "How did you find this app?", field[:label][:custom]
    values = field[:dropdown][:options].map { |o| o[:value] }
    assert_includes values, "dontremember", "a required question needs an honest way out"
    assert_empty %w[reddit indieappsales xtwitter newsletterblog search friend aiassistant bundledeal other] - values,
      "renaming a value breaks comparison with earlier weeks"
    assert field[:dropdown][:options].all? { |o| o[:value].match?(/\A[a-z0-9]+\z/) },
      "Stripe rejects option values that are not alphanumeric"

    # Neither owner-only price is reachable without a license key the guards above accepted,
    # so both are existing owners who answered this once already.
    renewal = fake.new("price_renew", product.stripe_product_id, { "seats" => "1" })
    assert_empty ask.call(renewal, renew_license_key: owned.license_key),
      "a renewing owner already answered this once"

    upgrade_price = fake.new("price_up", product.stripe_product_id,
      { "seats" => "5", "upgrade_from_seats" => "2" })
    eligible = product.licenses.create!(status: "active", max_activations: 2)
    assert_empty ask.call(upgrade_price, upgrade_license_key: eligible.license_key),
      "a seat upgrade is an existing owner too"

    # /api/checkout is public and copies both keys off the URL, so the keys cannot be trusted
    # to decide this. A junk key and somebody else's real key both fall through to
    # issue_license!, which makes them first-time sales the tally has to count.
    assert_equal [ Product::SOURCE_FIELD ], ask.call(full, renew_license_key: "PICM-NOPE"),
      "a key that resolves to nothing is a first-time buyer"
    assert_equal [ Product::SOURCE_FIELD ], ask.call(full, renew_license_key: owned.license_key),
      "somebody else's key mints a new license, so it is a first-time sale"
  end

  test "checkout asks for promotions consent and a recovery link only when recovery is configured" do
    product = products(:picmal)
    price = Struct.new(:id, :product, :metadata).new("price_full", product.stripe_product_id, { "seats" => "1" })
    create = lambda do
      captured = nil
      Stripe::Price.stub(:retrieve, ->(*_) { price }) do
        Stripe::Checkout::Session.stub(:create, ->(params, *_) { captured = params; :session }) do
          product.create_checkout_session(price_id: price.id, email: "a@b.com")
        end
      end
      captured
    end

    off = create.call
    assert_not off.key?(:consent_collection), "Picmal's Stripe account rejects consent_collection"
    assert_not off.key?(:after_expiration)

    product.update!(checkout_recovery_transactional_id: "tmpl_recovery")
    on = create.call
    assert_equal({ promotions: "auto" }, on[:consent_collection])
    assert_equal({ recovery: { enabled: true, allow_promotion_codes: true } }, on[:after_expiration])
    assert_equal off, on.except(:consent_collection, :after_expiration)
  end

  test "variants falls back to max_activations_default when seats metadata is absent" do
    list = Struct.new(:data).new([ fake_price("price_x", "Studio", 12000, {}) ])
    Stripe::Price.stub(:list, list) do
      assert_equal products(:picmal).max_activations_default, products(:picmal).variants.first.seats
    end
  end

  test "seats_for: explicit unlimited, a count, or the product default (H3)" do
    product = products(:picmal) # max_activations_default: 5
    assert_nil product.seats_for(fake_price("p", "n", 100, { "seats" => "unlimited" })), "explicit unlimited"
    assert_nil product.seats_for(fake_price("p", "n", 100, { "seats" => "0" })), "0 = unlimited"
    assert_equal 4, product.seats_for(fake_price("p", "n", 100, { "seats" => "4" }))
    assert_equal 5, product.seats_for(fake_price("p", "n", 100, {})), "blank falls back to the default"
  end

  test "create_checkout_session refuses a price with no seats and no product default (H3)" do
    product = products(:picmal)
    product.update!(max_activations_default: nil)
    price = Struct.new(:id, :product, :metadata).new("price_x", product.stripe_product_id, {})
    Stripe::Price.stub(:retrieve, ->(*_) { price }) do
      assert_raises(Product::CheckoutNotConfigured) do
        product.create_checkout_session(price_id: "price_x", email: "a@b.com")
      end
    end
  end

  test "issue_license! ignores an unrecognized update_policy from price metadata (L1)" do
    license = products(:picmal).issue_license!(customer: customers(:alberto),
      quantity: 1, stripe_payment_id: "pi_l1", update_policy: "bogus")
    assert_nil license.update_policy, "bad enum dropped, not persisted"
    assert_equal "time_limited", license.effective_update_policy, "falls back to the product's policy"
  end

  test "issue_license! records a purchase payment for the intent" do
    license = products(:picmal).issue_license!(customer: customers(:alberto),
      quantity: 1, stripe_payment_id: "pi_pay", amount_cents: 2999, currency: "eur")
    payment = license.payments.sole
    assert payment.kind_purchase?
    assert_equal "pi_pay", payment.stripe_payment_intent
  end

  # Branding is interpolated into an inline style attribute and an <img src> on the portal,
  # so a malformed value has to be rejected at the model rather than reach the page.
  test "branding accepts blank, hex colors and http urls, and rejects anything else" do
    product = create_product
    assert product.valid?, "blank branding should be allowed"

    product.assign_attributes(accent_color: "#2563eb", background_color: "#fff",
      logo_url: "https://example.com/logo.svg")
    assert product.valid?, product.errors.full_messages.to_sentence

    product.accent_color = "red; background: url(evil)"
    assert_not product.valid?
    assert_includes product.errors[:accent_color].to_sentence, "hex color"

    product.accent_color = "#2563eb"
    product.logo_url = "javascript:alert(1)"
    assert_not product.valid?
    assert_includes product.errors[:logo_url].to_sentence, "http"
  end

  test "brand_style emits only validated colours and nothing for an unbranded product" do
    assert_equal "", create_product.brand_style, "an unbranded product must not override anything"

    branded = create_product
    branded.update!(accent_color: "#2563eb", background_color: "#f9fafb")
    style = branded.brand_style
    assert_includes style, "--color-accent-600: #2563eb"
    assert_includes style, "--color-accent-50: color-mix(in oklab, #2563eb 10%, white)"
    assert_includes style, "--color-accent-800: color-mix(in oklab, #2563eb 68%, black)"
    assert_includes style, "--brand-btn: var(--color-accent-600)"
    assert_includes style, "--brand-bg: #f9fafb"

    # Bypasses validation the way a bad backfill or console edit would.
    branded.update_column(:accent_color, "red;}html{display:none")
    assert_equal "--brand-bg: #f9fafb", branded.brand_style
  end

  test "matching finds a product by slug or display name, any case" do
    product = products(:cozy)
    assert_equal product, Product.matching("cozy").first
    assert_equal product, Product.matching(" Cozy ").first
    assert_equal product, Product.matching(product.name.upcase).first
    assert_nil Product.matching("nobody").first
  end


  test "trial_report counts a trial as bought when its Mac activates a paid license" do
    product = products(:picmal)
    product.update!(trial_days: 7)
    now = Time.zone.parse("2026-09-30 12:00")

    travel_to now - 20.days do # week of 7 Sep: three ended trials, one bought on day 3
      product.trial_for(hardware_id: "HW-BUY")
      product.trial_for(hardware_id: "HW-MISS")
      product.trial_for(hardware_id: "HW-REFUND")
    end
    paid = lambda do |hardware_id, at, status: "active"|
      travel_to(at) { product.licenses.create!(status:, max_activations: 1).activate!(hardware_id:) }
    end
    paid.call("HW-BUY", now - 17.days)
    paid.call("HW-REFUND", now - 16.days, status: "refunded") # refunded is not a sale
    paid.call("HW-MISS", now - 30.days) # bought before the trial: not this trial's sale

    travel_to(now - 2.days) { product.trial_for(hardware_id: "HW-NEW") } # still running

    report = product.trial_report(now:)
    assert_equal [ Date.new(2026, 9, 28), Date.new(2026, 9, 7) ], report.weeks.map(&:week)

    running, ended = report.weeks
    assert_equal [ 1, 1, 0, nil ], [ running.started, running.running, running.converted, running.rate ]
    assert_equal [ 3, 0, 1 ], [ ended.started, ended.running, ended.converted ]
    assert_in_delta 1.0 / 3, ended.rate
    assert_in_delta 3.0, ended.median_days

    # The total is the whole window as one cohort, so its rate skips the running trial too.
    assert_equal [ 4, 1, 3, 1 ], [ report.total.started, report.total.running,
      report.total.decided, report.total.converted ]
    assert_in_delta 1.0 / 3, report.total.rate
  end

  test "trial_report is empty for a product without a trial" do
    assert_predicate products(:cozy).trial_report, :empty?
    assert_not_includes Product.with_trial, products(:cozy)
  end
  private
    def fake_price(id, nickname, unit_amount, metadata)
      # Trailing currency defaults to nil for the callers that don't care.
      Struct.new(:id, :nickname, :unit_amount, :metadata, :currency).new(id, nickname, unit_amount, metadata)
    end

    def create_product
      suffix = SecureRandom.hex(4)
      Product.create!(
        name: "New #{suffix}", slug: "new-#{suffix}",
        bundle_identifier: "com.x.new-#{suffix}",
        license_prefix: "NEW#{suffix}", update_policy: "lifetime"
      )
    end
end
