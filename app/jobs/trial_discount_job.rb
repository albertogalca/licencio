class TrialDiscountJob < ApplicationJob
  # newsletter is the box the person ticked. Asking for a code is not consent to a newsletter,
  # so the mailing list is only touched when it is true.
  def perform(product, email, newsletter: false)
    return if product.nil? || !product.trial_discount?

    customer = Customer.with_email(email) || Customer.upsert!(email:)
    customer.subscribe_to_loops_later(product:) if newsletter

    # Somebody who already bought and ran the trial on another Mac needs their key, not a code.
    if customer.licenses.where(product:).where.not(status: "refunded").exists?
      customer.send_portal_access_later(product:)
    else
      product.email_trial_discount(customer)
    end
  end
end
