require "test_helper"

# The payments, animals, family, Zakat al-Fitr, what-if, why and calendar
# requests of the Zakat page.
class ZakatPlanningControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi", nisab_basis: "silver", silver_price_override: "1")
    @cash = account("Cash", 10_000, Depository.new)
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  test "every tab renders with everything in use" do
    account("Flock", 0, OtherAsset.new(zakat_category: "sheep", zakat_grazing_status: "grazing", zakat_quantity: 40, zakat_held_since: Date.current - 400))
    @user.zakat_dependants.create!(name: "Omar", relation: "child", minor: true)
    @user.zakat_dependants.create!(name: "Sara", relation: "spouse")
    @user.zakat_payments.create!(status: "planned", amount: 5, currency: "USD", planned_on: Date.current + 3, recipient: "Charity")
    Zakat::Fitr.new(@user).pay!("self")

    Zakat::Overview::TABS.each do |tab|
      get zakat_path(tab: tab)
      assert_response :success
    end
    assert_select "[data-testid=zakat-herd-sheep]"
    assert_select "[data-testid=zakat-fitr]"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "nothing here works while Zakat is off" do
    @user.zakat_settings.update_preferences(enabled: false)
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

  test "scenario inputs support exact spending and keep the price disabled until a sale" do
    get zakat_path(tab: "scenario")
    assert_select "input[name='scenario[spend]'][type=number][step='0.01']"
    assert_select "input[type=range][data-zakat-scenario-target=slider]"
    assert_select "button[data-action='zakat-scenario#clear']"
    assert_select "select[name='scenario[sell]']", count: 0

    account("Car", 5000, Vehicle.new(zakat_purpose: "personal"))
    get zakat_path(tab: "scenario")
    assert_select "fieldset[disabled] input[name='scenario[price]']"
    get scenario_zakat_path, params: { scenario: { spend: "50.25", receive: "20.10" } }
    assert_select "#zakat_scenario", /9,969.85/
    assert_equal 10_000, @cash.reload.balance
  end

  test "logs keep settlements in different currencies separate" do
    %w[USD EUR].each_with_index do |code, index|
      day = Date.current - index.years
      @user.zakat_cycles.create!(started_on: day - 354, ends_on: day, calendar: "hijri", status: "paid",
        currency: code, paid_on: day, paid_net: 4000, paid_amount: 100, snapshot: { "total_amount" => 100, "rate" => "0.025" })
    end
    get zakat_path(tab: "logs")
    assert_select "[role=tabpanel][data-id=logs]" do
      assert_select "p.tabular-nums", /100.00.*USD/m
      assert_select "p.tabular-nums", /100.00.*EUR/m
      assert_select "[data-controller=multi-series-chart]", count: 0
    end
  end

  test "works out a what-if without saving it" do
    get zakat_path
    get scenario_zakat_path, params: { scenario: { spend: "2000" } }, headers: { "Turbo-Frame" => "zakat_scenario" }
    assert_response :success
    assert_select "[data-testid=scenario-estimate]", text: "$200.00"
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
    assert_select "input[name=recipient][value=Charity]"

    assert_no_difference "Entry.count" do
      post pay_zakat_payment_path(payment), params: { recipient: "Charity" }
    end
    assert_equal "planned", payment.reload.status, "nothing is recorded without saying where it was paid from"

    assert_difference "Entry.where(entryable_type: 'Transaction').count", 1 do
      post pay_zakat_payment_path(payment), params: { recipient: "Community fund", note: "First share", account_id: Zakat::Payments::Expense::CASH }
    end
    assert payment.reload.paid?
    assert_equal "Community fund", payment.recipient
    assert_equal "First share", payment.note
    assert_includes payment.entry.name, payment.recipient
    expense = Entry.order(:created_at).last
    assert_equal 30, expense.amount
    assert_equal true, expense.entryable.extra[Zakat::PAYMENT_MARKER]

    get zakat_payment_path(payment)
    assert_select "input[value=correct]"
    delete zakat_payment_path(payment), params: { choice: "correct", undo_token: token("undo_token") }
    assert_not Entry.exists?(expense.id)
    assert_equal 2, @user.zakat_payments.count

    post zakat_payments_path, params: { zakat_payment: { amount: "-1", status: "paid", date: Date.current } }
    assert_response :unprocessable_entity
  end

  test "legacy payments and plans can be removed without touching unrelated transactions" do
    legacy = @user.zakat_payments.create!(amount: 20, status: "paid", currency: "USD", paid_on: Date.current)
    plan = @user.zakat_payments.create!(amount: 20, status: "planned", currency: "USD", planned_on: Date.current)
    unrelated = @cash.entries.create!(name: "Charity", entryable: Transaction.new, amount: 20, date: Date.current, currency: "USD")
    [ legacy, plan ].each do |payment|
      get zakat_payment_path(payment)
      assert_select "input[value=correct]", count: 0
      delete zakat_payment_path(payment), params: { choice: "keep", undo_token: token("undo_token") }
      assert_not ZakatPayment.exists?(payment.id)
      assert Entry.exists?(unrelated.id)
    end
  end

  test "an expense confirmed by the bank after review cannot be deleted" do
    post zakat_payments_path, params: { zakat_payment: { amount: 80, date: Date.current, account_id: @cash.id } }
    payment = @user.zakat_payments.sole
    get zakat_payment_path(payment)
    assert_select "input[value=correct]"
    payment.entry.update!(external_id: "later-import")
    delete zakat_payment_path(payment), params: { choice: "correct", undo_token: token("undo_token") }
    assert ZakatPayment.exists?(payment.id)
    assert Entry.exists?(payment.entry_id)
  end

  test "a rejected payment rolls its expense back" do
    assert_no_difference [ "Entry.count", "ZakatPayment.count" ] do
      post zakat_payments_path, params: { zakat_payment: { amount: 10, date: Date.current, account_id: @cash.id, recipient_category: "invalid" } }
      assert_response :unprocessable_entity
    end
  end

  test "a historical instalment records only its first share and can keep the expense" do
    attributes = { amount: "100", date: Date.yesterday, instalments: 3, status: "paid", recipient: "Charity" }
    assert_no_difference [ "Entry.count", "ZakatPayment.count" ] do
      post zakat_payments_path, params: { zakat_payment: attributes }
      assert_response :unprocessable_entity
    end
    post zakat_payments_path, params: { zakat_payment: attributes.merge(account_id: @cash.id) }
    payment = @user.zakat_payments.paid.sole
    entry = payment.entry
    assert_equal Date.yesterday, entry.date
    assert_equal 33.33.to_d, entry.amount
    assert_equal [ 33.33.to_d, 33.34.to_d ], @user.zakat_payments.planned.order(:planned_on).pluck(:amount)
    get zakat_payment_path(payment)
    delete zakat_payment_path(payment), params: { choice: "keep", undo_token: token("undo_token") }
    assert Entry.exists?(entry.id)
    assert_not ZakatPayment.exists?(payment.id)
  end

  test "an earlier bank import needs an explicit match and cannot be reversed" do
    entry = @cash.entries.create!(name: "Gift", entryable: Transaction.new, amount: 15, date: Date.current, currency: "USD", external_id: "bank-15")
    attrs = { amount: 15, status: "paid", date: Date.current, account_id: @cash.id }
    assert_no_difference "Entry.count" do
      post zakat_payments_path, params: { zakat_payment: attrs }
      assert_response :unprocessable_entity
      assert_select "input[value=?]", entry.id
      assert_empty @user.zakat_payments
      post zakat_payments_path, params: { zakat_payment: attrs.merge(import_choice: entry.id) }
      payment = @user.zakat_payments.sole
      assert_equal entry, payment.entry
      get zakat_payment_path(payment)
      assert_select "input[value=correct]", count: 0
      delete zakat_payment_path(payment), params: { choice: "correct", undo_token: token("undo_token") }
      assert ZakatPayment.exists?(payment.id)
    end
  end

  test "goods never create an expense even when given later" do
    assert_no_difference "Entry.count" do
      %w[paid planned].each do |status|
        post zakat_payments_path, params: { zakat_payment: { payment_method: "goods", amount: 10, status: status, date: Date.current } }
      end
      planned = @user.zakat_payments.planned.sole
      get record_zakat_path(kind: "instalment", key: planned.id)
      assert_select "select[name=account_id]", count: 0
      post pay_zakat_payment_path(planned)
      assert_equal 2, @user.zakat_payments.paid.count
    end
  end

  test "an edit after opening undo protects both records" do
    post zakat_payments_path, params: { zakat_payment: { amount: 10, date: Date.current, account_id: @cash.id } }
    payment = @user.zakat_payments.sole
    get zakat_payment_path(payment)
    payment.entry.update!(notes: "Updated")
    delete zakat_payment_path(payment), params: { choice: "correct", undo_token: token("undo_token") }
    assert Entry.exists?(payment.entry_id)
    assert ZakatPayment.exists?(payment.id)
  end

  test "Fitr requires the reviewed people and removes only the historical share" do
    @user.zakat_settings.update_preferences(fitr_staple: "wheat", fitr_price_per_kg: "8")
    child = @user.zakat_dependants.create!(name: "Sara", relation: "child")
    get record_zakat_path(kind: "fitr", key: "all")
    stale = token
    child.update!(pays_fitr: false)
    @user.zakat_dependants.create!(name: "Omar", relation: "child")
    params = { account_id: @cash.id, recipient: "Charity", review_token: stale }
    assert_no_difference [ "Entry.count", "ZakatFitrPayment.count" ] do
      post zakat_fitr_payments_path, params: params
    end
    get record_zakat_path(kind: "fitr", key: "all")
    params[:review_token] = token
    post zakat_fitr_payments_path, params: params
    entry = @user.zakat_fitr_payments.first.entry
    assert_equal 26, entry.amount
    assert_no_difference "Entry.count" do
      post zakat_fitr_payments_path, params: params
    end
    @user.reload.zakat_settings.update_preferences(fitr_price_per_kg: "12")
    get zakat_fitr_payment_path("self")
    assert_select "input[value=correct]"
    delete zakat_fitr_payment_path("self"), params: { choice: "correct", undo_token: token("undo_token") }
    assert_equal 13, entry.reload.amount
    other = @user.zakat_fitr_payments.sole
    get zakat_fitr_payment_path(other.person_key)
    delete zakat_fitr_payment_path(other.person_key), params: { choice: "correct", undo_token: token("undo_token") }
    assert_not Entry.exists?(entry.id)
  end

  test "a changed dependant balance requires a fresh review" do
    person = @user.zakat_dependants.create!(name: "Sara", relation: "spouse")
    @cash.update!(zakat_dependant: person)
    refresh
    get record_zakat_path(kind: "dependant", key: person.id)
    review = token
    @cash.update!(balance: 9000)
    assert_no_difference "Entry.count" do
      post pay_zakat_dependant_path(person), params: { recipient: "Charity", account_id: @cash.id, review_token: review }
    end
    assert_empty person.zakat_cycles.paid
  end

  test "a family member's payment is paused while an exchange rate is missing" do
    person = @user.zakat_dependants.create!(name: "Sara", relation: "spouse")
    @cash.update!(zakat_dependant: person)
    refresh
    get record_zakat_path(kind: "dependant", key: person.id)
    review = token
    @family.accounts.create!(name: "Abroad", balance: 500, currency: "KWD", accountable: Depository.new, owner: @user, zakat_dependant: person)

    get record_zakat_path(kind: "dependant", key: person.id)
    assert_response :success
    assert_match "No exchange rate for KWD", response.body
    assert_select "form[action=?]", pay_zakat_dependant_path(person), count: 0

    assert_no_difference [ "Entry.count", "ZakatPayment.count" ] do
      post pay_zakat_dependant_path(person), params: { recipient: "Charity", account_id: @cash.id, review_token: review }
    end
    assert_redirected_to zakat_path(tab: "family")
    assert_match "no exchange rate", flash[:alert]
    assert_empty person.zakat_cycles.paid
  end

  test "missing rates hide family totals and only the affected person's payment actions until rates return" do
    paused = family_member_with_due_and_running_years
    ready = family_member_with_due_and_running_years(name: "Omar")
    @family.accounts.create!(name: "Abroad", balance: 500, currency: "KWD", accountable: Depository.new,
                             owner: @user, zakat_dependant: paused)

    get zakat_path(tab: "family")
    assert_select "[role=tabpanel][data-id=family]" do
      assert_match "Family totals are incomplete", response.body
      assert_select "p", text: "Family total due", count: 0
      assert_select "p", text: "Year-end estimates", count: 0
      assert_select "p", text: /Waiting for an exchange rate/, count: 1
      assert_select "a[href=?]", edit_zakat_dependant_path(paused)
      [ {}, { include_early: 1 } ].each do |option|
        assert_select "a[href=?]", record_zakat_path(kind: "dependant", key: paused.id, **option), count: 0
        assert_select "a[href=?]", record_zakat_path(kind: "dependant", key: ready.id, **option)
      end
    end

    ExchangeRate.create!(from_currency: "KWD", to_currency: @family.currency, date: Date.current, rate: 3)
    get zakat_path(tab: "family")
    assert_select "p", text: "Family total due"
    assert_select "a[href=?]", record_zakat_path(kind: "dependant", key: paused.id)
    assert_no_match(/Family totals are incomplete/, response.body)
  end

  test "a family member's payment covers what is due unless the early part is chosen" do
    person = family_member_with_due_and_running_years
    tracker = Zakat::Tracker.new(person)
    due, early = tracker.remaining_due, tracker.payable_remaining - tracker.remaining_due
    assert due.positive? && early.positive?
    money = ->(amount) { Money.new(amount, @family.currency).format }

    get zakat_path(tab: "family")
    assert_select "a[href=?]", record_zakat_path(kind: "dependant", key: person.id), text: "Record payment"
    assert_select "a[href=?]", record_zakat_path(kind: "dependant", key: person.id, include_early: 1),
                  text: "Record #{money.(due + early)} including #{money.(early)} early"

    get record_zakat_path(kind: "dependant", key: person.id)
    assert_difference "@cash.entries.count", 1 do
      post pay_zakat_dependant_path(person), params: { recipient: "Charity", account_id: @cash.id, review_token: token }
    end
    assert_equal due, @cash.entries.order(:created_at).last.amount
    assert person.zakat_cycles.where(status: "active", lot_net: 2_000).exists?

    person = family_member_with_due_and_running_years(name: "Omar")
    get record_zakat_path(kind: "dependant", key: person.id, include_early: 1)
    assert_difference "@cash.entries.count", 1 do
      post pay_zakat_dependant_path(person), params: { recipient: "Charity", account_id: @cash.id, review_token: token }
    end
    assert_equal due + early, @cash.entries.order(:created_at).last.amount
  end

  test "a payment already counted stays" do
    payment = @user.zakat_payments.create!(status: "paid", amount: 5, applied: 5, currency: "USD", paid_on: Date.current)
    delete zakat_payment_path(payment)
    assert flash[:alert].present?
    assert ZakatPayment.exists?(payment.id)
  end

  test "opening the animal payment dialog never works the herd years out" do
    account("Flock", 0, OtherAsset.new(zakat_category: "sheep", zakat_grazing_status: "grazing", zakat_quantity: 130, zakat_held_since: Date.current - 400))
    refresh
    year = @user.zakat_herd_years.find_by!(status: "due")

    Zakat::HerdTracker.any_instance.expects(:refresh!).never
    get new_zakat_herd_payment_path(year_id: year.id)
    assert_response :success
    head new_zakat_herd_payment_path(year_id: year.id)
    assert_response :success
  end

  test "gives animals in parts" do
    account("Flock", 0, OtherAsset.new(zakat_category: "sheep", zakat_grazing_status: "grazing", zakat_quantity: 130, zakat_held_since: Date.current - 400))
    refresh
    get zakat_path
    assert_select "[data-testid=zakat-herd-sheep]" do
      assert_select "[data-testid=herd-obligation]", /2 sheep or goats/
      assert_select "[data-testid=herd-obligation]", { text: /days left/, count: 0 }
    end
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
    assert_equal 150, @user.reload.zakat_settings.animal_prices["sheep"]
  end

  test "the Pay Zakat button opens its dialog" do
    refresh
    get zakat_path
    assert_select "a[data-turbo-frame=modal][href=?]", donation_zakat_path
    get donation_zakat_path
    assert_response :success
  end

  test "giving accounts to a person works the years out again straight away" do
    Zakat::Refresh.expects(:call).with { |user| user.id == @user.id }.once

    post zakat_dependants_path, params: { zakat_dependant: { name: "Sara", relation: "spouse", account_ids: [ @cash.id ] } }
    assert_redirected_to zakat_path(tab: "family")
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
    assert_select "a[href=?]", record_zakat_path(kind: "dependant", key: person.id), text: "Record early payment"
    get record_zakat_path(kind: "dependant", key: person.id)
    assert_response :success
    assert_select "[data-testid=zakat-payment-breakdown] dt", text: "Eligible early payment"
    review = token
    post pay_zakat_dependant_path(person), params: { recipient: "Charity", review_token: review }
    assert_empty person.zakat_payments, "nothing is recorded without saying where it was paid from"

    assert_difference "Entry.where(entryable_type: 'Transaction').count", 1 do
      post pay_zakat_dependant_path(person), params: { recipient: "Charity", review_token: review, account_id: Zakat::Payments::Expense::CASH }
    end
    payment = person.zakat_payments.sole
    assert_equal 250, payment.amount
    assert payment.entry.present?, "the expense is tied to the payment"
    assert_empty person.zakat_cycles.paid, "a Hanafi payment ahead of the year end leaves the year open"
    assert_empty @user.zakat_payments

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
      post zakat_fitr_payments_path, params: { review_token: token }
    end
    assert_equal 2, @user.zakat_fitr_payments.count
    get zakat_fitr_payment_path("self")
    delete zakat_fitr_payment_path("self"), params: { choice: "keep", undo_token: token("undo_token") }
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
    assert_not @user.zakat_settings.reminders_enabled?
    assert @user.zakat_settings.shared_with_family?
    assert_equal "dates", @user.zakat_settings.fitr_staple
    assert_equal BigDecimal("3.5"), @user.zakat_settings.fitr_price_per_kg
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
    # As Zakat::RefreshJob does after an account sync.
    def refresh = Zakat::Refresh.call(@user)

    # A Shafi'i family member with $12,000: a completed year still unpaid, the next year of that
    # money running, and $2,000 received today with its own year, which may be paid early.
    def family_member_with_due_and_running_years(name: "Sara")
      @user.zakat_settings.update_preferences(madhhab: "shafii")
      person = @user.zakat_dependants.create!(name: name, relation: "spouse")
      account("#{name}'s savings", 12_000, Depository.new).update!(zakat_dependant: person)
      person.update!(tracking: { "evaluated_on" => Date.current.iso8601 })
      person.zakat_cycles.create!(started_on: Date.current - 355, ends_on: Date.yesterday, calendar: "hijri",
                                  status: "due", matured_on: Date.yesterday, matured_net: 10_000)
      person.zakat_cycles.create!(started_on: Date.yesterday, ends_on: Date.current + 353, calendar: "hijri",
                                  status: "active", lot_net: 10_000)
      person.zakat_cycles.create!(started_on: Date.current, ends_on: Date.current + 354, calendar: "hijri",
                                  status: "active", lot_net: 2_000)
      person
    end

    def token(name = "review_token")
      css_select("input[name=#{name}]").first["value"]
    end

    def account(name, balance, accountable)
      @family.accounts.create!(name: name, balance: balance, currency: @family.currency, accountable: accountable, owner: @user)
    end
end
