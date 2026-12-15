require "test_helper"

class PlausibleTest < ActiveSupport::TestCase
  UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/19.0 Safari/605.1.15"

  test "sends the sale as the buyer, so Plausible joins it to their visit" do
    sent = deliver(accepted).first

    assert_equal "https://plausible.example/api/event", sent.uri.to_s
    assert_equal UA, sent["User-Agent"]
    assert_equal "203.0.113.7", sent["X-Plausible-IP"]
    assert_equal "203.0.113.7", sent["X-Forwarded-For"]
    assert_equal "application/json", sent["Content-Type"]
    assert_equal({ "name" => "Purchase", "domain" => "example.com", "url" => "https://example.com/pricing",
      "props" => { "amount" => "39.00", "currency" => "USD", "item" => "price_1", "kind" => "renewal" } },
      JSON.parse(sent.body))
  end

  test "an amount is in major units, whatever the currency counts in" do
    assert_equal "29.99", Plausible.amount(2999, "usd")
    assert_equal "39.00", Plausible.amount(3900, "eur")
    assert_equal "4900", Plausible.amount(4900, "jpy")
  end

  test "the page is the buy click's own, only when it is on the product's site" do
    {
      "https://example.com/pricing?license_key=SECRET#plans" => "https://example.com/pricing",
      "https://www.example.com/" => "https://www.example.com/",
      "https://notexample.com/pricing" => "https://example.com/",
      "https://example.com.evil.test/" => "https://example.com/",
      "javascript:alert(1)" => "https://example.com/",
      "not a url" => "https://example.com/",
      nil => "https://example.com/"
    }.each do |referrer, url|
      assert_equal url, visit(referrer:).url_on("example.com"), referrer.inspect
    end
  end

  test "an event Plausible drops is reported as not sent" do
    dropped = accepted.tap { |response| response["x-plausible-dropped"] = "1" }
    assert_equal false, deliver(dropped).last
    assert_equal true, deliver(accepted).last
  end

  test "an outage fails loudly, so the job retries" do
    error = assert_raises(RuntimeError) { deliver(Net::HTTPServiceUnavailable.new("1.1", "503", "Unavailable")) }
    assert_match "503", error.message
  end

  private
    def visit(referrer: "https://example.com/pricing")
      Plausible::Visit.new(ip: "203.0.113.7", user_agent: UA, referrer:)
    end

    def accepted = Net::HTTPAccepted.new("1.1", "202", "Accepted")

    def deliver(response)
      sent = nil
      http = Object.new
      http.define_singleton_method(:request) { |req| sent = req; response }
      result = with_env("PLAUSIBLE_URL" => "https://plausible.example") do
        Net::HTTP.stub(:start, ->(*_a, **_k, &blk) { blk.call(http) }) do
          Plausible.send_purchase(domain: "example.com", visit:, amount: 3900, currency: "usd",
            item: "price_1", kind: "renewal")
        end
      end
      [ sent, result ]
    end

    def with_env(vars)
      original = vars.keys.index_with { |key| ENV[key] }
      vars.each { |key, value| ENV[key] = value }
      yield
    ensure
      original.each { |key, value| ENV[key] = value }
    end
end
