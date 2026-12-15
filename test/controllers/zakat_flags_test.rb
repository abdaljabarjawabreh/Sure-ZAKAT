require "test_helper"

# One test per experimental flag: off hides and leaves out, on brings back.
class ZakatFlagsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi", nisab_basis: "silver", silver_price_override: "1")
  end

  test "every flag is off until turned on" do
    Zakat::FLAGS.each { |flag| assert_not @user.zakat_settings.flag_enabled?(flag), flag }
  end

  test "family" do
    @user.zakat_dependants.create!(name: "Kid", relation: "child")
    toggled(:family) do |on|
      assert_equal on, Zakat::Schedule.new(@user.reload).events.any? { |e| e.kind == :fitr }
      assert_tab "family", on
      get new_zakat_dependant_path
      assert_response on ? :success : :not_found
      get why_zakat_path(item: "fitr")
      assert_response on ? :success : :not_found
    end
  end

  test "livestock" do
    asset(zakat_category: "sheep", zakat_grazing_status: "grazing", zakat_quantity: 40)
    toggled(:livestock) do |on|
      assert_equal on ? 1 : 0, Zakat::Calculator.new(@user.reload).herds.size
      assert_tab "animals", on
      get why_zakat_path(item: "livestock")
      assert_response on ? :success : :not_found
    end
    assert_equal 1, @user.zakat_herd_years.where(status: "active").count, "kept while off"
  end

  test "crops" do
    asset(zakat_category: "crops", zakat_quantity: 1_000, zakat_irrigation: "rain", zakat_harvested_on: Date.current)
    toggled(:crops) do |on|
      assert_equal on ? 1 : 0, Zakat::Calculator.new(@user.reload).harvests.size
      get why_zakat_path(item: "crops")
      assert_response on ? :success : :not_found
    end
  end

  test "planning" do
    toggled(:planning) do |on|
      assert_tab "payments", on
      assert_tab "scenario", on
      get new_zakat_payment_path
      assert_response on ? :success : :not_found
      get calendar_zakat_path
      assert_response on ? :success : :not_found
    end
  end

  test "assistant" do
    toggled(:assistant) do |on|
      names = Assistant.function_classes(@user.reload).map(&:name)
      assert_equal on, names.include?("search_zakat_rules")
    end
  end

  test "reminders" do
    toggled(:reminders) { |on| assert_equal on, @user.reload.zakat_settings.reminders_enabled? }
  end

  test "a person with records is archived, not removed" do
    @user.zakat_settings.update_preferences(family_enabled: true)
    person = @user.zakat_dependants.create!(name: "Kid", relation: "child")
    person.zakat_payments.create!(status: "paid", amount: 5, currency: @family.currency, paid_on: Date.current)

    delete zakat_dependant_path(person)
    assert ZakatDependant.exists?(person.id)
    assert_equal 1, person.zakat_payments.count

    post archive_zakat_dependant_path(person)
    assert person.reload.archived?
    assert_empty @user.zakat_dependants.by_name
    assert_equal 1, person.zakat_payments.count
  end

  test "planning requests are refused while planning is switched off" do
    get zakat_path
    planned = @user.zakat_payments.create!(status: "planned", amount: 5, currency: @family.currency, planned_on: Date.current)

    assert_no_difference [ "ZakatPayment.paid.count", "ZakatFitrPayment.count" ] do
      post pay_zakat_payment_path(planned)
      assert_response :not_found
      post zakat_payments_path, params: { zakat_payment: { amount: 10, status: "paid", date: Date.current } }
      assert_response :not_found
    end
  end

  private
    def toggled(flag)
      [ false, true, false, true ].each do |on|
        patch settings_preferences_path, params: { user: { "zakat_#{flag}_enabled" => on ? "1" : "0" } }
        yield on
      end
      patch settings_preferences_path, params: { user: { "zakat_#{flag}_enabled" => "0" } }
    end

    def assert_tab(tab, on)
      get zakat_path
      assert_response :success
      assert_select "[data-testid=zakat-tabs] button[data-id=?]", tab, count: on ? 1 : 0
    end

    def asset(attrs)
      @family.accounts.create!(name: "Asset", balance: 0, currency: @family.currency, owner: @user, accountable: OtherAsset.new(attrs))
    end
end
