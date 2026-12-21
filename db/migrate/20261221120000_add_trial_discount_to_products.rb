class AddTrialDiscountToProducts < ActiveRecord::Migration[8.1]
  def change
    # Both must be set for /api/trials/discount to do anything (Product#trial_discount?):
    # the Loops template that carries the code, and the Stripe promotion code itself.
    add_column :products, :trial_discount_transactional_id, :string
    add_column :products, :trial_discount_code, :string
  end
end
