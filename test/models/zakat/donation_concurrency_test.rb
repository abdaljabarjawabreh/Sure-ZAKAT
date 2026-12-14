require "test_helper"
require "concurrent"

# Two submissions of the same payment form at once, on real connections with real commits.
class Zakat::DonationConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @family = Family.create!(name: "Zakat Double Submit", currency: "USD")
    @family.create_subscription!(status: "trialing", trial_ends_at: 1.week.from_now)
    @user = @family.users.create!(
      email: "zakat-race-#{SecureRandom.hex(4)}@example.com", password: user_password_test,
      first_name: "Zakat", last_name: "Race", role: :admin, onboarded_at: Time.current
    )
    @user.update_zakat_preferences(enabled: true, madhhab: "hanafi", nisab_basis: "silver", silver_price_override: "1")
    @account = @family.accounts.create!(name: "Bank", balance: 10_000, currency: "USD", accountable: Depository.new, owner: @user)
    @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                               status: "due", matured_on: Date.current, matured_net: 10_000)
  end

  teardown do
    next unless @family&.persisted?

    Entry.where(account_id: @family.accounts.select(:id)).destroy_all
    @family.destroy
  end

  test "removing credit loaded before settlement cannot delete it after allocation" do
    credit = @user.zakat_payments.create!(status: "paid", amount: 100, currency: "USD", paid_on: Date.current)
    tracker = Zakat::Tracker.new(@user)
    tracker.refresh!
    token = Zakat::PaymentReview.new(@user, tracker).token
    ready = Concurrent::CountDownLatch.new(1)
    removal = nil

    @user.with_lock do
      removal = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          payment = ZakatPayment.find(credit.id)
          ready.count_down
          payment.remove_if_unused
        end
      end
      assert ready.wait(10)
      result = Zakat::Donation.new(user: @user, recipient: "Local committee", account_id: @account.id, review_token: token).call
      assert result.ok?, result.error.to_s
      assert_equal 150, result.entry.amount
    end

    assert_equal false, removal.value
    assert_equal 100, credit.reload.applied
    assert_equal 250, @user.zakat_payments.sum(:amount)
  ensure
    removal&.join
  end

  test "two simultaneous submissions of one review record a single expense" do
    tracker = Zakat::Tracker.new(@user)
    tracker.refresh!
    token = Zakat::PaymentReview.new(@user, tracker).token
    start = Concurrent::CountDownLatch.new(1)

    results = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          start.wait(10)
          Zakat::Donation.new(user: User.find(@user.id), recipient: "Local committee", account_id: @account.id, review_token: token).call
        end
      end
    end
    start.count_down
    results = results.map(&:value)

    assert_equal 1, results.count(&:ok?)
    assert_equal :nothing_due, results.find { |r| !r.ok? }.error
    assert_equal 1, Entry.where(account_id: @account.id).count
    assert_equal 1, @user.zakat_cycles.paid.count
    assert_equal 1, @user.zakat_payments.count
  end
end
