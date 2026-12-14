require "test_helper"

class Zakat::DonationTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @user.update_zakat_preferences(enabled: true, madhhab: "hanafi")
    @account = @user.accessible_accounts.writable_by(@user).visible.find_by(accountable_type: "Depository")
    @recipient = "Local committee"
    @user.update_zakat_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  test "a blank recipient or unknown account is refused and nothing is recorded" do
    assert_no_difference "Entry.count" do
      assert_equal :no_recipient, Zakat::Donation.new(user: @user, recipient: "  ", account_id: @account&.id).call.error
      assert_equal :no_account, Zakat::Donation.new(user: @user, recipient: @recipient, account_id: SecureRandom.uuid).call.error
    end
  end

  test "with nothing payable it records nothing" do
    Zakat::Tracker.any_instance.stubs(:payable_remaining).returns(0.to_d)

    assert_no_difference "Entry.count" do
      assert_equal :nothing_due, Zakat::Donation.new(user: @user, recipient: @recipient, account_id: @account.id).call.error
    end
  end

  test "records one expense on the account and marks the cycle paid with the recipient" do
    cycle = ZakatCycle.new(snapshot: {})
    cycle.stubs(:update!).returns(true)
    Zakat::Tracker.any_instance.stubs(:refresh!)
    Zakat::Tracker.any_instance.stubs(:payable_remaining).returns(125.to_d)
    Zakat::Tracker.any_instance.stubs(:pay!).returns(cycle)
    Zakat::Donation.stubs(:accounts_for).returns(Account.where(id: @account.id))
    Entry.any_instance.stubs(:sync_account_later)

    assert_difference "@account.entries.count", 1 do
      result = Zakat::Donation.new(user: @user, recipient: @recipient, account_id: @account.id).call

      assert result.ok?
      assert_equal 125.to_d, result.entry.amount
      assert_match @recipient, result.entry.name
      assert_equal "Zakat", result.entry.entryable.category.name
    end
  end

  test "Zakat already given is not paid again and the recipient is kept" do
    @user.zakat_cycles.destroy_all
    @user.family.accounts.destroy_all
    @user.update_zakat_preferences(nisab_basis: "silver", silver_price_override: "1")
    account = @user.family.accounts.create!(name: "Cash", balance: 10_000, currency: @user.family.currency, accountable: Depository.new, owner: @user)
    @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri", status: "due", matured_on: Date.current, matured_net: 10_000)
    @user.zakat_payments.create!(status: "paid", amount: 100, currency: @user.family.currency, paid_on: Date.current)

    result = Zakat::Donation.new(user: @user, recipient: @recipient, account_id: account.id).call

    assert result.ok?, result.error.to_s
    assert_equal 150, result.entry.amount
    assert_equal [ nil, @recipient ], @user.zakat_cycles.paid.sole.snapshot["payments"].pluck("recipient")
  end

  test "if recording the expense fails the cycle is not left paid" do
    Zakat::Tracker.any_instance.stubs(:refresh!)
    Zakat::Tracker.any_instance.stubs(:payable_remaining).returns(125.to_d)
    Zakat::Tracker.any_instance.stubs(:pay!).returns(ZakatCycle.new(snapshot: {}))
    Zakat::Donation.stubs(:accounts_for).returns(Account.where(id: @account.id))
    Entry.any_instance.stubs(:save!).raises(ActiveRecord::RecordInvalid)

    assert_equal :invalid, Zakat::Donation.new(user: @user, recipient: @recipient, account_id: @account.id).call.error
  end

  test "paying in cash records the expense on a new Cash account and marks it as a Zakat payment" do
    @user.zakat_cycles.destroy_all
    @user.family.accounts.destroy_all
    @user.update_zakat_preferences(nisab_basis: "silver", silver_price_override: "1")
    @user.family.accounts.create!(name: "Bank", balance: 10_000, currency: @user.family.currency, accountable: Depository.new, owner: @user)
    @user.zakat_cycles.create!(started_on: Date.current - 354, ends_on: Date.current, calendar: "hijri", status: "due", matured_on: Date.current, matured_net: 10_000)

    assert_difference -> { @user.family.accounts.where(accountable_type: "Depository").count }, 1 do
      result = Zakat::Donation.new(user: @user, recipient: @recipient, account_id: Zakat::Donation::CASH).call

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
    cash_account = Account.create_and_sync({ family: @user.family, owner: @user, name: "Wallet", balance: 0, currency: @user.family.currency,
                                             accountable_type: "Depository", subtype: "cash", accountable_attributes: {} }, skip_initial_sync: true)
    Zakat::Tracker.any_instance.stubs(:refresh!)
    Zakat::Tracker.any_instance.stubs(:payable_remaining).returns(40.to_d)
    Zakat::Tracker.any_instance.stubs(:pay!).returns(ZakatCycle.new(snapshot: {}).tap { |c| c.stubs(:update!) })
    Entry.any_instance.stubs(:sync_account_later)

    assert_no_difference "Account.count" do
      result = Zakat::Donation.new(user: @user, recipient: @recipient, account_id: Zakat::Donation::CASH).call
      assert_equal cash_account.id, result.entry.account_id
    end
  end

  test "a payment of nothing in cash creates no account" do
    Zakat::Tracker.any_instance.stubs(:payable_remaining).returns(0.to_d)

    assert_no_difference [ "Account.count", "Entry.count" ] do
      assert_equal :nothing_due, Zakat::Donation.new(user: @user, recipient: @recipient, account_id: Zakat::Donation::CASH).call.error
    end
  end
end
