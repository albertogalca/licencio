class StudentDiscountJob < ApplicationJob
  def perform(product, email)
    return if product.nil? || !product.student_discount?

    # A student isn't a buyer yet, but Customer is what Notification dedups on, and a
    # customer with no license never reaches Product#customers (it goes through
    # licenses), so this can't inflate the storefront's "trusted by N".
    product.email_student_discount(Customer.upsert!(email:))
  end
end
