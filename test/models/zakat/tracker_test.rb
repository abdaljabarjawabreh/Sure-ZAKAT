require "test_helper"

class Zakat::TrackerTest < ActiveSupport::TestCase
  # Just enough of Zakat::Calculator for the tracker.
  class FakeCalculator
    def today = Date.current
    def unconverted_currencies = []

    attr_reader :rules, :nisab, :hawl_days, :calendar, :money_rate, :currency

    def initialize(madhhab)
      @rules = Zakat::Rules.for(madhhab)
      @nisab = 1000.to_d
      @hawl_days = 10
      @calendar = "hijri"
      @money_rate = BigDecimal("0.025")
      @currency = "USD"
    end

    def year_end(date) = date + 10
    def round_down(amount) = amount.to_d.floor(2)
    def convert(amount, _currency) = amount.to_d
    def threshold = nisab
    def on_prices_of(_date) = yield
    def nisab_reached? = true
    attr_writer :net_wealth
    def net_wealth = @net_wealth || 4000.to_d
    def total_wealth = 4000.to_d
    def debts = 0.to_d
    def wealth_lines = []
    def exclusions = []
    def herds = []
    def harvests = []

    attr_writer :accounts
    def accounts = @accounts || []
  end

  # Net wealth per day, as the wealth history would report it. Cash follows
  # the wealth unless told otherwise; trade goods are none unless told.
  class FakeHistory
    def initialize(by_date, default, cash_by_date: {}, trade_by_date: {})
      @by_date = by_date
      @default = default
      @cash_by_date = cash_by_date
      @trade_by_date = trade_by_date
    end

    def raw_net(date) = @by_date.fetch(date, @default)
    def recorded?(_date) = true
    def cash(date) = @cash_by_date.fetch(date) { raw_net(date) }
    def trade(date) = @trade_by_date.fetch(date, 0.to_d)
  end

  setup do
    @user = users(:family_admin)
    @user.zakat_cycles.destroy_all
    @today = Date.current
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  def replay(madhhab)
    Zakat::Hawl::Replay.new(Zakat::Tracker.new(@user, calculator: FakeCalculator.new(madhhab)))
  end

  def year(start_offset, status)
    @user.zakat_cycles.create!(started_on: @today + start_offset, ends_on: @today + start_offset + 10, calendar: "hijri", status: status)
  end

  def track(madhhab, wealth_by_offset, default: 0, trade: {})
    @user.zakat_settings.update_preferences(enabled: true, madhhab: madhhab)
    @user.zakat_tracking.update_evaluated_on(@today - 20)
    by_date = wealth_by_offset.transform_keys { |offset| @today + offset }
    trade_by_date = trade.transform_keys { |offset| @today + offset }.transform_values(&:to_d)
    Zakat::WealthHistory.stubs(:new).returns(FakeHistory.new(by_date, default.to_d, trade_by_date: trade_by_date))
    @calculator = FakeCalculator.new(madhhab)
    Zakat::Tracker.new(@user.reload, calculator: @calculator).refresh!
    @user.zakat_cycles.order(:started_on)
  end

  # Works the years out on the day `offset` from today, with the wealth the
  # history holds on each day (`by_offset`, cash following it), and yields the
  # tracker of that day.
  def on_day(madhhab, offset, by_offset)
    @user.zakat_settings.update_preferences(enabled: true, madhhab: madhhab)
    by_date = by_offset.transform_keys { |o| @today + o }.transform_values(&:to_d)
    Zakat::WealthHistory.stubs(:new).returns(FakeHistory.new(by_date, 0.to_d))
    travel_to(@today + offset) do
      calculator = FakeCalculator.new(madhhab)
      calculator.net_wealth = by_date.fetch(@today + offset, 0.to_d)
      tracker = Zakat::Tracker.new(@user.reload, calculator: calculator)
      tracker.refresh!
      yield tracker
    end
  end

  # $10,000 from day -12 (its year ends on day -2), then $20,000 more from day -6.
  def grows_after_paying = (-12..-7).to_h { |o| [ o, 10_000 ] }.merge((-6..6).to_h { |o| [ o, 30_000 ] })

  def holds_ten_thousand = (-12..6).to_h { |o| [ o, 10_000 ] }

  def paid_ahead(amount) = @user.zakat_payments.create!(status: "paid", amount: amount, currency: "USD", paid_on: @today - 8)

  test "the year starts the day wealth reaches the nisab" do
    cycles = track("maliki", (-5..0).to_h { |o| [ o, 1500 ] })

    assert_equal 1, cycles.size
    assert_equal @today - 5, cycles.first.started_on
    assert_equal @today + 5, cycles.first.ends_on
    assert_equal "active", cycles.first.status
  end

  test "below the nisab resets the year for non-Hanafi schools and a new one starts later" do
    wealth = { -15 => 5000, -14 => 5000, -13 => 5000, -12 => 0, -11 => 0, -3 => 2000, -2 => 2000, -1 => 2000, 0 => 2000 }
    cycles = track("maliki", wealth)

    assert_equal %w[broken active], cycles.map(&:status)
    assert_equal @today - 3, cycles.last.started_on
  end

  test "Hanafi keeps the year running through a dip and it falls due at the end if above the nisab" do
    wealth = (-15..-11).to_h { |o| [ o, 5000 ] }.merge((-10..-6).to_h { |o| [ o, 100 ] }).merge(-5 => 3000)
    cycles = track("hanafi", wealth, default: 100)

    assert_equal %w[due active], cycles.map(&:status)
    assert_equal cycles.first.ends_on, cycles.last.started_on
    assert_equal 3000, cycles.first.matured_net
  end

  test "Hanafi year lapses when it ends below the nisab" do
    wealth = (-15..-6).to_h { |o| [ o, 5000 ] }
    cycles = track("hanafi", wealth, default: 100)

    assert_equal %w[lapsed], cycles.map(&:status)
  end

  test "paying early records the payment and leaves the money out until the year would have ended" do
    track("maliki", (-5..0).to_h { |o| [ o, 4000 ] })

    paid = Zakat::Tracker.new(@user.reload, calculator: @calculator).pay!

    assert paid.paid?
    assert_equal 100, paid.paid_amount
    assert_equal 4000, paid.paid_net
    assert paid.excluding?(@today)
    assert_not paid.excluding?(paid.ends_on)
  end

  test "Hanafi loses the year only when all the wealth is gone" do
    wealth = (-15..-12).to_h { |o| [ o, 5000 ] }.merge(-11 => 0)
    cycles = track("hanafi", wealth, default: 0)

    assert_equal %w[broken], cycles.map(&:status)
  end

  test "Hanafi joins money received into the one year" do
    cycles = track("hanafi", (-8..-4).to_h { |o| [ o, 3000 ] }.merge((-3..0).to_h { |o| [ o, 5000 ] }))

    assert_equal 1, cycles.size
    assert_equal @today - 8, cycles.first.started_on
  end

  test "the other schools give money received its own year" do
    %w[maliki shafii hanbali].each do |madhhab|
      @user.zakat_cycles.destroy_all
      cycles = track(madhhab, (-8..-4).to_h { |o| [ o, 3000 ] }.merge((-3..0).to_h { |o| [ o, 5000 ] }))

      assert_equal 2, cycles.size, madhhab
      assert_equal [ 3000, 2000 ], cycles.map { |c| c.lot_net.to_i }, madhhab
      assert_equal [ @today - 8, @today - 3 ], cycles.map(&:started_on), madhhab
    end
  end

  test "spending takes from the newest receipt first" do
    wealth = (-8..-4).to_h { |o| [ o, 3000 ] }.merge((-3..-2).to_h { |o| [ o, 5000 ] }).merge((-1..0).to_h { |o| [ o, 4000 ] })
    cycles = track("maliki", wealth)

    assert_equal [ 3000, 1000 ], cycles.map { |c| c.lot_net.to_i }
  end

  test "Maliki and Shafi'i judge trade goods at the year end, so a dip does not break the year" do
    wealth = (-8..-5).to_h { |o| [ o, 5000 ] }.merge((-4..0).to_h { |o| [ o, 100 ] })
    trade = (-8..0).to_h { |o| [ o, o < -4 ? 5000 : 100 ] }

    assert_equal %w[active], track("maliki", wealth, trade: trade).map(&:status)
    @user.zakat_cycles.destroy_all
    assert_equal %w[broken], track("hanbali", wealth, trade: trade).map(&:status)
  end

  test "a lot falls due at the end of its year if the nisab still holds" do
    cycles = track("maliki", (-12..0).to_h { |o| [ o, 5000 ] })

    assert_equal "due", cycles.first.status
    assert_equal 5000, cycles.first.matured_net
  end

  test "Maliki allows early payment only in the last month" do
    rules = Zakat::Rules.for("maliki")

    assert rules.early_payment_allowed?(30)
    assert_not rules.early_payment_allowed?(31)
    assert Zakat::Rules.for("hanafi").early_payment_allowed?(1000)
    assert Zakat::Rules.for("hanbali").early_payment_allowed?(354)
  end

  test "only completed years are due; running ones are expected" do
    cycles = track("maliki", (-12..-4).to_h { |o| [ o, 3000 ] }.merge((-3..0).to_h { |o| [ o, 5000 ] }))
    tracker = Zakat::Tracker.new(@user, calculator: @calculator)

    assert_equal %w[due active active], cycles.map(&:status), "the third is the first money's next year"
    assert_equal 75, tracker.due_amount
    assert_equal 50, tracker.expected_amount
    assert_equal 125, tracker.payable_amount, "the running lot may be paid early"
  end

  test "nothing is due while every year is still running" do
    track("maliki", (-5..0).to_h { |o| [ o, 3000 ] })
    tracker = Zakat::Tracker.new(@user, calculator: @calculator)

    assert_equal 0, tracker.due_amount
    assert_equal 75, tracker.expected_amount
    assert_equal 75, tracker.payable_amount, "early payment is within the last month"
  end

  test "a payment whose year moved closes the nearest year of the same kind, and support is told" do
    older = year(-60, "due")
    nearer = year(-27, "due")
    paid = ZakatCycle.new(user: @user, started_on: @today - 30, ends_on: @today - 20, paid_on: @today - 5, calendar: "hijri", status: "paid")

    assert_difference -> { DebugLogEntry.where(source: "Zakat::Hawl::Replay#close_paid").count }, 1 do
      left = replay("hanafi").send(:close_paid, [ older, nearer ], [ paid ])
      assert_equal [ older ], left
    end
    assert_not ZakatCycle.exists?(nearer.id)
  end

  test "an early payment whose year moved closes a running year, not a due one" do
    due = year(-31, "due")
    running = year(-35, "active")
    paid = ZakatCycle.new(user: @user, started_on: @today - 30, ends_on: @today + 5, paid_on: @today - 2, calendar: "hijri", status: "paid")

    left = replay("hanafi").send(:close_paid, [ due, running ], [ paid ])

    assert_equal [ due ], left
  end

  test "a payment closes the year with its start date without telling support" do
    other = year(-40, "due")
    same = year(-30, "due")
    paid = ZakatCycle.new(user: @user, started_on: @today - 30, ends_on: @today - 20, paid_on: @today - 5, calendar: "hijri", status: "paid")

    assert_no_difference -> { DebugLogEntry.count } do
      assert_equal [ other ], replay("hanafi").send(:close_paid, [ other, same ], [ paid ])
    end
  end

  test "a running year is expected at the rate of the calendar it began on" do
    calculator = FakeCalculator.new("hanafi")
    calculator.instance_variable_set(:@money_rate, Zakat::MONEY_RATES.fetch("gregorian"))
    hijri_year = @user.zakat_cycles.create!(started_on: @today - 5, ends_on: @today + 5, calendar: "hijri", status: "active")

    expected = Zakat::Tracker.new(@user, calculator: calculator).expected_on(hijri_year)

    assert_equal (4000 * Zakat::MONEY_RATES.fetch("hijri")).floor(2), expected
  end

  test "editing a past day works the unpaid years out again" do
    account = accounts(:depository)
    row = account.balances.create!(date: @today - 8, balance: 5000, cash_balance: 5000, currency: "USD")
    track("hanafi", (-12..0).to_h { |o| [ o, 5000 ] })
    @calculator.accounts = [ account ]
    tracker = Zakat::Tracker.new(@user.reload, calculator: @calculator)
    @user.zakat_tracking.update_tracking(evaluated_on: @today - 20, tracked_from: @today - 12, fingerprint: nil)
    @user.zakat_cycles.destroy_all
    tracker.refresh!

    # Nothing changed: the same years stay.
    ids = @user.zakat_cycles.ids
    tracker.refresh!
    assert_equal ids.sort, @user.zakat_cycles.ids.sort

    # The wealth turns out to have arrived only five days ago.
    row.update!(balance: 0, cash_balance: 0)
    wealth = (-5..0).to_h { |o| [ @today + o, 5000.to_d ] }
    Zakat::WealthHistory.stubs(:new).returns(FakeHistory.new(wealth, 0.to_d))
    tracker.refresh!

    assert_equal [ [ @today - 5, "active" ] ], @user.zakat_cycles.map { |c| [ c.started_on, c.status ] }
  end

  test "a year found again when the past is worked out again keeps its id" do
    account = accounts(:depository)
    row = account.balances.create!(date: @today - 8, balance: 5000, cash_balance: 5000, currency: "USD")
    track("hanafi", (-12..0).to_h { |o| [ o, 5000 ] })
    @calculator.accounts = [ account ]
    tracker = Zakat::Tracker.new(@user.reload, calculator: @calculator)
    tracker.refresh!
    before = @user.zakat_cycles.order(:started_on).pluck(:id, :started_on, :status)
    assert before.any?

    # A change after the year began: the same year, recalculated.
    row.update!(balance: 6000, cash_balance: 6000)
    wealth = (-12..0).to_h { |o| [ @today + o, (o == -8 ? 6000 : 5000).to_d ] }
    Zakat::WealthHistory.stubs(:new).returns(FakeHistory.new(wealth, 0.to_d))
    Zakat::Hawl::Replay.any_instance.expects(:drop_unused_cycles).once.returns(nil)
    tracker.refresh!

    assert_equal before, @user.zakat_cycles.order(:started_on).pluck(:id, :started_on, :status), "worked out again, in place"
  end

  test "working the past out again keeps payments and does not ask for them twice" do
    account = accounts(:depository)
    row = account.balances.create!(date: @today - 8, balance: 5000, cash_balance: 5000, currency: "USD")
    track("hanafi", (-12..0).to_h { |o| [ o, 5000 ] })
    @calculator.accounts = [ account ]
    tracker = Zakat::Tracker.new(@user.reload, calculator: @calculator)
    tracker.refresh!
    paid = tracker.pay!
    before = @user.zakat_cycles.order(:started_on, :status).map { |c| [ c.started_on, c.status ] }

    row.update!(balance: 5001)
    tracker.refresh!

    assert_equal before, @user.zakat_cycles.order(:started_on, :status).map { |c| [ c.started_on, c.status ] }
    assert_equal 1, @user.zakat_cycles.paid.where(id: paid.id).count
    assert_equal 0, tracker.due_amount.to_d
  end

  test "a year paid in a time zone already on the next day is not asked for again" do
    account = accounts(:depository)
    row = account.balances.create!(date: @today - 8, balance: 5000, cash_balance: 5000, currency: "USD")
    track("hanafi", (-12..0).to_h { |o| [ o, 5000 ] })
    @calculator.accounts = [ account ]
    tracker = Zakat::Tracker.new(@user.reload, calculator: @calculator)
    tracker.refresh!
    tracker.pay!.update!(paid_on: @today + 1)

    row.update!(balance: 5001)
    tracker.refresh!

    assert_equal 0, tracker.due_amount.to_d
    assert_equal 1, @user.zakat_cycles.paid.count
  end

  test "changing a choice works the unpaid years out again, changing the calendar does not" do
    wealth = (-12..0).to_h { |o| [ o, o < -5 ? 100 : 5000 ] }.merge((-12..-9).to_h { |o| [ o, 5000 ] })
    track("hanafi", wealth)
    @user.zakat_tracking.update_tracking(evaluated_on: @today - 20, tracked_from: @today - 12, fingerprint: nil)
    @user.zakat_cycles.destroy_all
    Zakat::Tracker.new(@user, calculator: @calculator).refresh!
    assert_equal [ @today - 12, @today - 2 ], @user.zakat_cycles.order(:started_on).map(&:started_on), "a dip does not break a Hanafi year"

    @user.zakat_settings.update_preferences(calendar: "gregorian")
    ids = @user.zakat_cycles.ids
    Zakat::Tracker.new(@user, calculator: @calculator).refresh!
    assert_equal ids, @user.zakat_cycles.ids

    @user.zakat_settings.update_preferences(madhhab: "hanbali")
    Zakat::Tracker.new(@user, calculator: FakeCalculator.new("hanbali")).refresh!
    assert_equal [ @today - 5 ], @user.zakat_cycles.open.map(&:started_on), "the dip breaks it for the others"
  end

  test "unpaid years add up, each taking off what is still owed where debts count" do
    { "hanafi" => [ 250, BigDecimal("243.75") ], "shafii" => [ 250, 250 ] }.each do |madhhab, amounts|
      @user.zakat_cycles.destroy_all
      @user.update!(preferences: {})
      track(madhhab, (-20..0).to_h { |o| [ o, 10_000 ] })
      tracker = Zakat::Tracker.new(@user.reload, calculator: @calculator)
      due = tracker.open_cycles.select(&:due?)

      assert_equal [ @today - 20, @today - 10 ], due.map(&:started_on), madhhab
      assert_equal amounts, due.map { |c| tracker.amount_due(c) }, madhhab
      assert_equal amounts.sum, tracker.due_amount, madhhab
      assert_equal amounts.sum, tracker.payable_amount, "the running year is not offered early"
    end
  end

  test "paying late keeps the next year on its own date and cannot be clicked twice" do
    track("hanafi", (-15..0).to_h { |o| [ o, 10_000 ] })
    tracker = Zakat::Tracker.new(@user.reload, calculator: @calculator)
    tracker.pay!

    assert_equal [ @today - 5 ], tracker.open_cycles.map(&:started_on)
    assert_nil tracker.pay!
  end

  test "a withdrawal on the day the year ends lowers what the year is paid on" do
    %w[maliki shafii hanbali].each do |madhhab|
      @user.zakat_cycles.destroy_all
      cycles = track(madhhab, (-10..-1).to_h { |o| [ o, 4000 ] }.merge(0 => 2000))

      assert_equal %w[due active], cycles.map(&:status), madhhab
      assert_equal 2000, cycles.first.matured_net, madhhab
      assert_equal 2000, cycles.last.lot_net, madhhab
    end
  end

  test "an unpaid Hanafi year does not hide the one after it" do
    cycles = track("hanafi", (-25..0).to_h { |o| [ o, 5000 ] })

    assert_equal %w[due due active], cycles.map(&:status)
    assert_equal [ @today - 20, @today - 10, @today ], cycles.map(&:started_on)
  end

  test "spending takes from later receipts even after older money starts a new year" do
    wealth = (-14..-8).to_h { |o| [ o, 3000 ] }.merge((-7..-1).to_h { |o| [ o, 5000 ] }).merge(0 => 4000)
    track("shafii", wealth)

    running = @user.zakat_cycles.where(status: "active").order(:started_on).map { |c| [ c.started_on, c.lot_net.to_i ] }
    assert_equal [ [ @today - 7, 1000 ], [ @today - 4, 3000 ] ], running
  end

  # The three cases of paying early, as the rules file reads (sections 4 and 7):
  # the Hanafi school joins money received into the open year and an early
  # payment does not close it; the others give every receipt its own year.

  test "Hanafi: paying the whole year early, with no money after it, settles the year at its end" do
    @user.zakat_tracking.update_evaluated_on(@today - 20)
    on_day("hanafi", -8, holds_ten_thousand) do |tracker|
      tracker.pay!(recipient: "Committee")
      assert_equal %w[active], @user.zakat_cycles.pluck(:status), "paying early does not close the year"
      assert_equal 250, tracker.credit
    end

    on_day("hanafi", 0, holds_ten_thousand) do |tracker|
      assert_equal %w[paid active], @user.zakat_cycles.order(:started_on).pluck(:status)
      assert_equal 0, tracker.remaining_due
      assert_equal 0, tracker.credit
      assert_empty tracker.calculator.exclusions, "nothing is left out of the next year"
    end
  end

  test "Hanafi: part paid early, then money received, owes the rest on the year end" do
    @user.zakat_tracking.update_evaluated_on(@today - 20)
    paid_ahead(200)

    on_day("hanafi", 0, grows_after_paying) do |tracker|
      year = @user.zakat_cycles.order(:started_on).first
      assert_equal "due", year.status
      assert_equal 30_000, year.matured_net
      assert_equal 550, tracker.remaining_due
    end
  end

  test "Hanafi: the whole year paid early, then money received, still owes on the year end" do
    @user.zakat_tracking.update_evaluated_on(@today - 20)
    on_day("hanafi", -8, grows_after_paying) { |tracker| tracker.pay!(recipient: "Committee") }

    on_day("hanafi", 0, grows_after_paying) do |tracker|
      year = @user.zakat_cycles.order(:started_on).first
      assert_equal "due", year.status
      assert_equal 30_000, year.matured_net
      assert_equal 750, tracker.due_amount
      assert_equal 500, tracker.remaining_due
    end
  end

  test "Hanafi: paying more early than the year comes to leaves the rest for the next year" do
    @user.zakat_tracking.update_evaluated_on(@today - 20)
    paid_ahead(300)

    on_day("hanafi", 0, holds_ten_thousand) do |tracker|
      assert_equal %w[paid active], @user.zakat_cycles.order(:started_on).pluck(:status)
      assert_equal 50, tracker.advance_credit
    end
  end

  %w[maliki shafii hanbali].each do |madhhab|
    test "#{madhhab}: money received after paying early has its own year" do
      @user.zakat_tracking.update_evaluated_on(@today - 20)
      on_day(madhhab, -8, grows_after_paying) do |tracker|
        tracker.pay!(recipient: "Committee")
        assert_equal %w[paid], @user.zakat_cycles.pluck(:status)
      end

      on_day(madhhab, 0, grows_after_paying) do |tracker|
        running = @user.zakat_cycles.where(status: "active").order(:started_on).map { |c| [ (c.started_on - @today).to_i, c.lot_net.to_i ] }
        assert_equal [ [ -6, 20_000 ], [ -2, 10_000 ] ], running, "the money paid on keeps its own date"
        assert_equal 0, tracker.remaining_due
      end

      on_day(madhhab, 5, grows_after_paying) do |tracker|
        assert_equal 500, tracker.remaining_due, "the money received falls due on its own date"
        assert_equal "active", @user.zakat_cycles.find_by(started_on: @today - 2).status
      end
    end

    test "#{madhhab}: part paid early, then money received, owes the rest of the first year only" do
      @user.zakat_tracking.update_evaluated_on(@today - 20)
      paid_ahead(200)

      on_day(madhhab, 0, grows_after_paying) do |tracker|
        assert_equal 50, tracker.remaining_due
        running = @user.zakat_cycles.where(status: "active").order(:started_on).map { |c| [ (c.started_on - @today).to_i, c.lot_net.to_i ] }
        assert_equal [ [ -6, 20_000 ], [ -2, 10_000 ] ], running
      end
    end
  end
end
