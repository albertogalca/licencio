class Admin::DashboardController < Admin::BaseController
  def show
    now = Time.current
    since = 30.days.ago(now)
    before = since - 30.days

    # Internal licenses (team, App Review and sandbox purchases) are not customers.
    licenses = License.where(internal: false)
    @active_licenses = licenses.active.count
    @new_licenses    = Trend.new(current: licenses.where(created_at: since..).count,
                                 previous: licenses.where(created_at: before...since).count)
    # ponytail: no refunded_at column — updated_at proxies it since refund! only
    # touches status. Add a refunded_at column if this needs to be exact.
    @refunded        = Trend.new(current: licenses.refunded.where(updated_at: since..).count,
                                 previous: licenses.refunded.where(updated_at: before...since).count)
    # Totals compare with where they stood 30 days ago.
    @customers       = Trend.new(current: Customer.count, previous: Customer.where(created_at: ...since).count)
    @active_devices  = Trend.new(current: Activation.active.count,
                                 previous: Activation.where(activated_at: ...since)
                                             .where("deactivated_at IS NULL OR deactivated_at > ?", since).count)

    # Two grouped queries, not two per product: the Studio Model means the catalogue grows
    # and the overview shouldn't get slower every time it does.
    by_status = licenses.group(:product_id, :status).count
    devices   = Activation.active.joins(:license).group("licenses.product_id").count

    @products = Product.order(:name).map do |product|
      counts = by_status.select { |(id, _), _| id == product.id }
      {
        product:,
        licenses: counts.values.sum,
        active:   counts.fetch([ product.id, "active" ], 0),
        refunded: counts.fetch([ product.id, "refunded" ], 0),
        devices:  devices.fetch(product.id, 0)
      }
    end
  end
end
