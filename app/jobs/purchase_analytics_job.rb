# Reports a sale to the product's Plausible site. Its own job so a Plausible outage never holds up
# fulfillment. The visit is forgotten once Plausible has answered, so a run after that sends nothing.
class PurchaseAnalyticsJob < ApplicationJob
  def perform(product, checkout_session_id:, amount:, currency:, item:, kind:)
    visit = Plausible::Visit.recall(checkout_session_id)
    # Sent from this server's own address, a sale would count as a visitor who never existed.
    return unless visit && product.reports_purchases?
    Plausible.send_purchase(domain: product.plausible_domain, visit:, amount:, currency:, item:, kind:)
    Plausible::Visit.forget(checkout_session_id)
  end
end
