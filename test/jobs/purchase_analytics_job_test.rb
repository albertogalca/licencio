require "test_helper"

class PurchaseAnalyticsJobTest < ActiveJob::TestCase
  VISIT = Plausible::Visit.new(ip: "203.0.113.7", user_agent: "Mozilla/5.0", referrer: "https://example.com/")

  setup do
    @product = Product.find_by!(update_policy: "time_limited")
    @product.update!(plausible_domain: "example.com")
    @sent = []
  end

  test "sends the sale under the buyer's visit, once, however often the job runs" do
    with_cache do
      VISIT.remember("cs_1")
      2.times { report }
    end

    assert_equal [ { domain: "example.com", visit: VISIT, amount: 3900, currency: "usd", item: "price_1", kind: "purchase" } ], @sent
  end

  test "a sale with no visit sends nothing" do
    with_cache { report }
    assert_empty @sent
  end

  test "a dropped event is not retried" do
    with_cache do
      VISIT.remember("cs_1")
      assert_no_enqueued_jobs { report(result: false) }
      assert_nil Plausible::Visit.recall("cs_1")
    end
  end

  test "an outage is retried, with the visit kept for the retry" do
    with_cache do
      VISIT.remember("cs_1")
      assert_enqueued_with(job: PurchaseAnalyticsJob) { report(result: -> { raise "Plausible 503" }) }
      assert_equal VISIT, Plausible::Visit.recall("cs_1")
    end
  end

  test "a product that stopped reporting sales sends nothing" do
    @product.update!(plausible_domain: nil)
    with_cache do
      VISIT.remember("cs_1")
      report
    end
    assert_empty @sent
  end

  private
    def report(result: true)
      send_purchase = ->(**event) { @sent << event; result.respond_to?(:call) ? result.call : result }
      Plausible.stub(:send_purchase, send_purchase) do
        PurchaseAnalyticsJob.perform_now(@product, checkout_session_id: "cs_1", amount: 3900, currency: "usd",
          item: "price_1", kind: "purchase")
      end
    end
end
