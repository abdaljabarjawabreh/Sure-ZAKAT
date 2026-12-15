require "test_helper"

# The amount a user reviews in the payment dialog is the amount recorded, or nothing is.
class ZakatPaymentReviewTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "shafii", nisab_basis: "silver", silver_price_override: "1")
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
    @bank = @family.accounts.create!(name: "Bank", balance: 12_000, currency: @family.currency, accountable: Depository.new, owner: @user)
    @cycle = @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                                        status: "due", matured_on: Date.current, matured_net: 10_000)
  end

  test "the dialog carries a token for the user's current payment" do
    get donation_zakat_path

    assert_response :success
    token = css_select("input[name=review_token]").first["value"]
    reviewed = Zakat::Payments::Review.reviewed(token, @user)
    assert_equal 250, reviewed.amount
    assert_equal "USD", reviewed.currency
    assert_select "body", /\$250\.00/
    assert_select "[data-testid=zakat-payment-breakdown] dt", count: 2
    assert_select "[data-testid=zakat-payment-breakdown] dt", text: "Completed years"
    assert_select "[data-testid=zakat-payment-breakdown] dt", text: "Expense to record"
    assert_select "body", /No money will be transferred/
    assert_select "select[name=account_id][required] option:first-child[value='']", text: I18n.t("zakat.donation.choose_account")
  end

  test "an unchanged payment is recorded as reviewed" do
    token = open_dialog

    assert_difference [ "Entry.count", "ZakatPayment.count" ], 1 do
      donate(token)
    end
    assert_redirected_to zakat_path(tab: "logs")
    assert_equal 250, @user.zakat_cycles.paid.sole.paid_amount
  end

  test "a higher amount shows the new figures and records nothing until confirmed again" do
    token = open_dialog
    @cycle.update!(matured_net: 12_000)

    assert_no_stale_writes { donate(token, note: "December") }

    assert_response :unprocessable_entity
    assert_equal Mime[:turbo_stream], response.media_type
    assert_includes response.body, "Your Zakat amount has changed"
    assert_includes response.body, "$250.00"
    assert_includes response.body, "$300.00"
    assert_includes response.body, "Nothing has been recorded"
    assert_equal "December", dialog.at("input[name=note]")["value"]
    assert_equal "Local committee", dialog.at("input[name=recipient]")["value"]
    assert_equal @bank.id, dialog.at("select[name=account_id] option[selected]")["value"]

    assert_difference "Entry.count", 1 do
      donate(dialog.at("input[name=review_token]")["value"], account_id: @bank.id)
    end
    assert_equal 300, @user.zakat_cycles.paid.sole.paid_amount
  end

  test "a lower amount asks for review as well" do
    token = open_dialog
    @cycle.update!(matured_net: 6_000)

    assert_no_stale_writes { donate(token) }

    assert_includes response.body, "$150.00"
    assert_includes response.body, "Updated amount"
  end

  test "an instalment recorded in another tab stops the stale confirmation and keeps its credit" do
    token = open_dialog
    instalment = @user.zakat_payments.create!(status: "paid", amount: 100, currency: @family.currency, paid_on: Date.current)

    assert_no_stale_writes { donate(token) }

    assert_includes response.body, "$150.00"
    assert_equal 0, instalment.reload.applied
    assert_equal "due", @cycle.reload.status
  end

  test "an obligation already covered is not recorded again" do
    token = open_dialog
    @user.zakat_payments.create!(status: "paid", amount: 250, currency: @family.currency, paid_on: Date.current)

    assert_no_stale_writes { donate(token) }

    assert_redirected_to zakat_path
    assert_equal "There is no Zakat to pay yet.", flash[:alert]
  end

  test "a missing, altered or someone else's token asks for review and records nothing" do
    other = Zakat::Payments::Review.verifier.generate({ "digest" => "x" }, purpose: Zakat::Payments::Review.purpose(users(:family_member)))
    altered = open_dialog.sub(/.\z/) { |char| char == "A" ? "B" : "A" }

    [ nil, "", "nonsense", altered, other ].each do |token|
      assert_no_stale_writes { donate(token) }

      assert_response :unprocessable_entity
      assert_includes response.body, "Review this payment again", token.inspect
      assert_equal "Local committee", dialog.at("input[name=recipient]")["value"]
    end
  end

  test "an expired token asks for review" do
    token = open_dialog

    travel Zakat::Payments::Review::TOKEN_LIFETIME + 1.minute do
      assert_no_stale_writes { donate(token) }
      assert_includes response.body, "Review this payment again"
    end
  end

  test "a currency change asks for review and the old account is not kept" do
    token = open_dialog
    @family.update!(currency: "EUR")
    @bank.destroy!
    euro = @family.accounts.create!(name: "Euro bank", balance: 12_000, currency: "EUR", accountable: Depository.new, owner: @user)

    assert_no_stale_writes { donate(token, account_id: @bank.id) }
    assert_response :unprocessable_entity
    assert_includes response.body, "Your Zakat currency has changed"
    assert_includes response.body, "no longer available"
    select = dialog.at("select[name=account_id][required]")
    assert_nil select.at("option[selected]")
    assert_equal "", select.at("option:first-child")["value"]

    assert_difference "Entry.count", 1 do
      donate(dialog.at("input[name=review_token]")["value"], account_id: euro.id)
    end
  end

  test "an unavailable account cannot be replaced without a choice" do
    token = open_dialog
    other = @family.accounts.create!(name: "Other", balance: 0, currency: @family.currency, accountable: Depository.new, owner: @user)
    @bank.update!(status: "disabled")

    assert_no_stale_writes { donate(token, note: "Keep this") }
    assert_response :unprocessable_entity
    assert_includes response.body, "no longer available"
    assert_equal "Keep this", dialog.at("input[name=note]")["value"]
    assert_equal "", dialog.at("select[name=account_id][required] option:first-child")["value"]
    assert_nil dialog.at("select[name=account_id] option[selected]")
    fresh = dialog.at("input[name=review_token]")["value"]
    assert_no_stale_writes { donate(fresh, account_id: "") }
    assert_difference "other.entries.count", 1 do
      donate(fresh, account_id: other.id)
    end
  end

  test "the same form submitted twice records one expense" do
    token = open_dialog

    assert_difference [ "Entry.count", "ZakatPayment.count" ], 1 do
      donate(token)
      donate(token)
    end
    assert_equal "There is no Zakat to pay yet.", flash[:alert]
    assert_equal 1, @user.zakat_cycles.paid.count
  end

  test "an unrelated change while the dialog is open does not get in the way" do
    token = open_dialog
    @user.update!(first_name: "Renamed")

    assert_difference "Entry.count", 1 do
      donate(token)
    end
    assert_redirected_to zakat_path(tab: "logs")
  end

  test "a page without Turbo is sent back to the Zakat page" do
    token = open_dialog
    @cycle.update!(matured_net: 12_000)

    assert_no_stale_writes { donate(token, as: :html) }
    assert_redirected_to zakat_path
    assert_includes flash[:alert], "Nothing was recorded"
  end

  private
    def open_dialog
      get donation_zakat_path
      css_select("input[name=review_token]").first["value"]
    end

    def donate(token, account_id: @bank.id, note: nil, as: :turbo_stream)
      headers = as == :turbo_stream ? { "Accept" => Mime[:turbo_stream].to_s } : {}
      post donate_zakat_path, params: { recipient: "Local committee", account_id: account_id, note: note, review_token: token }, headers: headers
    end

    # The dialog a turbo stream response put on the page.
    def dialog
      Nokogiri::HTML5.fragment(Nokogiri::HTML5.fragment(response.body).at("template").inner_html)
    end

    def assert_no_stale_writes(&block)
      assert_no_difference [ "Entry.count", "Transaction.count", "Account.count", "ZakatPayment.count", -> { @user.zakat_cycles.paid.count } ], &block
    end
end
