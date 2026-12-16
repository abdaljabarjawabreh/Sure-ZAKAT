require "test_helper"

class Zakat::Payments::DonationTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @family = @user.family
    @recipient = "Local committee"
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi", nisab_basis: "silver", silver_price_override: "1")
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
    @user.zakat_cycles.destroy_all
    @family.accounts.destroy_all
    @account = @family.accounts.create!(name: "Bank", balance: 10_000, currency: @family.currency, accountable: Depository.new, owner: @user)
    @cycle = due_cycle(10_000)
  end

  test "a blank recipient or unknown account is refused and nothing is recorded" do
    assert_no_difference "Entry.count" do
      assert_equal :no_recipient, donate(recipient: "  ").error
      assert_equal :no_account, donate(account_id: SecureRandom.uuid).error
    end
  end

  test "a source that changed currency after the request started cannot consume credit" do
    credit = @user.zakat_payments.create!(status: "paid", amount: 100, currency: @family.currency, paid_on: Date.current)
    source = @family.accounts.create!(name: "Wallet", balance: 0, currency: @family.currency, accountable: Depository.new, owner: @user)
    request = Zakat::Payments::Donation.new(user: @user, recipient: @recipient, account_id: source.id, review_token: review_token)
    source.update_column(:currency, "EUR")

    assert_no_difference [ "Entry.count", "Account.count", "ZakatPayment.count" ] do
      Account.transaction do
        assert_equal :no_account, request.call.error
      end
    end
    assert_equal 0, credit.reload.applied
    assert_equal "due", @cycle.reload.status
  end

  test "a shared account requires full control when the expense is written" do
    source = @family.accounts.create!(name: "Shared", balance: 0, currency: @family.currency, accountable: Depository.new, owner: users(:family_member))
    share = source.account_shares.create!(user: @user, permission: "full_control")
    request = Zakat::Payments::Donation.new(user: @user, recipient: @recipient, account_id: source.id, review_token: review_token)
    share.update!(permission: "read_write")

    assert_no_difference [ "Entry.count", "Account.count", "ZakatPayment.count" ] do
      assert_equal :no_account, request.call.error
    end
    assert_equal "due", @cycle.reload.status

    share.update!(permission: "full_control")
    assert_equal source.id, donate(account_id: source.id).entry.account_id
  end

  test "with nothing payable it records nothing" do
    token = review_token
    @cycle.update!(status: "paid", paid_on: Date.current, paid_amount: 250, paid_net: 10_000, currency: @family.currency)

    assert_no_difference "Entry.count" do
      assert_equal :nothing_due, donate(token: token).error
    end
  end

  test "records one expense on the account and marks the cycle paid with the recipient" do
    result = nil
    assert_difference [ "@account.entries.count", "ZakatPayment.count" ], 1 do
      result = donate(note: "December")
    end

    assert result.ok?, result.error.to_s
    assert_equal 250.to_d, result.entry.amount
    assert_equal 250.to_d, result.amount
    assert_match @recipient, result.entry.name
    assert_equal "Zakat", result.entry.entryable.category.name
    assert_equal "paid", @cycle.reload.status
    assert_equal result.entry.id, @cycle.snapshot["entry_id"]
    assert_equal @recipient, @cycle.snapshot.dig("recipient", "name")
  end

  test "Zakat already given is not paid again and the recipient is kept" do
    @user.zakat_payments.create!(status: "paid", amount: 100, currency: @family.currency, paid_on: Date.current)

    result = donate

    assert result.ok?, result.error.to_s
    assert_equal 150, result.entry.amount
    assert_equal [ nil, @recipient ], @user.zakat_cycles.paid.sole.snapshot["payments"].pluck("recipient")
    assert_equal 0, @user.zakat_payments.with_credit.count
  end

  test "a payment recorded elsewhere after the review stops this one and consumes no credit" do
    token = review_token
    other = @user.zakat_payments.create!(status: "paid", amount: 100, currency: @family.currency, paid_on: Date.current)

    assert_no_difference [ "Entry.count", "Transaction.count", "ZakatPayment.count" ] do
      assert_equal :stale_review, donate(token: token).error
    end
    assert_equal 0, other.reload.applied
    assert_equal "due", @cycle.reload.status
    assert_empty @user.zakat_cycles.paid
  end

  test "the same review recorded again is refused" do
    token = review_token
    assert donate(token: token).ok?

    assert_no_difference [ "Entry.count", "ZakatPayment.count" ] do
      assert_equal :nothing_due, donate(token: token).error
    end
  end

  test "a changed amount, higher or lower, is not recorded" do
    token = review_token

    [ 12_000, 6_000 ].each do |net|
      @cycle.update!(matured_net: net)
      assert_no_difference [ "Entry.count", "Transaction.count", "ZakatPayment.count" ] do
        assert_equal :stale_review, donate(token: token).error, net.to_s
      end
      assert_equal "due", @cycle.reload.status
    end
  end

  test "a missing, altered or foreign token is refused" do
    other = users(:family_member)
    foreign = Zakat::Payments::Review.verifier.generate({ "digest" => "x", "amount" => "250.0", "early" => "0.0", "currency" => "USD" }, purpose: Zakat::Payments::Review.purpose(other))
    altered = review_token.sub(/.\z/) { |char| char == "A" ? "B" : "A" }

    assert_no_difference [ "Entry.count", "ZakatPayment.count" ] do
      [ nil, "", "garbage", altered, foreign ].each do |token|
        assert_equal :review_required, donate(token: token).error, token.inspect
      end
    end
  end

  test "an expired token is refused" do
    token = review_token

    travel Zakat::Payments::Review::TOKEN_LIFETIME + 1.minute do
      assert_no_difference "Entry.count" do
        assert_equal :review_required, donate(token: token).error
      end
    end
  end

  test "money with no exchange rate holds the years and records nothing" do
    @user.zakat_tracking.update_evaluated_on(Date.current - 1)
    @family.accounts.create!(name: "Abroad", balance: 50_000, currency: "KWD", accountable: Depository.new, owner: @user)

    assert_no_difference [ "Entry.count", "ZakatPayment.count" ] do
      assert_equal :incomplete, donate.error
    end
    assert_equal "due", @cycle.reload.status
    assert_equal Date.current - 1, @user.zakat_tracking.reload.evaluated_on, "the years are left as they were"
  end

  test "a currency change is not recorded even when the number stays the same" do
    token = review_token
    @family.update!(currency: "EUR")
    @account.destroy!
    eur = @family.accounts.create!(name: "Euro bank", balance: 10_000, currency: "EUR", accountable: Depository.new, owner: @user)
    @cycle.reload

    assert_no_difference [ "Entry.count", "ZakatPayment.count" ] do
      assert_equal :stale_review, donate(token: token, account_id: eur.id).error
    end
  end

  test "an early year becoming due is not recorded even when the total is the same" do
    @cycle.update_columns(status: "active", matured_on: nil, matured_net: nil, lot_net: 10_000, ends_on: Date.current + 10)
    @user.zakat_tracking.update_evaluated_on(Date.current)
    early = review_token
    @cycle.update!(status: "due", matured_on: Date.current, matured_net: 10_000, ends_on: Date.current)

    assert_no_difference [ "Entry.count", "ZakatPayment.count" ] do
      assert_equal :stale_review, donate(token: early).error
    end
  end

  test "a Hanafi payment ahead of the year end is credit with its expense, and the year stays open" do
    @cycle.update_columns(status: "active", matured_on: nil, matured_net: nil, ends_on: Date.current + 10)
    @user.zakat_tracking.update_evaluated_on(Date.current)

    result = nil
    assert_difference [ "Entry.count", "ZakatPayment.count" ], 1 do
      result = donate
    end
    assert result.ok?
    payment = @user.zakat_payments.sole
    assert_equal 250, payment.amount
    assert_equal 0, payment.applied
    assert_equal result.entry, payment.entry
    assert payment.expense_digest.present?
    assert_equal "active", @cycle.reload.status

    assert_equal :nothing_due, donate.error, "the credit covers the year as it stands"
  end

  test "outside the Hanafi school a payment ahead of the year end closes the year" do
    @user.zakat_settings.update_preferences(madhhab: "shafii")
    @cycle.update_columns(status: "active", matured_on: nil, matured_net: nil, lot_net: 10_000, madhhab: "shafii", ends_on: Date.current + 10)
    @user.zakat_tracking.update_tracking(evaluated_on: Date.current, tracked_from: @cycle.started_on, fingerprint: nil)

    assert donate.ok?
    assert_equal "paid", @cycle.reload.status
  end

  test "an unrelated change does not invalidate the review" do
    token = review_token
    @user.update!(first_name: "Renamed")
    @account.update!(name: "Renamed bank")

    assert donate(token: token).ok?
  end

  test "a stale cash payment does not create a Cash account" do
    token = review_token
    @cycle.update!(matured_net: 12_000)

    assert_no_difference [ "Account.count", "Entry.count" ] do
      assert_equal :stale_review, donate(token: token, account_id: Zakat::Payments::Donation::CASH).error
    end
  end

  test "if recording the expense fails nothing else is recorded" do
    token = review_token
    Entry.any_instance.stubs(:save!).raises(ActiveRecord::RecordInvalid)

    assert_no_difference [ "ZakatPayment.count", "Entry.count" ] do
      assert_equal :invalid, donate(token: token).error
    end
    assert_equal "due", @cycle.reload.status
    assert_empty @user.zakat_cycles.paid
  end

  test "paying in cash records the expense on a new Cash account and marks it as a Zakat payment" do
    @account.destroy!
    @family.accounts.create!(name: "Bank", balance: 10_000, currency: @family.currency, accountable: Depository.new, owner: @user)

    assert_difference -> { @family.accounts.where(accountable_type: "Depository").count }, 1 do
      result = donate(account_id: Zakat::Payments::Donation::CASH)

      assert result.ok?, result.error.to_s
      assert_equal "cash", result.entry.account.subtype
      assert_equal @user, result.entry.account.owner
      assert_equal 250, result.entry.amount
      assert result.entry.user_modified?
      assert_equal true, result.entry.entryable.extra[Zakat::PAYMENT_MARKER]
      assert_equal "Zakat", result.entry.entryable.category.name
    end
    assert_equal 1, @user.zakat_cycles.paid.count
  end

  test "a second cash payment reuses the Cash account" do
    cash_account = Account.create_and_sync({ family: @family, owner: @user, name: "Wallet", balance: 0, currency: @family.currency,
                                             accountable_type: "Depository", subtype: "cash", accountable_attributes: {} }, skip_initial_sync: true)

    assert_no_difference "Account.count" do
      assert_equal cash_account.id, donate(account_id: Zakat::Payments::Donation::CASH).entry.account_id
    end
  end

  test "a payment of nothing in cash creates no account" do
    token = review_token
    @cycle.update!(status: "paid", paid_on: Date.current, paid_amount: 250, paid_net: 10_000, currency: @family.currency)

    assert_no_difference [ "Account.count", "Entry.count" ] do
      assert_equal :nothing_due, donate(token: token, account_id: Zakat::Payments::Donation::CASH).error
    end
  end

  private
    def due_cycle(net)
      @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri",
                                 status: "due", matured_on: Date.current, matured_net: net)
    end

    # What opening the dialog hands the form.
    def review_token
      tracker = Zakat::Tracker.new(@user)
      tracker.refresh!
      Zakat::Payments::Review.new(@user, tracker).token
    end

    def donate(recipient: @recipient, account_id: @account.id, note: nil, token: :fresh)
      token = review_token if token == :fresh
      Zakat::Payments::Donation.new(user: @user, recipient: recipient, account_id: account_id, note: note, review_token: token).call
    end
end
