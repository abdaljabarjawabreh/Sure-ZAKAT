require "test_helper"

# The payments, animals, family, Zakat al-Fitr, what-if, why and calendar
# requests of the Zakat page.
class ZakatPlanningControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.update_zakat_preferences(enabled: true, madhhab: "hanafi", nisab_basis: "silver", silver_price_override: "1")
    @cash = account("Cash", 10_000, Depository.new)
    @user.update_zakat_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  test "every tab renders with everything in use" do
    account("Flock", 0, OtherAsset.new(zakat_category: "sheep", zakat_grazing_status: "grazing", zakat_quantity: 40, zakat_held_since: Date.current - 400))
    @user.zakat_dependants.create!(name: "Omar", relation: "child", minor: true)
    @user.zakat_dependants.create!(name: "Sara", relation: "spouse")
    @user.zakat_payments.create!(status: "planned", amount: 5, currency: "USD", planned_on: Date.current + 3, recipient: "Charity")
    Zakat::Fitr.new(@user).pay!("self")

    ZakatController::TABS.each do |tab|
      get zakat_path(tab: tab)
      assert_response :success
    end
    assert_select "[data-testid=zakat-herd-sheep]"
    assert_select "[data-testid=zakat-fitr]"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "nothing here works while Zakat is off" do
    @user.update_zakat_preferences(enabled: false)
    [ why_zakat_path(item: "cash"), calendar_zakat_path, new_zakat_payment_path, new_zakat_dependant_path ].each do |path|
      get path
      assert_redirected_to settings_preferences_path
    end
  end

  test "explains a line and refuses an unknown one" do
    get zakat_path
    Zakat::Explanation::TOPICS.each_key do |key|
      get why_zakat_path(item: key)
      assert_response :success, key
      assert_no_match(/translation[ _]missing/i, response.body)
    end

    owed = account("Loan to a friend", 900, OtherAsset.new(zakat_category: "money_owed", zakat_debtor_status: "solvent_acknowledged", zakat_debt_origin: "loan"))
    get why_zakat_path(item: "money_owed", account_id: owed.id)
    assert_match "Loan to a friend", response.body

    get why_zakat_path(item: "nope")
    assert_response :not_found
  end

  test "downloads the calendar" do
    get calendar_zakat_path
    assert_response :success
    assert_equal "text/calendar", response.media_type
    assert_includes response.body, "BEGIN:VEVENT"
  end

  test "works out a what-if without saving it" do
    get zakat_path
    get scenario_zakat_path, params: { scenario: { spend: "2000" } }, headers: { "Turbo-Frame" => "zakat_scenario" }
    assert_response :success
    assert_match "$200.00", response.body
    assert_equal 10_000, @cash.reload.balance

    get scenario_zakat_path, params: { scenario: "x" }
    assert_response :success
  end

  test "records, plans, pays and removes payments" do
    get new_zakat_payment_path
    assert_response :success

    post zakat_payments_path, params: { zakat_payment: { amount: "90", status: "planned", date: Date.current + 1, instalments: "3", recipient: "Charity" } }
    assert_redirected_to zakat_path(tab: "payments")
    assert_equal 3, @user.zakat_payments.planned.count

    payment = @user.zakat_payments.planned.order(:planned_on).first
    get zakat_path(tab: "payments")
    assert_select "a[href=?]", record_zakat_path(kind: "instalment", key: payment.id), text: "Record payment"
    get record_zakat_path(kind: "instalment", key: payment.id)
    assert_response :success

    assert_no_difference "Entry.count" do
      post pay_zakat_payment_path(payment), params: { recipient: "Charity" }
    end
    assert_equal "planned", payment.reload.status, "nothing is recorded without saying where it was paid from"

    assert_difference "Entry.where(entryable_type: 'Transaction').count", 1 do
      post pay_zakat_payment_path(payment), params: { recipient: "Charity", account_id: Zakat::PaymentExpense::CASH }
    end
    assert payment.reload.paid?
    expense = Entry.order(:created_at).last
    assert_equal 30, expense.amount
    assert_equal true, expense.entryable.extra[Zakat::PAYMENT_MARKER]

    delete zakat_payment_path(payment)
    assert_equal 2, @user.zakat_payments.count

    post zakat_payments_path, params: { zakat_payment: { amount: "-1", status: "paid", date: Date.current } }
    assert_response :unprocessable_entity
  end

  test "a payment already counted stays" do
    payment = @user.zakat_payments.create!(status: "paid", amount: 5, applied: 5, currency: "USD", paid_on: Date.current)
    delete zakat_payment_path(payment)
    assert flash[:alert].present?
    assert ZakatPayment.exists?(payment.id)
  end

  test "gives animals in parts" do
    account("Flock", 0, OtherAsset.new(zakat_category: "sheep", zakat_grazing_status: "grazing", zakat_quantity: 130, zakat_held_since: Date.current - 400))
    get zakat_path
    year = @user.zakat_herd_years.find_by!(status: "due")

    get new_zakat_herd_payment_path(year_id: year.id)
    assert_response :success
    assert_select "input[name='animals[sheep]'][value='2']"

    post zakat_herd_payments_path, params: { year_id: year.id, animals: { sheep: 1 }, recipient: "Village" }
    assert_redirected_to zakat_path(tab: "animals")
    assert_equal "due", year.reload.status

    post zakat_herd_payments_path, params: { year_id: year.id, animals: { sheep: 5 } }
    assert flash[:alert].present?

    post zakat_herd_payments_path, params: { year_id: year.id, animals: { sheep: 1 } }
    assert_equal "paid", year.reload.status
  end

  test "gives the value of the animals in money" do
    account("Flock", 0, OtherAsset.new(zakat_category: "sheep", zakat_grazing_status: "grazing", zakat_quantity: 130, zakat_held_since: Date.current - 400))
    patch zakat_path(tab: "animals"), params: { zakat: { animals_by_value: "1", animal_prices: { sheep: "150" } } }
    assert_redirected_to zakat_path(tab: "animals")

    get zakat_path(tab: "animals")
    assert_match "or $300.00 in money", response.body
    year = @user.zakat_herd_years.find_by!(status: "due")
    get new_zakat_herd_payment_path(year_id: year.id)
    assert_select "select[name=give_as]"

    post zakat_herd_payments_path, params: { year_id: year.id, animals: { sheep: 2 }, give_as: "value", prices: { sheep: "" } }
    assert_equal "Enter a price for each animal to give its value in money.", flash[:alert]

    post zakat_herd_payments_path, params: { year_id: year.id, animals: { sheep: 2 }, give_as: "value", prices: { sheep: "160" } }
    assert_equal 320, @user.zakat_kind_payments.sole.paid_value
    assert_equal "paid", year.reload.status

    patch zakat_path(tab: "animals"), params: { zakat: { animal_prices: { sheep: "1,5" } } }
    assert flash[:alert].present?
    assert_equal 150, @user.reload.zakat_animal_prices["sheep"]
  end

  test "the Pay Zakat button opens its dialog" do
    get zakat_path
    assert_select "a[data-turbo-frame=modal][href=?]", donation_zakat_path
    get donation_zakat_path
    assert_response :success
  end

  test "adds, edits and removes a person" do
    get new_zakat_dependant_path
    assert_response :success

    post zakat_dependants_path, params: { zakat_dependant: { name: "Sara", relation: "spouse", minor: "0", pays_fitr: "1", account_ids: [ @cash.id ] } }
    person = @user.zakat_dependants.sole
    assert_equal person, @cash.reload.zakat_dependant

    get edit_zakat_dependant_path(person)
    assert_response :success
    assert_select "input[type=checkbox][checked][value='#{@cash.id}']"

    get zakat_path(tab: "family")
    assert_select "a[href=?]", record_zakat_path(kind: "dependant", key: person.id), text: "Record payment"
    get record_zakat_path(kind: "dependant", key: person.id)
    assert_response :success
    post pay_zakat_dependant_path(person), params: { recipient: "Charity" }
    assert_empty person.zakat_cycles.paid, "nothing is recorded without saying where it was paid from"

    assert_difference "Entry.where(entryable_type: 'Transaction').count", 1 do
      post pay_zakat_dependant_path(person), params: { recipient: "Charity", account_id: Zakat::PaymentExpense::CASH }
    end
    assert_equal 250, person.zakat_cycles.paid.sole.paid_amount
    assert_empty @user.zakat_cycles.paid

    patch zakat_dependant_path(person), params: { zakat_dependant: { name: "" } }
    assert_response :unprocessable_entity

    delete zakat_dependant_path(person)
    assert ZakatDependant.exists?(person.id), "a person with records is kept"
    assert_equal person.id, @cash.reload.zakat_dependant_id

    post zakat_dependants_path, params: { zakat_dependant: { name: "New", relation: "child" } }
    delete zakat_dependant_path(@user.zakat_dependants.find_by!(name: "New"))
    assert_not ZakatDependant.exists?(name: "New")
  end

  test "records Zakat al-Fitr, with its expense when paid by value, and undoes it" do
    @user.zakat_dependants.create!(name: "Omar", relation: "child")
    get record_zakat_path(kind: "fitr", key: "all")
    assert_response :success
    assert_select "body", /kg/

    assert_no_difference "Entry.count" do
      post zakat_fitr_payments_path
    end
    assert_equal 2, @user.zakat_fitr_payments.count
    delete zakat_fitr_payment_path("self")
    assert_equal 1, @user.zakat_fitr_payments.count
  end

  test "someone else's records are out of reach" do
    other = users(:family_member)
    person = other.zakat_dependants.create!(name: "Theirs", relation: "child")
    payment = other.zakat_payments.create!(status: "planned", amount: 5, currency: "USD", planned_on: Date.current)
    year = other.zakat_herd_years.create!(category: "sheep", status: "due", started_on: Date.current - 354, ends_on: Date.current, anchor_on: Date.current - 354, due: { "sheep" => 1 })

    [ -> { get edit_zakat_dependant_path(person) }, -> { delete zakat_dependant_path(person) }, -> { post pay_zakat_dependant_path(person) },
      -> { post pay_zakat_payment_path(payment) }, -> { delete zakat_payment_path(payment) },
      -> { post zakat_herd_payments_path, params: { year_id: year.id, animals: { sheep: 1 } } } ].each do |request|
      request.call
      assert_response :not_found
    end
    assert_equal "due", year.reload.status

    get record_zakat_path(kind: "dependant", key: person.id)
    assert_redirected_to zakat_path
    get record_zakat_path(kind: "instalment", key: payment.id)
    assert_redirected_to zakat_path
  end

  test "saves the reminder, sharing and Zakat al-Fitr choices" do
    patch zakat_path(tab: "family"), params: { zakat: { reminders: "0", shared_with_family: "1", fitr_staple: "dates", fitr_price_per_kg: "3.5" } }
    assert_redirected_to zakat_path(tab: "family")
    @user.reload
    assert_not @user.zakat_reminders_enabled?
    assert @user.zakat_shared_with_family?
    assert_equal "dates", @user.zakat_fitr_staple
    assert_equal BigDecimal("3.5"), @user.zakat_fitr_price_per_kg
  end

  test "the second form of 200 camels can be chosen and given" do
    year = @user.zakat_herd_years.create!(category: "camels", status: "due", animal_count: 200, started_on: Date.current - 354,
                                          ends_on: Date.current, anchor_on: Date.current - 354, due: { "hiqqa" => 4 })
    @family.accounts.create!(name: "Camels", balance: 0, currency: @family.currency, owner: @user,
                             accountable: OtherAsset.new(zakat_category: "camels", zakat_grazing_status: "grazing", zakat_quantity: 200, zakat_held_since: Date.current - 354))

    get new_zakat_herd_payment_path(year_id: year.id)
    assert_select "input[type=radio][name=form]", 2

    post zakat_herd_payments_path, params: { year_id: year.id, form: "1", animals: { hiqqa: 4, bint_labun: 5 } }
    assert_equal({ "bint_labun" => 5 }, @user.zakat_kind_payments.sole.due)
    assert_equal "paid", year.reload.status
    assert_equal({ "bint_labun" => 5 }, year.due)
  end

  private
    def account(name, balance, accountable)
      @family.accounts.create!(name: name, balance: balance, currency: @family.currency, accountable: accountable, owner: @user)
    end
end
