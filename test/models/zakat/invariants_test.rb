require "test_helper"

# Properties that must hold whatever the school, the calendar or the history:
# each test checks one across several cases instead of one worked example.
class Zakat::InvariantsTest < ActiveSupport::TestCase
  SCHOOLS = %w[hanafi maliki shafii hanbali].freeze
  # Wealth by day, counted from @start: below the nisab, then above it for good
  # except for ten days below it, so years start, break, complete and restart.
  WEALTH = [ [ 0, 300 ], [ 20, 10_000 ], [ 200, 400 ], [ 210, 10_000 ] ].freeze
  DAYS = 400
  CHECKPOINTS = [ 100, 205, 300, 380, DAYS ].freeze

  # Converts at fixed rates; a currency without one is left out and reported.
  class FixedRates
    def initialize(currency, rates)
      @currency = currency
      @rates = rates
      @unconverted = Set.new
    end

    def convert(amount, from)
      return amount.to_d if from == @currency
      return amount.to_d * @rates[from] if @rates[from]

      @unconverted << from
      0.to_d
    end

    def unconverted = @unconverted.to_a
    def past_rates(*, **) = []
  end

  setup do
    @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_payments.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi", calendar: "hijri", nisab_basis: "silver", silver_price_override: "1")
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
    @start = Date.current - DAYS
  end

  test "payment conservation: credit used never exceeds what was paid" do
    SCHOOLS.each do |madhhab|
      reset(madhhab)
      cash(10_000)
      @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri", status: "due",
                                 matured_on: Date.current, matured_net: 10_000)
      [ 100, 120, 300 ].each { |amount| record_payment(amount) }
      tracker.refresh!

      @user.zakat_payments.reload.each do |payment|
        assert_operator payment.applied.to_d, :<=, payment.amount.to_d, madhhab
        assert_operator payment.applied.to_d, :>=, 0, madhhab
      end
      paid = @user.zakat_payments.sum(:amount)
      settled = @user.zakat_cycles.paid.sum(:paid_amount)
      assert_operator settled, :<=, paid, madhhab
      assert_equal paid, settled + @user.zakat_payments.sum("amount - applied"), madhhab
    end
  end

  test "assessment consistency: the forecast, the payment and the what-if agree for a running year" do
    %w[hanafi shafii hanbali].each do |madhhab|
      Zakat::CALENDARS.each do |year_calendar|
        Zakat::CALENDARS.each do |chosen|
          reset(madhhab, calendar: year_calendar)
          cash(10_000, days: 30)
          tracker.refresh!
          @user.zakat_settings.update_preferences(calendar: chosen)

          live = Zakat::Tracker.new(@user.reload)
          year = live.open_cycles.sole
          label = "#{madhhab}, #{year_calendar} year, #{chosen} chosen"
          assert_equal year_calendar, year.calendar, label
          assert live.payable?(year), label
          # A running year keeps the rate of the calendar it began on.
          assert_equal (10_000 * Zakat::MONEY_RATES.fetch(year_calendar)).floor(2), live.expected_on(year), label
          assert_equal live.expected_on(year), live.payable_amount, label
          assert_equal live.expected_on(year), Zakat::Scenario.new(@user, tracker: live).result.zakat_before, label
        end
      end
    end
  end

  test "simulation consistency: a what-if with no change reproduces the real figures" do
    SCHOOLS.each do |madhhab|
      reset(madhhab)
      history
      tracker.refresh!
      what_if = Zakat::Scenario.new(@user, tracker: Zakat::Tracker.new(@user.reload)).result

      assert_equal what_if.wealth_before, what_if.wealth_after, madhhab
      assert_equal what_if.zakat_before, what_if.zakat_after, madhhab if what_if.outcome == :continues
    end
  end

  test "replay idempotency: refreshing again changes nothing" do
    SCHOOLS.each do |madhhab|
      reset(madhhab)
      history
      tracker.refresh!
      once = years

      tracker.refresh!
      Zakat::Tracker.new(@user.reload).refresh!
      assert_equal once, years, madhhab
    end
  end

  # A Hanafi payment ahead of the year end is a payment record, not a paid year.
  test "payment immutability: a recalculation never changes a paid year or what was paid" do
    SCHOOLS.each do |madhhab|
      reset(madhhab)
      cash(10_000, days: 360)
      tracker.refresh!
      donate
      paid = @user.zakat_cycles.paid.map { |c| c.attributes.except("updated_at") }
      given = recorded_payments
      assert paid.any? || given.any?, madhhab

      # The whole history changes, and the school too: everything unpaid is judged again.
      Balance.where(account: @family.accounts).update_all(balance: 0, cash_balance: 0)
      @user.zakat_settings.update_preferences(madhhab: (SCHOOLS - [ madhhab ]).first)
      Zakat::Tracker.new(@user.reload).refresh!

      assert_equal paid, @user.zakat_cycles.paid.map { |c| c.reload.attributes.except("updated_at") }, madhhab
      assert_equal given, recorded_payments, madhhab
    end
  end

  test "currency consistency: amounts are added only after conversion" do
    cash(1_000)
    @family.accounts.create!(name: "Abroad", balance: 100, currency: "EUR", accountable: Depository.new, owner: @user)
    ExchangeRate.create!(from_currency: "EUR", to_currency: @family.currency, date: Date.current, rate: 1.5)
    @family.accounts.create!(name: "Unpriced", balance: 500, currency: "KWD", accountable: Depository.new, owner: @user)

    calculator = Zakat::Calculator.new(@user)
    assert_equal 1_150, calculator.net_wealth
    assert_equal [ "KWD" ], calculator.unconverted_currencies

    given = Zakat::Calculator.new(@user, exchange_rates: FixedRates.new(@family.currency, "EUR" => 3))
    assert_equal 1_300, given.net_wealth, "the rates given are the ones used"
    assert_equal [ "KWD" ], given.unconverted_currencies
  end

  test "family isolation: one person's wealth never moves another's figures" do
    cash(10_000)
    person = @user.zakat_dependants.create!(name: "Sara", relation: "spouse")
    theirs = @family.accounts.create!(name: "Sara's savings", balance: 5_000, currency: @family.currency,
                                      accountable: Depository.new, owner: @user, zakat_dependant: person)
    assert_equal 10_000, Zakat::Calculator.new(@user).net_wealth
    assert_equal 5_000, Zakat::Calculator.new(person).net_wealth

    theirs.update!(balance: 1_000_000)
    assert_equal 10_000, Zakat::Calculator.new(@user.reload).net_wealth
    @family.accounts.find_by!(name: "Cash").update!(balance: 1)
    assert_equal 1_000_000, Zakat::Calculator.new(person.reload).net_wealth
  end

  test "historical consistency: working the years out step by step agrees with one full rebuild" do
    SCHOOLS.each do |madhhab|
      reset(madhhab)
      account = history
      track_from(@start, fingerprint: nil)

      CHECKPOINTS.each do |day|
        travel_to(@start + day) do
          account.update_columns(balance: wealth_on(day), cash_balance: wealth_on(day))
          Zakat::Tracker.new(@user.reload).refresh!
        end
      end
      step_by_step = years
      assert step_by_step.size >= 2, madhhab

      @user.zakat_cycles.destroy_all
      track_from(@start, fingerprint: "forces a rebuild")
      Zakat::Tracker.new(@user.reload).refresh!
      assert_equal step_by_step, years, madhhab
    end
  end

  test "the day, the metal prices and the exchange rates can be given to the calculator" do
    cash(10_000)
    prices = Struct.new(:per_gram_value) do
      def per_gram(_metal, _currency) = per_gram_value
      def fetched_at(_metal) = nil
    end
    @user.zakat_settings.update_preferences(silver_price_override: "")

    calculator = Zakat::Calculator.new(@user, today: Date.new(2026, 1, 1), prices: prices.new(2.to_d))
    assert_equal Date.new(2026, 1, 1), calculator.today
    assert_equal 2, calculator.metal_price_per_gram("silver")
    assert_equal 2 * calculator.nisab_grams("silver"), calculator.nisab
  end

  private
    def tracker = Zakat::Tracker.new(@user.reload)

    def reset(madhhab, calendar: "hijri")
      @family.accounts.destroy_all
      @user.zakat_cycles.destroy_all
      @user.zakat_payments.destroy_all
      @user.zakat_settings.update_preferences(madhhab: madhhab, calendar: calendar)
      ZakatProfile.where(user: @user).update_all(evaluated_on: nil, evaluated_at: nil, tracked_from: nil, history_fingerprint: nil)
      @user.reload
    end

    # A cash account worth `amount` today and on each of the last `days` days.
    def cash(amount, days: 0)
      account = @family.accounts.create!(name: "Cash", balance: amount, currency: @family.currency, accountable: Depository.new, owner: @user)
      (0..days).each { |i| balance(account, Date.current - i, amount) } if days.positive?
      account
    end

    # A cash account following WEALTH from @start to today.
    def history
      account = cash(wealth_on(DAYS))
      (0..DAYS).each { |day| balance(account, @start + day, wealth_on(day)) }
      account
    end

    def wealth_on(day) = WEALTH.reverse.find { |from, _| day >= from }.last

    def balance(account, date, amount)
      account.balances.create!(date: date, balance: amount, cash_balance: amount, currency: account.currency,
                               start_cash_balance: amount, start_non_cash_balance: 0)
    end

    def track_from(date, fingerprint:)
      ZakatProfile.where(user: @user).update_all(evaluated_on: date, tracked_from: date, history_fingerprint: fingerprint)
    end

    # What the stored years say, without ids and timestamps.
    def years
      @user.zakat_cycles.reload.order(:started_on, :id).map do |c|
        c.attributes.slice("started_on", "ends_on", "calendar", "status", "matured_on", "matured_net", "lot_net", "paid_amount")
      end
    end

    def record_payment(amount)
      form = Zakat::Payments::Form.new(account_id: "cash", amount: amount, date: Date.current)
      form.holder = @user
      form.tracker = tracker
      form.save
    end

    # What each payment recorded: how much, when, to whom and with which expense.
    def recorded_payments
      @user.zakat_payments.paid.order(:created_at).map { |p| p.attributes.slice("id", "amount", "currency", "paid_on", "recipient", "entry_id") }
    end

    def donate
      live = tracker
      result = Zakat::Payments::Donation.new(user: @user, recipient: "Charity", account_id: Zakat::Payments::Donation::CASH,
                                             review_token: Zakat::Payments::Review.new(@user, live).token).call
      assert result.ok?, result.error.to_s
    end
end
