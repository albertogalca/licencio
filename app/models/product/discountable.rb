# Discounts that reach a buyer only by email: the app or the storefront asks, and a Stripe
# promotion code goes to the address given, never into the response.
module Product::Discountable
  extend ActiveSupport::Concern

  # Both halves or nothing, in either pair: a code with no template can't be delivered, and a
  # template with no code would mail an empty discount.
  def student_discount? = student_transactional_id.present? && student_discount_code.present?
  def trial_discount? = trial_discount_transactional_id.present? && trial_discount_code.present?

  def email_student_discount(customer)
    email_discount(customer, kind: "student_discount", code: student_discount_code,
      transactional_id: student_transactional_id)
  end

  def email_trial_discount(customer)
    email_discount(customer, kind: "trial_discount", code: trial_discount_code,
      transactional_id: trial_discount_transactional_id)
  end

  private
    # One code per address per product per day. The per-IP rate limit alone would still let a
    # botnet bury one inbox. The slug is in the key because somebody after two products asks
    # twice on the same day, and a date-only key silently swallowed the second request and left
    # them holding the first product's code.
    def email_discount(customer, kind:, code:, transactional_id:)
      Notification.once(customer:, kind:, reference_id: "#{slug}:#{Date.current}") do
        Loops.send_transactional(
          api_key: loops_api_key_or_default,
          transactional_id:,
          email: customer.email,
          data: { discount_code: code, pricing_url: checkout_cancel_url, product_name: name, sender_email: }
        )
      end
    end
end
