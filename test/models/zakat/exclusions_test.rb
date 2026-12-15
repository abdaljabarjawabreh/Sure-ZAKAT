require "test_helper"

class Zakat::ExclusionsTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @user.family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi", silver_price_override: "1", gold_price_override: "1000")
    @today = Date.current
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  test "money paid on early and then spent does not hide new income" do
    account = savings(-20 => 10_000, -10 => 0, -5 => 8_000)
    pay_early(10_000, on: @today - 20)

    calculator = Zakat::Calculator.new(@user.reload)
    assert_equal 0, calculator.excluded_amount
    assert_equal 8_000, calculator.net_wealth
    assert_equal 8_000, account.balance
  end

  test "only the part still held is left out" do
    savings(-20 => 12_000, -10 => 7_000, -5 => 9_000)
    pay_early(10_000, on: @today - 20)

    calculator = Zakat::Calculator.new(@user.reload)
    assert_equal 7_000, calculator.excluded_amount
    assert_equal 2_000, calculator.net_wealth
  end

  test "money still held stays out, and a payment after the year leaves nothing out" do
    savings(-20 => 10_000)
    cycle = pay_early(10_000, on: @today - 20)
    assert_equal 0, Zakat::Calculator.new(@user.reload).net_wealth

    cycle.update!(ends_on: @today - 25)
    assert_equal 10_000, Zakat::Calculator.new(@user.reload).net_wealth
  end

  private
    # A cash account with daily balances, given as { first day offset => balance }.
    def savings(steps)
      account = @user.family.accounts.create!(name: "Savings", balance: steps.values.last, cash_balance: steps.values.last,
                                              currency: @user.family.currency, accountable: Depository.new, owner: @user)
      (steps.keys.first..-1).each do |offset|
        amount = steps.select { |from, _| offset >= from }.values.last
        account.balances.create!(date: @today + offset, balance: amount, cash_balance: amount, currency: account.currency,
                                 start_cash_balance: amount, start_non_cash_balance: 0)
      end
      account
    end

    def pay_early(net, on:)
      @user.zakat_cycles.create!(started_on: on - 100, ends_on: @today + 200, calendar: "hijri", status: "paid",
                                 paid_on: on, paid_net: net, paid_amount: net * 0.025, currency: @user.family.currency, snapshot: {})
    end
end
