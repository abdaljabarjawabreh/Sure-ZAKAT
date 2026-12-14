# Pays the Zakat owed now to a recipient the user names, from one of the user's accounts or in cash: records
# the money as an expense (Zakat::PaymentExpense) and marks the cycles as paid, together or not at all.
#
# This records the payment. It does not transfer money.
class Zakat::Donation
  CASH = Zakat::PaymentExpense::CASH

  # A plain error, not ActiveRecord::Rollback: the transaction block would swallow that one silently.
  Halt = Class.new(StandardError)

  Result = Data.define(:ok, :error, :entry, :amount) do
    def ok? = ok
  end

  def initialize(user:, recipient:, account_id:, note: nil)
    @user = user
    @recipient = recipient.to_s.strip.first(200)
    @note = note.to_s.strip.first(200).presence
    @expense = Zakat::PaymentExpense.new(user: user, account_id: account_id, currency: Zakat::Calculator.new(user).currency)
  end

  def self.accounts_for(user, currency = Zakat::Calculator.new(user).currency) = Zakat::PaymentExpense.accounts_for(user, currency)

  def self.cash_accounts_for(user, currency = Zakat::Calculator.new(user).currency) = Zakat::PaymentExpense.cash_accounts_for(user, currency)

  def call
    return failure(:no_recipient) if @recipient.blank?
    return failure(:no_account) unless @expense.usable?

    entry = nil
    amount = nil
    Account.transaction do
      tracker = Zakat::Tracker.new(@user)
      tracker.refresh!
      amount = tracker.payable_remaining
      raise Halt, :nothing_due unless amount.positive?

      cycle = tracker.pay!(recipient: @recipient)
      raise Halt, :nothing_due unless cycle

      entry = @expense.record!(amount: amount, recipient: @recipient, note: @note)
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
    def failure(error) = Result.new(ok: false, error: error, entry: nil, amount: nil)
end
