# A sale is reported to the product's Plausible site instead of its GA4 property. Removing the
# columns discards the stored GA4 secrets; rolling back restores the columns empty.
class ReplaceGoogleAnalyticsWithPlausible < ActiveRecord::Migration[8.1]
  def change
    add_column :products, :plausible_domain, :string
    remove_column :products, :ga4_measurement_id, :string
    remove_column :products, :ga4_api_secret, :string
  end
end
