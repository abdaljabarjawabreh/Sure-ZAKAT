# Pays the Zakat owed now to a recipient the user names, from one of the user's accounts or in cash: records
# the money as an expense (Zakat::Payments::Expense) and marks the cycles as paid, together or not at all.
#
# The amount is never taken from the request. The dialog's signed review token says which payment the
# user reviewed (Zakat::Payments::Review); under the user's lock the payment is worked out again, and
# recorded only if it is that one. Otherwise nothing is written and the user reviews the new figures.
# Nothing is recorded either while some money has no exchange rate (Zakat::Tracker#held?).
#
# This records the payment. It does not transfer money.
class Zakat::Payments::Donation
  CASH = Zakat::Payments::Expense::CASH

  # A plain error, not ActiveRecord::Rollback: the transaction block would swallow that one silently.
  Halt = Class.new(StandardError)

  Result = Data.define(:ok, :error, :entry, :amount) do
    def ok? = ok
  end

  def initialize(user:, recipient:, account_id:, note: nil, review_token: nil)
    @user = user
    @reviewed = Zakat::Payments::Review.reviewed(review_token, user)
    @recipient = recipient.to_s.strip.first(200)
    @note = note.to_s.strip.first(200).presence
    @account_id = account_id
  end

  def self.accounts_for(user, currency = Zakat::Calculator.new(user).currency) = Zakat::Payments::Expense.accounts_for(user, currency)

  def self.cash_accounts_for(user, currency = Zakat::Calculator.new(user).currency) = Zakat::Payments::Expense.cash_accounts_for(user, currency)

  def call
    return failure(:no_recipient) if @recipient.blank?
    return failure(:no_account) if @account_id.blank?
    return failure(:review_required) unless @reviewed

    entry = nil
    amount = nil
    # Account validation can fail after credit allocation. Roll back those
    # writes even when a caller already has an open transaction.
    Account.transaction(requires_new: true) do
      # The user's lock is the one every Zakat payment write takes (Tracker#pay!, Payments::Form), so
      # a second request waits here and then sees what the first recorded.
      @user.with_lock do
        tracker = Zakat::Tracker.new(@user)
        tracker.refresh!
        raise Halt, :incomplete if tracker.held?
        review = Zakat::Payments::Review.for_payment(@user, tracker, include_early: @reviewed.early.positive?)
        raise Halt, :nothing_due unless review.payable?
        raise Halt, :stale_review unless review.matches?(@reviewed)

        amount = review.remaining
        paid = tracker.pay!(recipient: @recipient, parts: review.parts)
        raise Halt, :nothing_due unless paid

        expense = Zakat::Payments::Expense.new(user: @user, account_id: @account_id, currency: review.currency)
        entry = expense.record!(amount: amount, recipient: @recipient, note: @note)
        # A payment ahead of the year end is a payment record; a year closed is a cycle.
        if paid.is_a?(ZakatPayment)
          paid.link_expense!(entry)
        else
          paid.update!(snapshot: (paid.snapshot || {}).merge("recipient" => { "name" => @recipient }, "note" => @note, "entry_id" => entry.id))
        end
      end
    end

    entry.sync_account_later
    Result.new(ok: true, error: nil, entry: entry, amount: amount)
  rescue Zakat::Payments::Expense::AccountUnavailable
    failure(:no_account)
  rescue Halt => e
    failure(e.message.to_sym)
  rescue ActiveRecord::RecordInvalid
    failure(:invalid)
  end

  private
    def failure(error) = Result.new(ok: false, error: error, entry: nil, amount: nil)
end
