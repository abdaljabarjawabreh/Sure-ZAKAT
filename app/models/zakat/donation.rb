# Pays the Zakat owed now to a recipient the user names, from one of the user's accounts or in cash: records
# the money as an expense (Zakat::PaymentExpense) and marks the cycles as paid, together or not at all.
#
# The amount is never taken from the request. The dialog's signed review token says which payment the
# user reviewed (Zakat::PaymentReview); under the user's lock the payment is worked out again, and
# recorded only if it is that one. Otherwise nothing is written and the user reviews the new figures.
#
# This records the payment. It does not transfer money.
class Zakat::Donation
  CASH = Zakat::PaymentExpense::CASH

  # A plain error, not ActiveRecord::Rollback: the transaction block would swallow that one silently.
  Halt = Class.new(StandardError)

  Result = Data.define(:ok, :error, :entry, :amount) do
    def ok? = ok
  end

  def initialize(user:, recipient:, account_id:, note: nil, review_token: nil)
    @user = user
    @reviewed = Zakat::PaymentReview.reviewed(review_token, user)
    @recipient = recipient.to_s.strip.first(200)
    @note = note.to_s.strip.first(200).presence
    @account_id = account_id
  end

  def self.accounts_for(user, currency = Zakat::Calculator.new(user).currency) = Zakat::PaymentExpense.accounts_for(user, currency)

  def self.cash_accounts_for(user, currency = Zakat::Calculator.new(user).currency) = Zakat::PaymentExpense.cash_accounts_for(user, currency)

  def call
    return failure(:no_recipient) if @recipient.blank?
    return failure(:no_account) if @account_id.blank?
    return failure(:review_required) unless @reviewed

    entry = nil
    amount = nil
    # Account validation can fail after credit allocation. Roll back those
    # writes even when a caller already has an open transaction.
    Account.transaction(requires_new: true) do
      # The user's lock is the one every Zakat payment write takes (Tracker#pay!, PaymentForm), so
      # a second request waits here and then sees what the first recorded.
      @user.with_lock do
        tracker = Zakat::Tracker.new(@user)
        tracker.refresh!
        review = Zakat::PaymentReview.new(@user, tracker)
        raise Halt, :nothing_due unless review.payable?
        raise Halt, :stale_review unless review.matches?(@reviewed)

        amount = review.remaining
        cycle = tracker.pay!(recipient: @recipient, parts: review.parts)
        raise Halt, :nothing_due unless cycle

        expense = Zakat::PaymentExpense.new(user: @user, account_id: @account_id, currency: review.currency)
        entry = expense.record!(amount: amount, recipient: @recipient, note: @note)
        cycle.update!(snapshot: (cycle.snapshot || {}).merge("recipient" => { "name" => @recipient }, "note" => @note, "entry_id" => entry.id))
      end
    end

    entry.sync_account_later
    Result.new(ok: true, error: nil, entry: entry, amount: amount)
  rescue Zakat::PaymentExpense::AccountUnavailable
    failure(:no_account)
  rescue Halt => e
    failure(e.message.to_sym)
  rescue ActiveRecord::RecordInvalid
    failure(:invalid)
  end

  private
    def failure(error) = Result.new(ok: false, error: error, entry: nil, amount: nil)
end
