require "test_helper"

class ZakatControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "shafii", nisab_basis: "silver", silver_price_override: "1")
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
    @user.reload
  end

  test "redirects to preferences when Zakat is off" do
    @user.zakat_settings.update_preferences(enabled: false)
    get zakat_path
    assert_redirected_to settings_preferences_path
  end

  test "the page offers the tour on demand and remembers when it was used" do
    get zakat_path
    assert_select "[data-controller='zakat-tour'][data-zakat-tour-first-visit-value='true'][data-zakat-tour-seen-url-value='#{tour_seen_zakat_path}']"

    assert_select "button[data-action='zakat-tour#start'][aria-expanded=false]", text: "Show me around"
    assert_select "#zakat-tour-panel.hidden"
    assert_select "header [data-testid=zakat-ask-scholar]", count: 0
    assert_select "[data-testid=zakat-ask-scholar]"

    post tour_seen_zakat_path
    assert_response :no_content
    assert @user.reload.zakat_settings.tour_seen?

    get zakat_path
    assert_select "[data-controller='zakat-tour'][data-zakat-tour-first-visit-value='false']"
    assert_select "button[data-action='zakat-tour#start']"
  end

  test "help below the summary respects both assistant switches" do
    User.any_instance.stubs(:ai_available?).returns(true)
    @user.update!(ai_enabled: true)
    get zakat_path
    assert_select "form[action=?] [data-testid=zakat-ask-assistant]", chats_path
    assert_select "input[name=?][value=?]", "chat[content]", I18n.t("zakat.show.ask_assistant_prompt")

    @user.zakat_settings.update_preferences(assistant_enabled: false)
    get zakat_path
    assert_select "[data-testid=zakat-ask-assistant]", count: 0

    @user.zakat_settings.update_preferences(assistant_enabled: true)
    @user.update!(ai_enabled: false)
    get zakat_path
    assert_select "[data-testid=zakat-ask-assistant]", count: 0
    assert_select "[data-testid=zakat-ask-scholar]"
  end

  test "showing the page doesn't record the tour as seen" do
    get zakat_path
    assert_not @user.reload.zakat_settings.tour_seen?
  end

  test "an empty account list explains how to start" do
    get zakat_path
    assert_select "[data-testid=zakat-status]", text: "No accounts to calculate"
    assert_select "#zakat_summary a[href=?]", accounts_path
    assert_no_payment_actions
  end

  test "the dashboard and summary forecast all running years after credit" do
    cash(12_000)
    @user.zakat_tracking.update_evaluated_on(Date.current)
    [ 10_000, 2_000 ].each_with_index do |amount, offset|
      @user.zakat_cycles.create!(started_on: Date.current - offset, ends_on: Date.current + 354 - offset, calendar: "hijri",
                                 status: "active", lot_net: amount)
    end
    @user.zakat_payments.create!(status: "paid", paid_on: Date.current, amount: 100, currency: @family.currency)
    get root_path
    assert_select "[data-testid=dashboard-zakat]", /\$200\.00/
    first_end = ApplicationController.helpers.format_date(Date.current + 353, :default, format_code: @family.date_format)
    assert_select "[data-testid=dashboard-zakat]", /first ends #{Regexp.escape(first_end)}/
    get zakat_path
    assert_select "[data-testid=zakat-status]", text: "Nothing due today"
    assert_select "#zakat_summary dd", text: "$200.00"

    get why_zakat_path(item: "money_due")
    assert_select "[data-testid=zakat-calculation]" do
      assert_select "dd", text: "$300.00"
      assert_select "dd", text: "$100.00"
      assert_select "dd", text: "$200.00"
    end
  end

  test "no year starts below the nisab" do
    cash(100)
    get zakat_path
    assert_response :success
    assert_empty @user.zakat_cycles
    assert_select "#zakat_summary", /below the current threshold/
    assert_no_payment_actions
  end

  test "the overview separates a completed assessment from current wealth and credit" do
    cash(100)
    @user.zakat_tracking.update_evaluated_on(Date.current)
    @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                               status: "due", matured_on: Date.current, matured_net: 10_000)
    @user.zakat_payments.create!(amount: 100, currency: "USD", status: "paid", paid_on: Date.current)

    get zakat_path
    assert_select "[data-testid=zakat-due-now]", text: "$150.00"
    assert_select "#zakat_summary", /\$100.00 paid of \$250.00/
    assert_select "#zakat_summary a[href=?]", why_zakat_path(item: "money_due")

    get why_zakat_path(item: "money_due")
    assert_select "[data-testid=zakat-calculation]" do
      assert_select "h3:first-child", text: "Completed years"
      assert_select "details dt", text: "Cash"
      assert_select "dt span", text: "$10,000.00 × 2.5%"
      assert_select "dd", text: "-$100.00"
      assert_select "dd", text: "$150.00"
    end
  end

  test "the explanation separates unused credit from the amount applied to completed years" do
    cash(10_000)
    @user.zakat_tracking.update_evaluated_on(Date.current)
    @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                               status: "due", matured_on: Date.current, matured_net: 10_000)
    @user.zakat_payments.create!(amount: 300, currency: "USD", status: "paid", paid_on: Date.current)

    get why_zakat_path(item: "money_due")
    assert_select "[data-testid=zakat-calculation]" do
      assert_select "dd", text: "-$250.00"
      assert_select "dd", text: "-$300.00", count: 0
      assert_select "dd", text: "$50.00"
    end
  end

  test "an eligible running year offers an explicitly early payment" do
    cash(10_000)
    refresh
    get zakat_path
    assert_select "a[href=?]", donation_zakat_path, text: "Record early payment"

    get donation_zakat_path
    assert_response :success
    assert_select "body", /Nothing is due now/
    assert_select "[data-testid=zakat-payment-breakdown] dt", count: 3
    assert_select "[data-testid=zakat-payment-breakdown] dt", text: "Eligible early payment"
    assert_select "input[type=submit][value=?]", "Record early payment"
  end

  test "a restricted running year shows the opening date instead of payment actions" do
    @user.zakat_settings.update_preferences(madhhab: "maliki")
    cash(10_000)
    refresh
    get zakat_path
    assert_no_payment_actions
    opens_on = @user.zakat_cycles.open.sole.ends_on - 30
    date = ApplicationController.helpers.format_date(opens_on, :default, format_code: @family.date_format)
    assert_includes response.body, I18n.t("zakat.show.early_payment_on", date: date)
  end

  test "credit covering the entire early amount hides the payment actions" do
    cash(10_000)
    @user.zakat_payments.create!(status: "paid", amount: 250, currency: @family.currency, paid_on: Date.current)
    refresh
    get zakat_path
    assert_no_payment_actions
    assert_select "#zakat_summary", /credit covers this estimate/
    get donation_zakat_path
    assert_redirected_to zakat_path
  end

  test "a completed year still offers payment when current wealth drops below nisab" do
    cash(100)
    @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                               status: "due", matured_on: Date.current, matured_net: 10_000)
    get zakat_path
    assert_select "a[href=?]", donation_zakat_path, text: "Record payment"
    get donation_zakat_path
    assert_select "body", /outstanding Zakat for completed years/
  end

  test "record payment settles only what is due even if the post requests an advance" do
    mixed_years
    @user.zakat_payments.create!(status: "paid", paid_on: Date.current, amount: 100, currency: @family.currency)
    get donation_zakat_path
    assert_select "[data-testid=zakat-payment-breakdown] dt", text: "Eligible early payment", count: 0
    assert_select "[data-testid=zakat-payment-breakdown] dd", text: "$150.00"
    token = css_select("input[name=review_token]").first["value"]
    account = @family.accounts.sole
    assert_difference "account.entries.count", 1 do
      post donate_zakat_path, params: { recipient: "Local committee", account_id: account.id, review_token: token, include_early: "1" }
      assert_redirected_to zakat_path(tab: "logs")
    end
    assert_equal 150, account.entries.order(:created_at).last.amount
    assert @user.zakat_cycles.where(status: "active", lot_net: 2_000).exists?
  end

  test "an explicit choice includes the early portion in the reviewed expense" do
    mixed_years
    get zakat_path
    assert_select "a[href=?]", donation_zakat_path, text: "Record payment"
    assert_select "a[href=?]", donation_zakat_path(include_early: 1), text: "Record $300.00 including $50.00 early"
    get donation_zakat_path(include_early: 1)
    assert_select "body", /This includes \$250\.00 due now and \$50\.00 paid early/

    @user.zakat_payments.create!(status: "paid", paid_on: Date.current, amount: 100, currency: @family.currency)
    get donation_zakat_path(include_early: 1)
    assert_response :success
    assert_select "button[type=submit]", text: "Record $200.00"
    assert_select "[data-testid=zakat-payment-breakdown]" do
      assert_equal [ "Completed years", "Eligible early payment", "Already paid", "Expense to record" ], css_select("dt").map { |node| node.text.strip }
      amounts = [ 250, 50, -100, 200 ].map { |amount| Money.new(amount, @family.currency).format }
      assert_equal amounts, css_select("dd.privacy-sensitive").map { |node| node.text.strip }
    end
    assert_select "body", /This includes \$150\.00 due now and \$50\.00 paid early/

    token = css_select("input[name=review_token]").first["value"]
    account = @family.accounts.sole
    assert_difference "account.entries.count", 1 do
      post donate_zakat_path, params: { recipient: "Local committee", account_id: account.id, review_token: token }
      assert_redirected_to zakat_path(tab: "logs")
    end
    assert_equal 200, account.entries.order(:created_at).last.amount
  end

  test "each refresh returns only its requested frame without building other tabs" do
    cash(10_000)
    Zakat::Overview.any_instance.expects(:scenario).never
    Zakat::Overview.any_instance.expects(:people).never
    Zakat::Overview.any_instance.expects(:payments).never
    %w[zakat_summary zakat_figures].each do |id|
      get zakat_path, headers: { "Turbo-Frame" => id }
      assert_response :success
      assert_select "turbo-frame##{id}[data-polling-url-value=?]", zakat_path
      assert_select "turbo-frame", count: 1
      assert_select "form", count: 0
      assert_select "[data-controller=zakat-tour]", count: 0
    end
  end

  test "a later visit the same day reads the figures without working them out again" do
    cash(10_000)
    get zakat_path

    Zakat::Tracker.any_instance.expects(:refresh!).never
    get zakat_path
    get zakat_path, headers: { "Turbo-Frame" => "zakat_figures" }
    assert_response :success
  end

  test "figures from before today queue the refresh and the page itself writes nothing" do
    cash(10_000)
    @user.zakat_tracking.update_evaluated_on(Date.current - 1)

    assert_enqueued_with(job: Zakat::RefreshJob, args: [ @family.id ]) do
      get zakat_path
    end
    assert_response :success
    assert_select "[data-testid=zakat-worked-out]", count: 0
    assert_equal Date.current - 1, @user.reload.zakat_tracking.evaluated_on
    assert_empty @user.zakat_cycles

    perform_enqueued_jobs
    assert_equal Date.current, @user.reload.zakat_tracking.evaluated_on
  end

  test "the payment dialog only reads the stored years" do
    cash(10_000)
    refresh

    Zakat::Tracker.any_instance.expects(:refresh!).never
    get donation_zakat_path
    assert_response :success
  end

  test "says when the figures were worked out" do
    cash(10_000)
    travel_to(1.hour.ago) { refresh }

    get zakat_path
    assert_select "[data-testid=zakat-worked-out]", text: "Worked out about 1 hour ago."
  end

  test "reaching the nisab starts a year" do
    cash(10_000)
    refresh
    get zakat_path
    assert_response :success
    assert_equal %w[active], @user.zakat_cycles.pluck(:status)
  end

  test "paying closes the year and records the amount" do
    cash(10_000)
    refresh
    pay_in_cash
    assert_redirected_to zakat_path(tab: "logs")
    paid = @user.zakat_cycles.paid.sole
    assert_equal 10_000, paid.paid_net
    assert_equal 250, paid.paid_amount
  end

  test "there is nothing to pay below the nisab" do
    pay_in_cash
    assert_redirected_to zakat_path
    assert_empty @user.zakat_cycles
  end

  test "saves the nisab basis and calendar" do
    patch zakat_path, params: { zakat: { nisab_basis: "gold", calendar: "gregorian" } }
    assert_redirected_to zakat_path
    assert_equal "gold", @user.reload.zakat_settings.nisab_basis
    assert_equal "gregorian", @user.zakat_settings.calendar
  end

  test "a missing rate pauses even a previously payable year across all money summaries" do
    cash(10_000)
    @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                               status: "due", matured_on: Date.current, matured_net: 10_000)
    @family.accounts.create!(name: "Abroad", balance: 500, currency: "KWD", accountable: Depository.new, owner: @user)
    get zakat_path
    assert_response :success
    assert_select "#zakat_summary", /No exchange rate for KWD/
    assert_select "[data-testid=zakat-due-now]", count: 0
    assert_select "a[href=?]", donation_zakat_path, count: 0

    get root_path
    assert_select "[data-testid=dashboard-zakat]", /Zakat calculation paused/

    get why_zakat_path(item: "money_due")
    assert_select "[data-testid=zakat-calculation]", count: 0
    assert_match "No exchange rate for KWD", response.body

    get donation_zakat_path
    assert_match "No exchange rate for KWD", response.body
    assert_select "form[action=?]", donate_zakat_path, count: 0

    assert_no_difference [ "ZakatPayment.count", "Entry.count" ] do
      post zakat_payments_path, params: { zakat_payment: { amount: 10, date: Date.current, account_id: "cash" } }
      assert_response :unprocessable_entity
      assert_match I18n.t("zakat.donate.incomplete"), response.body
    end
  end

  test "cannot pay when nothing is owed" do
    @user.zakat_settings.update_preferences(madhhab: "hanafi")
    account = cash(10_000)
    get zakat_path
    account.update!(balance: 100)

    get zakat_path
    assert_select "a[href=?]", donation_zakat_path, count: 0

    pay_in_cash
    assert_redirected_to zakat_path
    assert_empty @user.zakat_cycles.paid
  end

  test "rejects a price that is not a plain positive number" do
    [ "1,5", "abc", "-3", "0" ].each do |value|
      patch zakat_path, params: { zakat: { silver_price_override: value } }
      assert_equal "The price was not saved. Enter a positive number, using a dot for decimals.", flash[:alert], value
      assert_equal 1, @user.reload.zakat_settings.metal_price_override("silver"), value
    end
  end

  test "an empty price goes back to the live price" do
    patch zakat_path, params: { zakat: { silver_price_override: "" } }
    assert_nil @user.reload.zakat_settings.metal_price_override("silver")
  end

  test "ignores a malformed request" do
    patch zakat_path, params: { zakat: "x" }
    assert_redirected_to zakat_path
  end

  test "a second click does not pay the same money again" do
    cash(10_000)
    %w[hanafi shafii].each do |madhhab|
      @user.zakat_settings.update_preferences(madhhab: madhhab)
      @user.zakat_cycles.destroy_all
      @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                                 status: "due", matured_on: Date.current, matured_net: 10_000)
      refresh

      token = review_token
      pay_in_cash(token)
      pay_in_cash(token)

      assert_equal "There is no Zakat to pay yet.", flash[:alert], madhhab
      assert_equal 1, @user.zakat_cycles.paid.count, madhhab

      get zakat_path
      assert_select "a[href=?]", donation_zakat_path, { count: 0 }, madhhab
    end
  end

  test "a year keeps the rate of the calendar it began on" do
    cash(10_000)
    @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                               status: "due", matured_on: Date.current, matured_net: 10_000)
    @user.zakat_settings.update_preferences(calendar: "gregorian")
    pay_in_cash
    assert_equal 250, @user.zakat_cycles.paid.sole.paid_amount
  end

  test "crops can be marked as paid and show in the logs" do
    farm = @family.accounts.create!(name: "Wheat", balance: 0, currency: @family.currency, owner: @user,
                                    accountable: OtherAsset.new(zakat_category: "crops", zakat_quantity: 1_000, zakat_irrigation: "rain", zakat_harvested_on: Date.current))
    get zakat_path
    assert_select "a[href=?]", record_zakat_path(kind: "crop", key: farm.id), text: "Record payment"
    get record_zakat_path(kind: "crop", key: farm.id)
    assert_select "body", /Paid in kind/

    post pay_crop_zakat_path(account_id: farm.id)
    assert_redirected_to zakat_path(tab: "logs")
    assert_equal 1, @user.zakat_kind_payments.count

    get zakat_path(tab: "logs")
    assert_response :success
    assert_select "body", /Paid in kind/

    post pay_crop_zakat_path(account_id: farm.id)
    assert_equal "There is nothing left to pay on this.", flash[:alert]
    assert_equal 1, @user.zakat_kind_payments.count
  end

  test "paying the money does not close the animals" do
    cash(10_000)
    @family.accounts.create!(name: "Flock", balance: 0, currency: @family.currency, owner: @user,
                             accountable: OtherAsset.new(zakat_category: "sheep", zakat_grazing_status: "grazing", zakat_quantity: 40, zakat_held_since: Date.current - 400))
    @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                               status: "due", matured_on: Date.current, matured_net: 10_000)
    pay_in_cash

    assert_equal 0, @user.zakat_kind_payments.count
    # As after the flock's account syncs.
    Zakat::RefreshJob.perform_now(@family.id)
    get zakat_path
    assert_equal 1, @user.zakat_herd_years.where(status: "due").count
  end

  test "a metal price too large to be real is rejected" do
    @user.zakat_settings.update_preferences(enabled: true)
    patch zakat_path, params: { zakat: { gold_price_override: "1" + "0" * 40 } }

    assert_redirected_to zakat_path
    assert flash[:alert].present?
    assert_nil @user.reload.zakat_settings.metal_price_override("gold")
  end

  test "says so once when a recalculation removes a year that was due" do
    account = cash(10_000)
    (0..400).each do |i|
      account.balances.create!(date: Date.current - i, balance: 10_000, cash_balance: 10_000, currency: account.currency,
                               start_cash_balance: 10_000, start_non_cash_balance: 0)
    end
    @user.zakat_tracking.update_tracking(evaluated_on: Date.current - 380, tracked_from: Date.current - 380, fingerprint: nil)
    refresh
    get zakat_path
    year = @user.zakat_cycles.where(status: "due").sole
    assert_nil flash[:alert]

    account.balances.update_all(balance: 0, cash_balance: 0)
    account.update!(balance: 0, cash_balance: 0)
    # As after the account syncs.
    Zakat::RefreshJob.perform_now(@family.id)

    get zakat_path, headers: { "Turbo-Frame" => "zakat_figures" }
    assert_nil flash[:alert], "kept for a full page"

    get zakat_path
    assert_includes flash[:alert], "no longer due"
    assert_includes flash[:alert], ApplicationController.helpers.format_date(year.ends_on, :default, format_code: @family.date_format)
    assert_empty @user.zakat_cycles.where(status: "due")

    get zakat_path
    assert_nil flash[:alert]
  end

  private
    def mixed_years
      cash(12_000)
      @user.zakat_tracking.update_evaluated_on(Date.current)
      @user.zakat_cycles.create!(started_on: Date.current - 355, ends_on: Date.yesterday, calendar: "hijri",
                                 status: "due", matured_on: Date.yesterday, matured_net: 10_000)
      @user.zakat_cycles.create!(started_on: Date.yesterday, ends_on: Date.current + 353, calendar: "hijri",
                                 status: "active", lot_net: 10_000)
      @user.zakat_cycles.create!(started_on: Date.current, ends_on: Date.current + 354, calendar: "hijri",
                                 status: "active", lot_net: 2_000)
    end

    # The token the payment dialog hands the form, as the browser would send it back.
    def review_token
      get donation_zakat_path
      css_select("input[name=review_token]").first&.[]("value")
    end

    def pay_in_cash(token = review_token, **extra)
      post donate_zakat_path, params: { recipient: "Local committee", account_id: Zakat::Payments::Donation::CASH, review_token: token }.merge(extra)
    end

    def assert_no_payment_actions
      assert_response :success
      assert_select "a[href=?]", donation_zakat_path, count: 0
      assert_select "a[href=?]", zakat_path(tab: "payments"), text: I18n.t("zakat.show.pay_in_parts"), count: 0
    end

    # As Zakat::RefreshJob does after an account sync.
    def refresh = Zakat::Refresh.call(@user)

    def cash(amount)
      @family.accounts.create!(name: "Cash", balance: amount, currency: @family.currency, accountable: Depository.new, owner: @user)
    end
end
