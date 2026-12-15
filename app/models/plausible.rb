require "net/http"

# Plausible Events API. The storefront records the visit; only the Stripe webhook knows it ended in a
# sale, so the sale is sent from here as a custom event. Plausible joins a server-sent event to a visit
# only when it carries that visitor's IP address and user agent, within 30 minutes of their last event.
module Plausible
  # Stripe amounts are in minor units, except in currencies that have none.
  ZERO_DECIMAL = %w[BIF CLP DJF GNF JPY KMF KRW MGA PYG RWF UGX VND VUV XAF XOF XPF].freeze

  # What the buy click looked like to Plausible. It waits in the cache under the checkout session it
  # started, which is all the webhook has to find it by, and leaves when the sale is sent or the
  # session can no longer complete. Never stored with the sale, and never sent to Stripe.
  Visit = Data.define(:ip, :user_agent, :referrer) do
    def self.from(request) = new(ip: request.remote_ip, user_agent: request.user_agent, referrer: request.referer)

    def self.recall(checkout_session_id)
      Rails.cache.read(cache_key(checkout_session_id))&.then { |visit| new(**visit) }
    end

    def self.forget(checkout_session_id) = Rails.cache.delete(cache_key(checkout_session_id))

    def self.cache_key(checkout_session_id) = "plausible/visit/#{checkout_session_id}"

    # A checkout session expires 24 hours after it was created.
    def remember(checkout_session_id)
      Rails.cache.write(self.class.cache_key(checkout_session_id), to_h, expires_in: 1.day)
    end

    # The page the buy click came from, when it is on the product's own site, without its query.
    # Anything else counts as the site's home page.
    def url_on(domain)
      uri = URI.parse(referrer.to_s)
      return "https://#{domain}/" unless uri.is_a?(URI::HTTP) && (uri.host == domain || uri.host.to_s.end_with?(".#{domain}"))
      uri.query = uri.fragment = nil
      uri.to_s
    rescue URI::InvalidURIError
      "https://#{domain}/"
    end
  end

  def self.events_uri = URI.join(ENV.fetch("PLAUSIBLE_URL", "https://plausible.io"), "/api/event")

  def self.amount(minor_units, currency)
    ZERO_DECIMAL.include?(currency.to_s.upcase) ? minor_units.to_s : format("%.2f", minor_units / 100.0)
  end

  # Returns false when Plausible threw the event away (a bot user agent, an excluded IP address).
  # It answers 202 either way, and the same event sent again would be thrown away again.
  def self.send_purchase(domain:, visit:, amount:, currency:, item:, kind:)
    uri = events_uri
    req = Net::HTTP::Post.new(uri)
    req["Content-Type"] = "application/json"
    req["User-Agent"] = visit.user_agent
    # A self-hosted Plausible reads X-Plausible-IP first. X-Forwarded-For alone is not enough there: a
    # proxy in front of it may replace that header with this server's address. Plausible Cloud reads the latter.
    req["X-Plausible-IP"] = visit.ip
    req["X-Forwarded-For"] = visit.ip
    req.body = JSON.generate(name: "Purchase", domain:, url: visit.url_on(domain),
      props: { amount: amount(amount, currency), currency: currency.to_s.upcase, item:, kind: })

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https") { |http| http.request(req) }
    raise "Plausible #{response.code}" unless response.is_a?(Net::HTTPSuccess)
    return true unless response["x-plausible-dropped"] == "1"
    Rails.logger.warn("[plausible] #{domain} dropped a Purchase of #{item}")
    false
  end
end
