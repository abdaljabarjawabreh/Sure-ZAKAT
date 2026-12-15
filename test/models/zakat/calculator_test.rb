require "test_helper"

class Zakat::CalculatorTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanbali", nisab_basis: "silver", silver_price_override: "1")
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  test "wealth exactly at the nisab reaches it" do
    cash(595)
    assert_equal 595, calc.nisab
    assert calc.nisab_reached?
    assert_equal BigDecimal("14.87"), calc.money_due
  end

  test "wealth one cent below the nisab does not" do
    cash(BigDecimal("594.99"))
    assert_not calc.nisab_reached?
    assert_equal 0, calc.money_due
  end

  test "a Cash account below zero counts as nothing, a bank account below zero still lowers wealth" do
    cash(10_000)
    @family.accounts.create!(name: "Wallet", balance: -300, currency: @family.currency, accountable: Depository.new(subtype: "cash"), owner: @user)
    assert_equal 10_000, calc.send(:gross_cash)

    @family.accounts.create!(name: "Overdrawn", balance: -300, currency: @family.currency, accountable: Depository.new(subtype: "checking"), owner: @user)
    assert_equal 9_700, Zakat::Calculator.new(@user).send(:gross_cash)
  end

  test "the Gregorian calendar uses its own year and rate" do
    @user.zakat_settings.update_preferences(calendar: "gregorian")
    cash(10_000)
    assert_equal 365, calc.hawl_days
    assert_equal BigDecimal("257.7"), calc.money_due
  end

  test "debts come off the wealth" do
    cash(1_000)
    debt(500)
    assert_equal 500, calc.net_wealth
    assert_not calc.nisab_reached?
  end

  test "debts larger than the wealth leave zero, not a negative" do
    cash(1_000)
    debt(5_000)
    assert_equal 0, calc.net_wealth
    assert_equal 0, calc.money_due
  end

  test "money already paid on is left out until its year ends" do
    cash(10_000)
    cycle = @user.zakat_cycles.create!(started_on: Date.current - 10, ends_on: Date.current + 10, calendar: "hijri",
                                       status: "paid", paid_on: Date.current, paid_net: 4_000)
    assert_equal 6_000, calc.net_wealth

    cycle.update!(ends_on: Date.current)
    assert_equal 10_000, calc.net_wealth
  end

  test "without a metal price there is no nisab and nothing is due" do
    Zakat::MetalPrice.stubs(:per_gram).returns(nil)
    @user.zakat_settings.update_preferences(silver_price_override: "")
    cash(10_000)
    assert_nil calc.nisab
    assert_equal 0, calc.money_due
  end

  test "the Shafi'i school does not take debts off" do
    @user.zakat_settings.update_preferences(madhhab: "shafii")
    cash(1_000)
    debt(500)
    assert_equal 1_000, calc.net_wealth
  end

  test "only accounts the user owns count, not ones shared with them" do
    cash(1_000)
    shared = @family.accounts.create!(name: "Theirs", balance: 50_000, currency: @family.currency, accountable: Depository.new,
                                      owner: users(:family_member))
    shared.account_shares.find_or_create_by!(user: @user) { |share| share.permission = "full_control" }
    assert_equal 1_000, calc.net_wealth
  end

  test "gold and silver savings count in every school" do
    metal("gold", 3_000)
    metal("silver", 700)
    Zakat::MADHHABS.each do |madhhab|
      @user.zakat_settings.update_preferences(madhhab: madhhab)
      assert_equal 3_700, calc.net_wealth, madhhab
    end
  end

  test "worn jewellery counts only in the Hanafi school" do
    metal("jewellery", 3_000)
    { "hanafi" => 3_000, "maliki" => 0, "shafii" => 0, "hanbali" => 0 }.each do |madhhab, expected|
      @user.zakat_settings.update_preferences(madhhab: madhhab)
      assert_equal expected, calc.net_wealth, madhhab
    end
  end

  test "a currency with no exchange rate is reported" do
    cash(1_000)
    @family.accounts.create!(name: "Abroad", balance: 500, currency: "KWD", accountable: Depository.new, owner: @user)
    assert_equal [ "KWD" ], calc.unconverted_currencies
    assert_equal 1_000, calc.net_wealth
  end

  test "Shafi'i does not add gold to silver, the Hanafi school does" do
    combining_setup
    metal("gold", 5_000)
    metal("silver", 1_500)
    { "shafii" => 1_500, "hanafi" => 6_500 }.each do |madhhab, expected|
      @user.zakat_settings.update_preferences(madhhab: madhhab)
      assert_equal expected, calc.net_wealth, madhhab
    end
  end

  test "Maliki and Hanbali add gold and silver as parts of their nisabs" do
    combining_setup
    gold = metal("gold", 4_250)
    metal("silver", 595)
    %w[maliki hanbali].each do |madhhab|
      @user.zakat_settings.update_preferences(madhhab: madhhab)
      assert_equal 4_845, calc.net_wealth, "#{madhhab}: half and half"

      gold.update!(balance: 3_825)
      assert_equal 0, calc.net_wealth, "#{madhhab}: 0.45 and half"
      gold.update!(balance: 4_250)
    end
  end

  test "money helps gold reach the nisab" do
    combining_setup
    metal("gold", 5_000)
    cash(600)
    %w[shafii maliki hanbali].each do |madhhab|
      @user.zakat_settings.update_preferences(madhhab: madhhab)
      assert_equal 5_600, calc.net_wealth, madhhab
    end
  end

  test "half a gold nisab and half a silver nisab are due even when gold sets the nisab" do
    combining_setup
    @user.zakat_settings.update_preferences(nisab_basis: "gold")
    gold = metal("gold", 4_250)
    metal("silver", 595)
    %w[maliki hanbali].each do |madhhab|
      @user.zakat_settings.update_preferences(madhhab: madhhab)
      assert calc.nisab_reached?, madhhab
      assert_equal 4_845, calc.threshold, madhhab
      assert_equal BigDecimal("121.12"), calc.money_due, madhhab

      gold.update!(balance: 3_825)
      assert_not calc.nisab_reached?, "#{madhhab}: 0.45 and half"
      assert_equal 0, calc.money_due, madhhab
      gold.update!(balance: 4_250)
    end
  end

  test "rent and metals count only from the day they were entered" do
    rented = @family.accounts.create!(name: "Flat", balance: 0, currency: @family.currency, owner: @user,
                                      accountable: Vehicle.new(zakat_purpose: "rental", zakat_rental_income: 10_000))
    gold = metal("gold", 5_000)

    assert_equal 15_000, calc.standing_income(Date.current)
    assert_equal 0, calc.standing_income(Date.current - 354)

    rented.update_columns(created_at: 400.days.ago)
    assert_equal 10_000, calc.standing_income(Date.current - 354)
    gold.update_columns(created_at: 400.days.ago)
    assert_equal 15_000, calc.standing_income(Date.current - 354)
  end

  test "deleting an account removes the stock purposes saved for it" do
    account = @family.accounts.create!(name: "Broker", balance: 0, currency: @family.currency, owner: @user,
                                       accountable: Investment.new(zakat_purpose: "long_term"))
    ZakatSecurityPurpose.create!(account: account, security: securities(:aapl), purpose: "trading")

    assert_difference -> { ZakatSecurityPurpose.count }, -1 do
      account.destroy!
    end
  end

  test "a purpose row does not block deleting its security or account at the database" do
    account = @family.accounts.create!(name: "Broker", balance: 0, currency: @family.currency, owner: @user,
                                       accountable: Investment.new(zakat_purpose: "long_term"))
    ZakatSecurityPurpose.create!(account: account, security: securities(:aapl), purpose: "trading")

    assert_nothing_raised { Account.where(id: account.id).delete_all }
    assert_equal 0, ZakatSecurityPurpose.where(account_id: account.id).count
  end

  test "trading stock counts at its full value" do
    stock(10_000, purpose: "trading")
    assert_equal 10_000, calc.total_wealth
    assert_equal 250, calc.money_due
  end

  test "dividends already in a cash balance are not counted twice" do
    cash(1_000)
    account = stock(5_000, purpose: "long_term", dividends: 1_000, outside: false)
    assert_equal 1_000, calc.total_wealth
    assert_match "already in your cash balance", calc.line_items(:long_term_stocks).sole.name

    account.accountable.update!(zakat_dividends_outside: true)
    assert_equal 2_000, calc.total_wealth
  end

  test "long-term stock owes Zakat on the dividends paid, not on its value" do
    stock(100_000, purpose: "long_term", dividends: 1_000)
    assert_equal 1_000, calc.total_wealth
    assert_equal 25, calc.money_due
  end

  test "long-term stock whose company pays Zakat counts for nothing" do
    stock(10_000, purpose: "long_term", dividends: 400, company_pays: true)
    assert_equal 0, calc.total_wealth
    assert_empty calc.needs_scholar
  end

  test "long-term stock with no dividends given is listed, not counted" do
    stock(10_000, purpose: "long_term")
    assert_equal 0, calc.total_wealth
    notice = calc.needs_scholar.sole
    assert_equal "stock_share", notice.reason
    assert_equal 10_000, notice.amount
  end

  test "long-term stock with no dividends paid counts for nothing and is not listed" do
    stock(10_000, purpose: "long_term", dividends: 0)
    assert_equal 0, calc.total_wealth
    assert_empty calc.needs_scholar
  end

  test "a holding's own answers override the account's, and short-term holdings count in full" do
    account = @family.accounts.create!(name: "Broker", balance: 0, currency: @family.currency, owner: @user,
                                       accountable: Investment.new(zakat_purpose: "long_term", zakat_dividends: 100, zakat_dividends_outside: true))
    account.holdings.create!(security: securities(:aapl), date: Date.current, qty: 10, price: 1_000, amount: 10_000, currency: @family.currency)
    account.holdings.create!(security: securities(:msft), date: Date.current, qty: 10, price: 500, amount: 5_000, currency: @family.currency)
    ZakatSecurityPurpose.create!(account: account, security: securities(:aapl), purpose: "long_term", dividends_amount: 300, dividends_outside: true)
    ZakatSecurityPurpose.create!(account: account, security: securities(:msft), purpose: "trading")

    assert_equal 5_000, calc.wealth_lines.find { |l| l.key == :trading_stocks }.amount
    assert_equal 300, calc.wealth_lines.find { |l| l.key == :long_term_stocks }.amount
    assert_equal 5_300, calc.total_wealth
  end

  test "dividends count only from the day the stock was entered" do
    stock(10_000, purpose: "long_term", dividends: 400)
    assert_equal 400, calc.standing_income(Date.current)
    assert_equal 0, calc.standing_income(Date.current - 100)
  end

  test "two harvests of the same weight on different dates both owe" do
    farm = @family.accounts.create!(name: "Wheat", balance: 0, currency: @family.currency, owner: @user,
                                    accountable: OtherAsset.new(zakat_category: "crops", zakat_quantity: 1_000, zakat_irrigation: "rain", zakat_harvested_on: Date.current - 200))
    first = Zakat::Payments::Crop.call(@user, farm.id)

    farm.accountable.update!(zakat_harvested_on: Date.current)
    second = Zakat::Payments::Crop.call(@user, farm.id)

    assert_equal [ Date.current - 200, Date.current ], [ first.harvested_on, second.harvested_on ]
    assert_equal [ 100, 100 ], [ first.kilos, second.kilos ]
  end

  test "paying a crop is kept per harvest" do
    farm = @family.accounts.create!(name: "Wheat", balance: 0, currency: @family.currency, owner: @user,
                                    accountable: OtherAsset.new(zakat_category: "crops", zakat_quantity: 1_000, zakat_irrigation: "rain", zakat_harvested_on: Date.current))
    payment = Zakat::Payments::Crop.call(@user, farm.id)

    assert_equal 100, payment.kilos
    assert_equal farm.id, payment.account_id
    assert calc.harvests.sole.paid?

    travel 800.days do
      assert calc.harvests.sole.paid?, "a harvest owes Zakat once only"
    end
    farm.accountable.update!(zakat_irrigation: "paid")
    assert calc.harvests.sole.paid?, "the same harvest"

    farm.accountable.update!(zakat_quantity: 1_100)
    assert calc.harvests.sole.paid?, "a corrected weight is the same harvest"

    farm.accountable.update!(zakat_harvested_on: Date.current - 1)
    assert calc.harvests.sole.owed?
    farm.destroy!
    assert_nil payment.reload.account_id, "the record outlives the account"
  end

  test "herds of one kind in several accounts are judged together" do
    2.times do |i|
      @family.accounts.create!(name: "Flock #{i}", balance: 0, currency: @family.currency, owner: @user,
                               accountable: OtherAsset.new(zakat_category: "sheep", zakat_grazing_status: "grazing", zakat_quantity: 25))
    end
    herd = calc.herds.sole
    assert_equal 50, herd.count
    assert_equal [ [ "sheep", 1 ] ], herd.due
  end

  private
    # Gold nisab 8,500 and silver nisab 1,190.
    def combining_setup
      @user.zakat_settings.update_preferences(nisab_basis: "lowest", gold_price_override: "100", silver_price_override: "2")
    end

    def metal(category, amount)
      @family.accounts.create!(name: category, balance: amount, currency: @family.currency,
                               accountable: OtherAsset.new(zakat_category: category), owner: @user)
    end

    def calc = Zakat::Calculator.new(@user.reload)

    # An investment account entered as a single balance.
    def stock(amount, purpose:, dividends: nil, company_pays: false, outside: true)
      @family.accounts.create!(name: "Stock", balance: amount, currency: @family.currency, owner: @user,
                               accountable: Investment.new(zakat_purpose: purpose, zakat_dividends: dividends, zakat_company_pays: company_pays, zakat_dividends_outside: outside))
    end

    def cash(amount)
      @family.accounts.create!(name: "Cash", balance: amount, currency: @family.currency, accountable: Depository.new, owner: @user)
    end

    def debt(amount)
      @family.accounts.create!(name: "Debt", balance: amount, currency: @family.currency, accountable: OtherLiability.new, owner: @user)
    end
end
