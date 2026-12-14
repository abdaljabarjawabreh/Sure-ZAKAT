# Pays the Zakat owed now to a recipient the user names, from one of the user's accounts or in cash: records
# the money as an expense on that account and marks the cycles as paid, together or not at all.
#
# This records the payment. It does not transfer money: the user still sends it.
#
# The expense carries Zakat::PAYMENT_MARKER, so that when the bank later reports the same payment,
# Account::ProviderImportAdapter links it to this entry instead of adding a second one.
class Zakat::Donation
  # Sent as `account_id` to pay in cash. Cash is recorded on the user's Cash account, which is
  # created the first time it is needed.
  CASH = "cash".freeze

  # A plain error, not ActiveRecord::Rollback: the transaction block would swallow that one silently.
  Halt = Class.new(StandardError)

  Result = Data.define(:ok, :error, :entry, :amount) do
    def ok? = ok
  end

  def initialize(user:, recipient:, account_id:, note: nil)
    @user = user
    @recipient = recipient.to_s.strip.first(200)
    @note = note.to_s.strip.first(200).presence
    @cash = account_id.to_s == CASH
    @account = Zakat::Donation.accounts_for(user).find_by(id: account_id) unless @cash
  end

  # Accounts money can be paid from: writable, open, in the currency Zakat is worked out in.
  def self.accounts_for(user, currency = Zakat::Calculator.new(user).currency)
    user.accessible_accounts.writable_by(user).visible.where(accountable_type: "Depository", currency: currency)
  end

  # The Cash accounts among those: where a cash payment is recorded when there is one.
  def self.cash_accounts_for(user, currency = Zakat::Calculator.new(user).currency)
    accounts_for(user, currency).where(accountable_id: Depository.where(subtype: "cash").select(:id))
  end

  def call
    return failure(:no_recipient) if @recipient.blank?
    return failure(:no_account) unless @cash || @account

    entry = nil
    amount = nil
    Account.transaction do
      tracker = Zakat::Tracker.new(@user)
      tracker.refresh!
      amount = tracker.payable_remaining
      raise Halt, :nothing_due unless amount.positive?

      cycle = tracker.pay!(recipient: @recipient)
      raise Halt, :nothing_due unless cycle

      account = @account || cash_account
      # user_modified keeps a later bank sync from renaming or recategorising what the user paid as Zakat.
      entry = account.entries.new(
        name: "Zakat: #{@recipient}", date: Date.current, amount: amount, currency: account.currency, user_modified: true,
        notes: [ "Zakat paid to #{@recipient}", @note ].compact.join(". "), entryable_type: "Transaction",
        entryable_attributes: { category_id: category.id, extra: { Zakat::PAYMENT_MARKER => true } }
      )
      entry.save!
      cycle.update!(snapshot: (cycle.snapshot || {}).merge("recipient" => { "name" => @recipient }, "note" => @note, "entry_id" => entry.id))
    end

    entry.sync_account_later
    Result.new(ok: true, error: nil, entry: entry, amount: amount)
  rescue Halt => e
    failure(e.message.to_sym)
  rescue ActiveRecord::RecordInvalid
    failure(:invalid)
  end

  private

    # Its own category, so the cash flow and budgets show Zakat as a line of its own.
    def category
      family = @user.family
      family.categories.find_by(name: I18n.t("zakat.category_name")) ||
        family.categories.create!(name: I18n.t("zakat.category_name"), color: "#805dee", lucide_icon: "hand-heart")
    end

    # The user's Cash account, or a new one. It starts empty: a payment takes it below zero, which
    # Zakat reads as nothing (see Zakat::Calculator#deposit_counted) rather than as less wealth.
    def cash_account
      self.class.cash_accounts_for(@user).order(:created_at).first || Account.create_and_sync(
        { family: @user.family, owner: @user, name: I18n.t("zakat.donation.cash_account_name"), balance: 0,
          currency: @user.family.currency, accountable_type: "Depository", subtype: "cash", accountable_attributes: {} },
        skip_initial_sync: true
      )
    end

    def failure(error) = Result.new(ok: false, error: error, entry: nil, amount: nil)
end
