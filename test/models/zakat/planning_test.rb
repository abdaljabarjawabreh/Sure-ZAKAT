require "test_helper"

# Payments, herds, dependants, Zakat al-Fitr, the what-if figures, the dates
# ahead and the explanations.
class Zakat::PlanningTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi", nisab_basis: "silver", silver_price_override: "1")
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  # --- Payments -------------------------------------------------------------

  test "a running year keeps its calendar's rate in the forecast, the payment and the what-if" do
    cash(10_000)
    started = Date.current - 30
    year = @user.zakat_cycles.create!(started_on: started, ends_on: Zakat::Hijri.one_year_after(started), calendar: "hijri", status: "active")
    @user.zakat_settings.update_preferences(calendar: "gregorian")
    tracker = Zakat::Tracker.new(@user.reload)
    what_if = scenario(tracker: tracker).result

    assert_equal Zakat::MONEY_RATES.fetch("hijri"), tracker.money_rate
    assert_equal 250, tracker.expected_on(year)
    assert_equal 250, tracker.payable_amount
    assert_equal 250, what_if.zakat_before
    assert_equal 250, what_if.zakat_after
  end

  test "a part payment leaves the year due and the rest closes it" do
    due_year(10_000)
    pay(100, recipient: "Local charity")

    assert_equal 150, tracker.remaining_due
    assert_equal 1, @user.zakat_cycles.where(status: "due").count

    pay(150, recipient: "Food bank")
    year = @user.zakat_cycles.paid.sole
    assert_equal 250, year.paid_amount
    assert_equal [ "Local charity", "Food bank" ], year.snapshot["payments"].pluck("recipient")
    assert_equal 0, tracker.credit
  end

  test "paying more than is due is kept for the next year where the school allows it" do
    due_year(10_000)
    tracker.refresh!
    pay(300)

    assert_equal 250, @user.zakat_cycles.paid.sole.paid_amount
    assert_equal 50, tracker.advance_credit
  end

  test "an advance payment is refused too early or below the nisab" do
    @user.zakat_settings.update_preferences(madhhab: "maliki")
    account = cash(10_000)
    tracker.refresh!
    form = form(amount: 50)
    assert_not form.save
    assert_includes form.errors.full_messages.to_sentence, "30 days"

    @user.zakat_settings.update_preferences(madhhab: "hanafi")
    account.update!(balance: 10)
    form = form(amount: 50)
    assert_not form.save
    assert_includes form.errors.full_messages.to_sentence, "below the nisab"
    assert_empty @user.zakat_payments
  end

  test "instalments add up to the amount and only the first is paid" do
    due_year(10_000)
    assert form(amount: 100, instalments: 3).save

    payments = @user.zakat_payments.order(Arel.sql("COALESCE(paid_on, planned_on)"))
    assert_equal 100, payments.sum(&:amount)
    assert_equal %w[paid planned planned], payments.map(&:status)
    assert_equal Date.current.advance(months: 2), payments.last.planned_on
  end

  test "planned payments do not count until they are given" do
    due_year(10_000)
    assert form(amount: 250, status: "planned", date: Date.current + 5).save
    assert_equal 250, tracker.remaining_due
  end

  test "amounts that cannot be payments are refused" do
    due_year(10_000)
    [ { amount: 0 }, { amount: -5 }, { amount: "1.005" }, { amount: nil }, { amount: 10, instalments: 0 }, { amount: 10, instalments: 25 },
      { amount: 10, date: nil }, { amount: 10, date: Date.current + 1 }, { amount: BigDecimal("0.02"), instalments: 12 } ].each do |attributes|
      assert_not form(**attributes).save, attributes.inspect
    end
    assert_empty @user.zakat_payments
  end

  # --- Animals --------------------------------------------------------------

  test "a herd has its own year from the day it was held" do
    herd("camels", 25, since: Date.current - 100)
    card = herds.sole

    assert_equal Date.current - 100, card.year.started_on
    assert_equal calculator.year_end(Date.current - 100), card.year.ends_on
    assert_equal [ [ "bint_makhad", 1 ] ], card.herd_due
    assert_not card.due?
  end

  test "a complete year is due and giving the animals closes it" do
    herd("sheep", 130, since: Date.current - 400)
    card = herds.sole
    assert card.due?
    assert_equal [ [ "sheep", 2 ] ], card.owed
    assert_equal card.due_years.sole.ends_on, card.year.started_on

    assert give(card.payable_year, { "sheep" => 1 })
    assert_equal [ [ "sheep", 1 ] ], herds.sole.owed
    assert_nil give(card.payable_year, { "sheep" => 2 }), "more than is left"
    assert give(card.payable_year, { "sheep" => 1 })
    assert_not herds.sole.due?
    assert_equal 2, @user.zakat_kind_payments.count
  end

  test "animals given ahead settle the year when it ends" do
    herd("sheep", 40, since: Date.current - 100)
    year = herds.sole.payable_year
    assert give(year, { "sheep" => 1 })
    assert herds.sole.paid_ahead?

    travel_to year.ends_on + 1 do
      card = herds.sole
      assert_not card.due?
      assert_equal "paid", year.reload.status
      assert_equal year.ends_on, card.year.started_on
    end
  end

  test "a school that limits early payment limits it for animals too" do
    @user.zakat_settings.update_preferences(madhhab: "maliki")
    herd("sheep", 40, since: Date.current - 100)
    assert_empty herds.sole.payable
  end

  test "a herd below its nisab has no year and breaks a running one outside the Hanafi school" do
    account = herd("cows", 29, since: Date.current - 400)
    card = herds.sole
    assert_nil card.year
    assert_empty card.payable

    account.accountable.update!(zakat_quantity: 30, zakat_held_since: Date.current - 10)
    assert herds.sole.year

    account.accountable.update!(zakat_quantity: 20)
    assert herds.sole.year, "a dip does not matter in the Hanafi school"

    @user.zakat_settings.update_preferences(madhhab: "shafii")
    assert_nil herds.sole.year
  end

  test "the value of the animals is given only when that is turned on" do
    herd("sheep", 130, since: Date.current - 400)
    year = herds.sole.payable_year
    herd_tracker = -> { Zakat::HerdTracker.new(@user) }
    @user.zakat_settings.update_preferences(animal_prices: { "sheep" => "150", "dragon" => "9" })
    assert_equal({ "sheep" => 150 }, @user.zakat_settings.animal_prices)
    assert_nil herd_tracker.call.value_of(year.remaining)
    assert_nil give(year, { "sheep" => 1 }, paid_value: 150).paid_value

    @user.zakat_settings.update_preferences(animals_by_value: true)
    assert_equal 150, herd_tracker.call.value_of(year.reload.remaining)
    assert_nil herd_tracker.call.value_of([ [ "hiqqa", 1 ] ]), "no price entered"
    assert_equal 150, give(year, { "sheep" => 1 }, paid_value: 150).paid_value

    @user.zakat_settings.update_preferences(animal_prices: { "sheep" => "" })
    assert_empty @user.zakat_settings.animal_prices
  end

  # --- Family ---------------------------------------------------------------

  test "a dependant's accounts are judged alone and not with the user's" do
    cash(400)
    savings = cash(400)
    wife = dependant("Sara", "spouse")
    assert calculator.nisab_reached?

    wife.assign_accounts([ savings.id ])
    assert_equal 400, Zakat::Calculator.new(@user.reload).net_wealth
    assert_equal 400, Zakat::Calculator.new(wife.reload).net_wealth
    assert_not calculator.nisab_reached?, "two people are never added up to one nisab"
  end

  test "a child owes nothing in the Hanafi school and does in the others" do
    child = dependant("Omar", "child", minor: true)
    child.assign_accounts([ cash(10_000).id ])

    assert child.exempt?
    assert people.list.last.exempt

    @user.zakat_settings.update_preferences(madhhab: "shafii")
    Zakat::Refresh.call(User.find(@user.id))
    child = ZakatDependant.find(child.id)
    assert_not child.exempt?
    assert_equal 250, Zakat::People.new(User.find(@user.id), tracker: Zakat::Tracker.new(User.find(@user.id))).total_expected
  end

  test "only accounts the user owns can be given to a dependant" do
    other = users(:family_member)
    theirs = @family.accounts.create!(name: "Theirs", balance: 5, currency: @family.currency, accountable: Depository.new, owner: other)
    flock = herd("sheep", 40)
    child = dependant("Omar", "child")
    child.assign_accounts([ theirs.id, flock.id ])
    assert_empty child.accounts
  end

  test "another member's Zakat shows only once they share it" do
    member = users(:family_member)
    member.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi")
    assert_equal 1, people.list.size

    member.zakat_settings.update_preferences(shared_with_family: true)
    assert_equal %w[self member], people.list.map(&:relation)
  end

  test "removing a dependant gives the accounts back" do
    account = cash(400)
    child = dependant("Omar", "child")
    child.assign_accounts([ account.id ])
    child.destroy!
    assert_equal 400, Zakat::Calculator.new(User.find(@user.id)).net_wealth
  end

  # --- Zakat al-Fitr --------------------------------------------------------

  test "the amount of Zakat al-Fitr follows the school and the staple" do
    dependant("Omar", "child")
    dependant("Elsewhere", "other", pays_fitr: false)

    @user.zakat_settings.update_preferences(fitr_staple: "wheat", fitr_price_per_kg: "2")
    assert_equal BigDecimal("3.25"), fitr.total_kilos
    assert_equal BigDecimal("3.25"), fitr.value_each

    @user.zakat_settings.update_preferences(fitr_staple: "dates")
    assert_equal BigDecimal("3.25"), fitr.kilos_each

    @user.zakat_settings.update_preferences(madhhab: "shafii")
    assert_equal 3, fitr.kilos_each
    assert_nil fitr.value_each, "food only outside the Hanafi school"
  end

  test "Zakat al-Fitr is paid once for each person and can be undone" do
    child = dependant("Omar", "child")
    assert_equal 1, fitr.pay!(child.id)
    assert_equal [ "self" ], fitr.unpaid.map(&:key)
    assert_equal 1, fitr.pay!
    assert_equal 0, fitr.pay!
    undo = Zakat::Payments::Reversal.new(@user.zakat_fitr_payments.find_by!(person_key: child.id))
    assert undo.call(choice: "keep", token: undo.token)
    assert_equal [ child.id ], fitr.unpaid.map(&:key)
  end

  test "the Ramadan shown moves on a month after Eid" do
    eid = fitr.eid_on
    assert_equal fitr.hijri_year, fitr(today: eid + 30).hijri_year
    assert_equal fitr.hijri_year + 1, fitr(today: eid + 31).hijri_year
  end

  # --- What if --------------------------------------------------------------

  test "spending lowers the Zakat expected and changes nothing" do
    cash(10_000)
    tracker.refresh!
    result = scenario(spend: "2000").result

    assert_equal 250, result.zakat_before
    assert_equal 200, result.zakat_after
    assert_equal :continues, result.outcome
    assert_equal 10_000, Zakat::Calculator.new(@user).net_wealth
  end

  test "the year after an unpaid one goes on, less what is still owed" do
    due_year(10_000)
    tracker.refresh!
    result = scenario(spend: "1000").result

    assert_equal :continues, result.outcome
    assert_equal BigDecimal("243.75"), result.zakat_before
    assert_equal BigDecimal("218.75"), result.zakat_after
  end

  test "falling below the nisab breaks the year or not by school" do
    cash(10_000)
    tracker.refresh!
    assert_equal :below_at_end, scenario(spend: "9900").result.outcome
    assert_equal :breaks, scenario(spend: "10000").result.outcome

    @user.zakat_settings.update_preferences(madhhab: "shafii")
    tracker.refresh!
    result = scenario(spend: "9900").result
    assert_equal :breaks, result.outcome
    assert_equal 0, result.zakat_after
    assert_nil result.ends_on
  end

  test "receiving enough starts a year today" do
    cash(100)
    result = scenario(receive: "1000").result
    assert_equal :starts, result.outcome
    assert_equal calculator.year_end(Date.current), result.ends_on
  end

  test "selling something kept for use adds its price to the money" do
    cash(1_000)
    car = @family.accounts.create!(name: "Car", balance: 5_000, currency: @family.currency, owner: @user, accountable: Vehicle.new(zakat_purpose: "personal"))
    tracker.refresh!

    assert_equal 6_000, scenario(sell: car.id).result.wealth_after
    assert_equal 5_000, scenario(sell: car.id, price: "4000").result.wealth_after
  end

  test "odd input is taken as nothing" do
    cash(1_000)
    result = scenario(spend: "abc", receive: "-5", sell: "nope", price: "x").result
    assert_equal 1_000, result.wealth_after
  end

  # --- Dates ----------------------------------------------------------------

  test "the dates ahead cover money, animals, planned payments and Eid" do
    cash(10_000)
    herd("sheep", 40, since: Date.current - 100)
    tracker.refresh!
    herds
    form(amount: 50, status: "planned", date: Date.current + 3).save

    assert_equal %i[animals fitr money payment], schedule.events.map(&:kind).sort
    assert_equal schedule.events.map(&:date).sort, schedule.events.map(&:date)
  end

  test "the calendar file has an alert 30 and 7 days before and no amounts" do
    form(amount: 777, status: "planned", date: Date.current + 40, recipient: "A, B; C").save
    ical = schedule.to_ical

    assert ical.start_with?("BEGIN:VCALENDAR\r\n")
    assert_includes ical, "TRIGGER:-P30D"
    assert_includes ical, "TRIGGER:-P7D"
    assert_includes ical, 'A\, B\; C'
    # Only what a person reads: the random ids may contain any digits.
    assert_no_match(/^(SUMMARY|DESCRIPTION):.*777/, ical)
    assert ical.split("\r\n").all? { |line| line.bytesize <= 75 }
  end

  test "each reminder is sent once, 30 and then 7 days before" do
    # Midday UTC is the same date in every family time zone; near midnight the
    # test's date and the family's could differ by a day.
    travel_to Time.utc(2026, 6, 10, 12)
    @user.zakat_settings.update_preferences(reminders: true)
    form(amount: 50, status: "planned", date: Date.current + 31).save
    assert_emails_sent 0
    travel 1.day
    assert_emails_sent 1
    assert_emails_sent 0
    travel 23.days
    assert_emails_sent 1
    assert_emails_sent 0
  end

  test "no reminders once they are turned off" do
    @user.zakat_settings.update_preferences(reminders: false)
    form(amount: 50, status: "planned", date: Date.current + 5).save
    assert_emails_sent 0
  end

  test "reminders are off until turned on, also for an old preference" do
    @user.update!(preferences: @user.preferences.merge("zakat_reminders" => true))
    assert_not @user.zakat_settings.reminders_enabled?
    form(amount: 50, status: "planned", date: Date.current + 5).save
    assert_emails_sent 0
  end

  test "the reminder job does nothing without a mail server" do
    @user.zakat_settings.update_preferences(reminders: true)
    form(amount: 50, status: "planned", date: Date.current + 5).save
    ActionMailer::Base.stubs(:delivery_method).returns(:smtp)
    ActionMailer::Base.stubs(:smtp_settings).returns({ address: nil })
    assert_emails_sent 0
  end

  # --- Explanations ---------------------------------------------------------

  test "every line has a rule, a source and the wording of every school" do
    [ "hanafi", "maliki", "shafii", "hanbali", nil ].each do |madhhab|
      @user.zakat_settings.update_preferences(madhhab: madhhab)
      Zakat::Explanation::TOPICS.each_key do |key|
        why = Zakat::Explanation.new(@user, key)
        texts = [ why.title, why.rule, why.school_rule, *why.sources.map(&:first) ].compact
        assert texts.none? { |text| text.start_with?("Translation missing") }, "#{key} #{madhhab}"
        assert_equal why.topic.schools, why.school_rule.present?
      end
    end
  end

  test "a line shows its amount and what it is made of" do
    cash(1_000)
    cash(500)
    why = Zakat::Explanation.new(@user, "cash")
    assert_equal 1_500, why.amount
    assert_equal 2, why.items.size
    assert_equal BigDecimal("37.5"), why.zakat_share
    assert_not Zakat::Explanation.new(@user, "nope").known?
  end

  private
    def calculator = Zakat::Calculator.new(@user)

    def tracker = Zakat::Tracker.new(@user)

    def people = Zakat::People.new(@user, tracker: tracker)

    def fitr(**options) = Zakat::Fitr.new(@user, **options)

    def schedule = Zakat::Schedule.new(@user)

    def scenario(**options) = Zakat::Scenario.new(@user, **options)

    def herds
      herd_tracker = Zakat::HerdTracker.new(@user)
      herd_tracker.refresh!
      herd_tracker.cards
    end

    def give(year, animals, **options) = Zakat::HerdTracker.new(@user).give!(year.id, animals, **options)

    def form(**attributes)
      Zakat::Payments::Form.new({ account_id: "cash", amount: 10, date: Date.current }.merge(attributes)).tap do |form|
        form.holder = @user
        form.tracker = tracker
      end
    end

    def pay(amount, **attributes)
      payment = form(amount: amount, **attributes)
      assert payment.save, payment.errors.full_messages.to_sentence
    end

    def cash(amount)
      @family.accounts.create!(name: "Cash", balance: amount, currency: @family.currency, accountable: Depository.new, owner: @user)
    end

    def herd(category, count, since: nil)
      @family.accounts.create!(name: "Herd", balance: 0, currency: @family.currency, owner: @user,
                               accountable: OtherAsset.new(zakat_category: category, zakat_quantity: count, zakat_held_since: since, zakat_grazing_status: "grazing"))
    end

    def dependant(name, relation, **attributes) = @user.zakat_dependants.create!(name: name, relation: relation, **attributes)

    def due_year(net)
      cash(net)
      @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri", status: "due", matured_on: Date.current, matured_net: net)
    end

    def assert_emails_sent(count)
      before = ActionMailer::Base.deliveries.size
      perform_enqueued_jobs { ZakatRemindersJob.perform_now(user_id: @user.id) }
      assert_equal count, ActionMailer::Base.deliveries.size - before
    end
end
