require "test_helper"

class Zakat::WealthHistoryTest < ActiveSupport::TestCase
  # Values each balance at the rate it is given, or at 1.5 (today's rate).
  class FakeCalculator
    def today = Date.current
    def unconverted_currencies = []

    attr_reader :accounts, :currency

    def initialize(accounts)
      @accounts = accounts
      @currency = "USD"
    end

    def component_parts(_account, balance, _cash_balance, rate: nil)
      [ balance * (rate || BigDecimal("1.5")), 0.to_d, 0.to_d ]
    end

    def standing_income(_date) = 0.to_d
    def raw_net_wealth = 0.to_d
  end

  setup do
    @today = Date.current
    @family = families(:dylan_family)
    ExchangeRate.where(from_currency: "EUR", to_currency: "USD").delete_all
  end

  test "a day that goes up as another goes down changes the fingerprint" do
    account = accounts(:depository)
    rows = (1..3).map { |n| account.balances.create!(date: @today - 10 - n, balance: 5100, cash_balance: 5100, currency: account.currency) }
    calculator = FakeCalculator.new([ account ])
    before = Zakat::WealthHistory.fingerprint(calculator, before: @today)

    # The same count, the same totals and the same date-weighted total.
    rows[0].update!(balance: 5200, cash_balance: 5200)
    rows[1].update!(balance: 4900, cash_balance: 4900)
    rows[2].update!(balance: 5200, cash_balance: 5200)

    assert_not_equal before, Zakat::WealthHistory.fingerprint(calculator, before: @today)
  end

  test "a corrected exchange rate changes the fingerprint of an account in another currency" do
    account = euro_account
    account.balances.create!(date: @today - 5, balance: 100, cash_balance: 100, currency: "EUR")
    rate = ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @today - 5, rate: 1.1)
    calculator = FakeCalculator.new([ account ])
    before = Zakat::WealthHistory.fingerprint(calculator, before: @today)

    rate.update!(rate: 1.2)

    assert_not_equal before, Zakat::WealthHistory.fingerprint(calculator, before: @today)
  end

  test "past days are converted at the rate of that day" do
    account = euro_account
    account.balances.create!(date: @today - 15, balance: 100, cash_balance: 100, currency: "EUR")
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @today - 10, rate: 2)
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @today - 5, rate: 3)

    history = Zakat::WealthHistory.new(FakeCalculator.new([ account ]), from: @today - 15, to: @today)

    assert_equal 150, history.raw_net(@today - 15), "before any stored rate: today's rate"
    assert_equal 200, history.raw_net(@today - 10)
    assert_equal 200, history.raw_net(@today - 7), "a day without a rate: the last one before it"
    assert_equal 300, history.raw_net(@today - 5)
  end

  private
    def euro_account
      @family.accounts.create!(name: "Euro savings", balance: 100, currency: "EUR", accountable: Depository.new)
    end
end
