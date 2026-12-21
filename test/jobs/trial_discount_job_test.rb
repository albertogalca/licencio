require "test_helper"

class TrialDiscountJobTest < ActiveJob::TestCase
  setup do
    @product = Product.find_by!(update_policy: "time_limited")
    @product.update!(trial_discount_transactional_id: "tmpl_trial", trial_discount_code: "TRIAL")
  end

  test "sends the code with the template's data, once a day" do
    sent = deliver { 2.times { ask("ada@example.com") } }

    assert_equal 1, sent.size
    assert_equal "tmpl_trial", sent.sole[:transactional_id]
    assert_equal "ada@example.com", sent.sole[:email]
    assert_equal({ discount_code: "TRIAL", pricing_url: @product.checkout_cancel_url,
                   product_name: @product.name, sender_email: nil }, sent.sole[:data])
  end

  test "somebody who lost the email can ask again another day" do
    sent = deliver do
      ask("ada@example.com")
      travel(1.day) { ask("ada@example.com") }
    end

    assert_equal 2, sent.size
  end

  test "an owner gets their key instead of a code" do
    owner = @product.licenses.where.not(customer: nil).first.customer

    sent = deliver do
      assert_enqueued_with(job: PortalAccessJob) { ask(owner.email.upcase) }
    end

    assert_empty sent
  end

  test "a refunded buyer gets the code" do
    owner = Customer.create!(email: "refunded@example.com")
    @product.licenses.create!(customer: owner, status: "refunded")

    assert_equal 1, deliver { ask(owner.email) }.size
  end

  test "the mailing list is only touched with consent" do
    deliver do
      assert_no_enqueued_jobs(only: LoopsContactJob) { ask("ada@example.com") }
      assert_enqueued_with(job: LoopsContactJob) { ask("grace@example.com", newsletter: true) }
    end
  end

  private
    def ask(email, **) = TrialDiscountJob.perform_now(@product, email, **)

    def deliver(&)
      sent = []
      Loops.stub(:send_transactional, ->(**kwargs) { sent << kwargs }, &)
      sent
    end
end
