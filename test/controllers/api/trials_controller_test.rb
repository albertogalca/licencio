require "test_helper"

class Api::TrialsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @product = Product.find_by!(update_policy: "time_limited")
    @product.update!(trial_days: 7, trial_discount_transactional_id: "tmpl_trial", trial_discount_code: "TRIAL")
    travel_to(8.days.ago) { @product.trial_for(hardware_id: "HW-ENDED") }
    @product.trial_for(hardware_id: "HW-LIVE")
  end

  test "an ended trial gets the code mailed, and the response never carries it" do
    assert_enqueued_with(job: TrialDiscountJob, args: [ @product, "ada@example.com", { newsletter: false } ]) do
      ask(email: " Ada@Example.com ")
    end
    assert_response :ok
    assert_equal({ "sent" => true }, response.parsed_body)
  end

  test "the newsletter is only joined when the box was ticked" do
    assert_enqueued_with(job: TrialDiscountJob, args: [ @product, "ada@example.com", { newsletter: true } ]) do
      ask(newsletter: true)
    end
  end

  test "a running trial, an unknown device and a paid device get nothing" do
    paid = @product.licenses.create!(status: "active", expires_at: 1.day.ago)
    paid.activations.create!(hardware_id: "HW-PAID", activated_at: 2.years.ago)

    refuses("trial_not_ended", :forbidden) { ask(hardware_id: "HW-LIVE") }
    refuses("trial_not_ended", :forbidden) { ask(hardware_id: "HW-NEVER") }
    refuses("trial_not_ended", :forbidden) { ask(hardware_id: "HW-PAID") }
    refuses("missing_hardware_id", :unprocessable_entity) { ask(hardware_id: "") }
  end

  test "a trial of another product doesn't count" do
    other = Product.where.not(id: @product.id).first
    other.update!(trial_discount_transactional_id: "tmpl_other", trial_discount_code: "OTHER")

    refuses("trial_not_ended", :forbidden) { ask(product: other) }
  end

  test "something that isn't an address is refused" do
    refuses("invalid_email", :unprocessable_entity) { ask(email: "ada@") }
  end

  test "a product with half the setup has no discount" do
    @product.update!(trial_discount_code: nil)
    refuses("trial_discount_unavailable", :service_unavailable) { ask }
  end

  test "the API key is required" do
    post "/api/trials/discount", params: { hardware_id: "HW-ENDED", email: "ada@example.com" }, as: :json
    assert_response :unauthorized
  end

  private
    def ask(product: @product, hardware_id: "HW-ENDED", email: "ada@example.com", **extra)
      post "/api/trials/discount", params: { hardware_id:, email:, **extra },
        headers: { "X-Api-Key" => product.api_key }, as: :json
    end

    def refuses(code, status, &)
      assert_no_enqueued_jobs(&)
      assert_response status
      assert_equal code, response.parsed_body["code"]
    end
end
