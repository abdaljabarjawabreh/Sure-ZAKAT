require "test_helper"

class Zakat::Payments::ReviewTest < ActiveSupport::TestCase
  ClosingStrategy = Class.new { def early_payment_is_credit? = false }
  Tracker = Struct.new(:calculator, :payment_parts, :credit) do
    def strategy = ClosingStrategy.new
    def held? = false
  end
  Calculator = Struct.new(:currency)

  setup do
    @user = users(:family_admin)
    @older = ZakatCycle.new(id: "00000000-0000-0000-0000-000000000001", started_on: Date.new(2025, 1, 1), ends_on: Date.new(2026, 1, 1), status: "due")
    @newer = ZakatCycle.new(id: "00000000-0000-0000-0000-000000000002", started_on: Date.new(2026, 1, 1), ends_on: Date.new(2027, 1, 1), status: "active")
  end

  test "records returned in a different order, or written with other decimals, give the same digest" do
    one = review([ [ @older, 100.to_d, BigDecimal("250") ], [ @newer, 100.to_d, BigDecimal("50.50") ] ])
    other = review([ [ @newer, 100.to_d, BigDecimal("50.5000") ], [ @older, 100.to_d, BigDecimal("250.00") ] ])

    assert_equal one.digest, other.digest
  end

  test "the figures that make up the payment change the digest" do
    base = review([ [ @older, 1.to_d, 250.to_d ] ])

    assert_not_equal base.digest, review([ [ @older, 1.to_d, 250.01.to_d ] ]).digest
    assert_not_equal base.digest, review([ [ @older, 1.to_d, 250.to_d ] ], credit: 1).digest
    assert_not_equal base.digest, review([ [ @older, 1.to_d, 250.to_d ] ], currency: "EUR").digest
  end

  test "currencies with different precision compare exactly" do
    assert_equal review([ [ @older, 1.to_d, 250.to_d ] ], currency: "JPY").digest, review([ [ @older, 1.to_d, BigDecimal("250.0") ] ], currency: "JPY").digest
    assert_not_equal review([ [ @older, 1.to_d, BigDecimal("0.001") ] ], currency: "KWD").digest, review([ [ @older, 1.to_d, BigDecimal("0.002") ] ], currency: "KWD").digest
  end

  test "completed and early amounts are told apart and the credit comes off the total" do
    review = review([ [ @older, 1.to_d, 250.to_d ], [ @newer, 1.to_d, 50.to_d ] ], credit: 100)

    assert_equal 300, review.total
    assert_equal 250, review.completed
    assert_equal 50, review.early
    assert_equal 200, review.remaining
    assert_equal 150, review.due_remaining
  end

  test "the token round-trips for its user only" do
    review = review([ [ @older, 1.to_d, 250.to_d ] ])
    reviewed = Zakat::Payments::Review.reviewed(review.token, @user)

    assert review.matches?(reviewed)
    assert_equal 250, reviewed.amount
    assert_equal "USD", reviewed.currency
    assert_nil Zakat::Payments::Review.reviewed(review.token, users(:family_member))
    assert_nil Zakat::Payments::Review.reviewed(nil, @user)
  end

  test "the change is named by what differs" do
    reviewed = Zakat::Payments::Review.reviewed(review([ [ @older, 1.to_d, 250.to_d ] ]).token, @user)

    assert_equal :amount, review([ [ @older, 1.to_d, 300.to_d ] ]).change_from(reviewed)
    assert_equal :currency, review([ [ @older, 1.to_d, 250.to_d ] ], currency: "EUR").change_from(reviewed)
    assert_equal :breakdown, review([ [ @newer, 1.to_d, 250.to_d ] ]).change_from(reviewed)
  end

  private
    def review(parts, credit: 0, currency: "USD")
      Zakat::Payments::Review.new(@user, Tracker.new(Calculator.new(currency), parts, credit.to_d))
    end
end
