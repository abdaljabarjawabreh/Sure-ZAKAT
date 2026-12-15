require "test_helper"

# One test per vector in section 9 of the rules file, named by number
# (1 to 26 are v3's, the rest were added up to v5). Only the four madhhab profiles exist; the vectors' authority
# profiles (ZATCA, Egypt) are not checked.
class Zakat::RulesVectorsTest < ActiveSupport::TestCase
  SCHOOLS = %w[hanafi maliki shafii hanbali].freeze

  setup do
    @user = users(:family_admin)
    @family = @user.family
    reset
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  test "vector 01: debt as large as the cash" do
    expect_money(hanafi: 0, hanbali: 0, shafii: 1500, maliki: 0) { cash(60_000); debt(50_000) }
  end

  test "vector 02: smaller debt" do
    expect_money(hanafi: 750, hanbali: 750, shafii: 1500) { cash(60_000); debt(30_000) }
  end

  test "vector 03: dip during the hawl" do
    { "hanafi" => 750, "maliki" => 0, "shafii" => 0, "hanbali" => 0 }.each do |school, due|
      tracker = year_of(school, -360 => 30_000, -200 => 5_000, -180 => 30_000)

      assert_equal due, tracker.due_amount.to_d, school
    end
  end

  test "vector 04: salary during the hawl" do
    SCHOOLS.each do |school|
      tracker = year_of(school, -360 => 30_000, -180 => 40_000)

      assert_equal school == "hanafi" ? 1000 : 750, tracker.due_amount, school
      assert_equal 250, tracker.expected_amount, school unless school == "hanafi"
    end
  end

  test "vector 05: 21k gold savings" do
    expect_money(SCHOOLS.to_h { |s| [ s, "218.75" ] }) do
      prefs(nisab_basis: "gold", gold_price_override: "100")
      metal("gold", grams: 100, karat: 21)
    end
  end

  test "vector 06: worn jewelry" do
    expect_money(hanafi: 300, maliki: 0, shafii: 0, hanbali: 0) do
      prefs(nisab_basis: "gold", gold_price_override: "100")
      metal("jewellery", balance: 12_000)
    end
  end

  # The ward is a dependant marked as under age; its money is judged alone.
  test "vector 07: a ward's money" do
    SCHOOLS.each do |school|
      reset
      prefs(madhhab: school)
      ward = @user.zakat_dependants.create!(name: "Ward", relation: "child", minor: true)
      ward.assign_accounts([ cash(30_000).id ])

      assert_equal(school == "hanafi", ward.reload.exempt?, school)
      assert_equal 750, Zakat::Calculator.new(ward).money_due, school unless ward.exempt?
    end
  end

  test "vector 08: combining gold and silver" do
    expect_money(hanafi: 140, maliki: 140, shafii: 0, hanbali: 140) do
      prefs(nisab_basis: "lowest", gold_price_override: "100", silver_price_override: "2")
      metal("gold", grams: 50, karat: 24)
      metal("silver", grams: 300)
    end
  end

  test "vector 09: debt owed by a solvent debtor" do
    assert_equal [ :yearly, 10_000 ], owed("shafii", "solvent_acknowledged").then { |r| [ r.treatment.mode, r.amount ] }
    { "maliki" => 250, "hanafi" => 750, "hanbali" => 750 }.each do |school, due|
      assert_equal due, owed(school, "solvent_acknowledged").collection_due, school
    end
  end

  test "vector 10: debtor insolvent or denying" do
    { "hanafi" => 750, "shafii" => 750, "hanbali" => 750, "maliki" => 250 }.each do |school, due|
      assert_equal due, owed(school, "insolvent_acknowledged").collection_due, school
    end
    assert_equal 0, owed("hanafi", "denied_no_proof").collection_due
    assert_equal 250, owed("maliki", "denied_no_proof").collection_due
  end

  test "vector 11: trade goods and cash completing the nisab" do
    prefs(madhhab: "hanbali", silver_price_override: (200.0 / 595).to_s)
    cash(70)
    account(150, Property.new(zakat_purpose: "for_sale"))

    assert_equal BigDecimal("5.5"), calculator.money_due
  end

  test "vector 12: speculation fund" do
    prefs(madhhab: "hanbali", silver_price_override: "1")
    account(2_000, Investment.new(zakat_purpose: "trading"))

    assert_equal 50, calculator.money_due
  end

  # Only the locked half: receiving it as a lump sum is not modelled here.
  test "vector 13: pension that cannot be withdrawn" do
    prefs(madhhab: "hanbali")
    account(80_000, Investment.new(subtype: "pension"))

    assert_equal 0, calculator.money_due
  end

  # The time limits only; prepaying two years in one go is not supported.
  test "vector 14: early payment" do
    assert Zakat::Rules.for("hanbali").early_payment_allowed?(700)
    assert Zakat::Rules.for("shafii").early_payment_allowed?(354)
    assert_not Zakat::Rules.for("shafii").early_payment_allowed?(700)
    assert_not Zakat::Rules.for("maliki").early_payment_allowed?(200)
  end

  test "vector 15: Hanafi debt collected in parts" do
    skip "Not modelled: a Hanafi debt is counted when collected in full, not in blocks of the nisab"
  end

  test "vector 16: Maliki combining by parts" do
    expect_money(maliki: "63.75", hanbali: "63.75") do
      prefs(nisab_basis: "lowest", gold_price_override: "46", silver_price_override: "2")
      metal("gold", grams: 42.5, karat: 24)
      metal("silver", grams: 297.5)
    end
    expect_money(maliki: 0, hanbali: 0) do
      prefs(nisab_basis: "lowest", gold_price_override: "100", silver_price_override: "2")
      metal("gold", grams: 38.25, karat: 24)
      metal("silver", grams: 297.5)
    end
  end

  test "vector 17: Maliki offset against goods" do
    { 30_000 => 1000, 50_000 => 1500 }.each do |worth, due|
      reset
      prefs(madhhab: "maliki")
      cash(60_000)
      debt(50_000)
      land = account(worth, Property.new(subtype: "plot", zakat_purpose: "personal"))
      land.entries.create!(name: "Bought", date: Date.current - 400, amount: worth, currency: land.currency,
                           entryable: Valuation.new(kind: "opening_anchor"))

      assert_equal due, calculator.money_due, "land worth #{worth}"
    end
  end

  test "vector 18: died without paying" do
    skip "Not modelled: the app does not handle an estate"
  end

  test "vector 19: money lost after the hawl" do
    skip "Not modelled: a due year cannot be marked as lost"
  end

  test "vector 20: interest" do
    prefs(madhhab: "hanbali")
    savings = cash(105_000)
    savings.entries.create!(name: "Interest payment", date: Date.current - 10, amount: -5_000,
                            currency: savings.currency, entryable: Transaction.new)

    assert_equal 2500, calculator.money_due

    prefs(include_interest: true)
    assert_equal 2625, calculator.money_due
  end

  test "vector 21: mortgage instalments" do
    expect_money(hanafi: 1125, hanbali: 1125, shafii: 1500) do
      cash(60_000)
      account(415_000, Loan.new(interest_rate: 0, term_months: 332, rate_type: "fixed", initial_balance: 415_000))
    end
  end

  test "vector 22: acquired money" do
    SCHOOLS.each do |school|
      tracker = year_of(school, -360 => 100_000, -180 => 130_000)

      assert_equal school == "hanafi" ? 3250 : 2500, tracker.due_amount, school
      assert_equal 750, tracker.expected_amount, school unless school == "hanafi"
    end
  end

  test "vector 23: foreign currency" do
    prefs(madhhab: "hanbali", silver_price_override: "1")
    ExchangeRate.where(from_currency: "EUR", to_currency: @family.currency, date: Date.current).delete_all
    ExchangeRate.create!(from_currency: "EUR", to_currency: @family.currency, date: Date.current, rate: 4)
    account(500, Depository.new, currency: "EUR")

    assert_equal 50, calculator.money_due
  end

  test "vector 24: joint account" do
    skip "Not modelled: a shared account counts wholly for its owner, with no shares"
  end

  test "vector 25: Zakat al-Fitr, family of 4" do
    3.times { |i| @user.zakat_dependants.create!(name: "Child #{i}", relation: "child") }
    { [ "shafii", "wheat" ] => 12, [ "hanafi", "wheat" ] => BigDecimal("6.5"), [ "hanafi", "dates" ] => 13 }.each do |(school, staple), kilos|
      prefs(madhhab: school, family_enabled: true, fitr_staple: staple)
      assert_equal kilos, Zakat::Fitr.new(@user.reload).total_kilos, "#{school} #{staple}"
    end
  end

  test "vector 26: recipient check" do
    skip "Not modelled: the recipient is free text and is not checked"
  end

  test "the home and newly bought land are not set against a Maliki debt" do
    prefs(madhhab: "maliki")
    cash(60_000)
    debt(50_000)
    [ [ "single_family_home", 400 ], [ nil, 400 ], [ "plot", 30 ] ].each do |subtype, days|
      owned = account(50_000, Property.new(subtype: subtype, zakat_purpose: "personal"))
      owned.entries.create!(name: "Bought", date: Date.current - days, amount: 50_000, currency: owned.currency,
                            entryable: Valuation.new(kind: "opening_anchor"))
    end

    assert_equal 0, calculator.money_due
  end

  test "interest is recognised in Arabic and as a whole word only" do
    prefs(madhhab: "hanbali")
    savings = cash(100_000)
    [ "فوائد بنكية", "Interest payment", "ربا", "مرابحة", "Disinterested Ltd", "رباط" ].each do |name|
      savings.entries.create!(name: name, date: Date.current - 10, amount: -100,
                              currency: savings.currency, entryable: Transaction.new)
    end

    assert_equal [ "Interest payment", "ربا", "فوائد بنكية" ].sort, calculator.interest_entries.map(&:name).sort
    assert_equal 300, calculator.interest_total
  end

  # Animals kept for trade are entered as goods for sale.
  test "vector 27: livestock for trade" do
    prefs(madhhab: "shafii")
    cash(30_000)
    account(100_000, Property.new(zakat_purpose: "for_sale"))

    assert_equal 3_250, calculator.money_due
  end

  test "vector 35: camels" do
    assert_dues "camels", 25 => { "bint_makhad" => 1 }, 24 => { "sheep" => 4 }, 130 => { "hiqqa" => 1, "bint_labun" => 2 }
    assert_equal [ { "hiqqa" => 4 }, { "bint_labun" => 5 } ], Zakat::Rules.for("shafii").livestock_options("camels", 200).map(&:to_h)
  end

  test "vector 36: cattle" do
    assert_dues "cows", 35 => { "tabi" => 1 }, 29 => {}, 100 => { "tabi" => 2, "musinna" => 1 }
  end

  test "vector 37: sheep" do
    assert_dues "sheep", 39 => {}, 40 => { "sheep" => 1 }, 121 => { "sheep" => 2 }, 400 => { "sheep" => 4 }, 450 => { "sheep" => 4 }
  end

  test "vector 38: mixed watering" do
    assert_equal 75, Zakat::Rules.for("shafii").crop_due_kg(1_000, "mixed")
  end

  private
    def assert_dues(category, expected)
      expected.each do |count, due|
        assert_equal due, Zakat::Rules.for("shafii").livestock_due(category, count).to_h, "#{count} #{category}"
      end
    end

    # The vectors' nisab of 20,000: silver at 33 a gram, gold far above it.
    def reset
      @family.accounts.destroy_all
      @user.zakat_cycles.destroy_all
      @user.reload.update!(preferences: {})
      prefs(enabled: true, nisab_basis: "silver", silver_price_override: "33", gold_price_override: "100000")
    end

    def prefs(changes) = @user.reload.zakat_settings.update_preferences(changes)

    def calculator = Zakat::Calculator.new(@user.reload)

    def account(balance, type, currency: @family.currency)
      @family.accounts.create!(name: "Vector #{SecureRandom.hex(4)}", balance: balance, currency: currency,
                               cash_balance: type.is_a?(Depository) ? balance : 0, accountable: type, owner: @user)
    end

    def cash(amount) = account(amount, Depository.new)

    def debt(amount) = account(amount, OtherLiability.new)

    def metal(category, grams: nil, karat: nil, balance: 0)
      account(balance, OtherAsset.new(zakat_category: category, zakat_quantity: grams, zakat_karat: karat))
    end

    def owed(school, status)
      reset
      prefs(madhhab: school)
      account(10_000, OtherAsset.new(zakat_category: "money_owed", zakat_debtor_status: status,
                                     zakat_debt_origin: "loan", zakat_debt_since: Date.current - 3 * 354 - 5))
      calculator.receivables.first
    end

    def expect_money(expected)
      expected.each do |school, due|
        reset
        yield
        prefs(madhhab: school.to_s)

        assert_equal BigDecimal(due.to_s), calculator.money_due, school.to_s
      end
    end

    # A year of daily balances, given as { first day offset => balance }.
    def year_of(school, steps)
      reset
      prefs(madhhab: school)
      savings = cash(steps.values.last)
      @user.zakat_tracking.update_evaluated_on(Date.current - 360)
      (-360..-1).each do |offset|
        amount = steps.select { |from, _| offset >= from }.values.last
        savings.balances.create!(date: Date.current + offset, balance: amount, cash_balance: amount, currency: savings.currency,
                                 start_cash_balance: amount, start_non_cash_balance: 0)
      end
      Zakat::Tracker.new(@user.reload).tap(&:refresh!)
    end
end
