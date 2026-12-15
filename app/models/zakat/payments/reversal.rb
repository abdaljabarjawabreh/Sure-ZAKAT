# Only an unchanged expense created by this flow may be corrected here.
# A missing fingerprint means an older payment or a linked bank transaction.
class Zakat::Payments::Reversal
  Changed = Zakat::Payments::Review::Changed
  attr_reader :payment

  def self.digest(entry)
    Digest::SHA256.hexdigest([ entry, entry.entryable ].map { |row| row.attributes.sort }.to_json)
  end

  def initialize(payment)
    @payment = payment
  end

  def fitr? = payment.is_a?(ZakatFitrPayment)
  def share = fitr? ? payment.paid_value : payment.amount
  def entry = payment.entry
  def remainder = entry.amount - share

  def correctable?
    return false unless payment.expense_digest && entry && share.to_d.positive?
    return false unless entry.currency == payment.currency && entry.entryable_type == "Transaction"
    return false if entry.statement_cleared? || !entry.unreconciled? || entry.excluded? || entry.import_locked?
    return false if entry.parent_entry_id || entry.child_entries.exists? || entry.entryable.transfer_id || entry.entryable.tags.exists?
    return false unless Zakat::Payments::Expense.accounts_for(payment.user, payment.currency).exists?(id: entry.account_id)
    return false unless payment.expense_digest == self.class.digest(entry)

    entry.amount == (fitr? ? group.sum(:paid_value) : share)
  end

  def token
    verifier.generate(state, purpose: :zakat_undo, expires_in: 1.hour)
  end

  def call(choice:, token:)
    changed_entry = nil
    payment.user.with_lock(requires_new: true) do
      payment.lock!
      raise Changed if !fitr? && payment.used?
      raise Changed unless verifier.verified(token.to_s, purpose: :zakat_undo) == state

      case choice
      when "correct"
        raise Changed unless entry
        source = Zakat::Payments::Expense.new(user: payment.user, account_id: entry.account_id, currency: payment.currency)
        source.lock_source!
        entry.entryable.lock!
        entry.lock!
        raise Changed unless correctable?

        changed_entry = entry
        if remainder.zero?
          entry.destroy!
        else
          entry.update!(amount: remainder)
          group.update_all(expense_digest: self.class.digest(entry.reload))
        end
      when "keep"
        # A genuine expense stays in the financial history.
      else
        raise Changed
      end
      payment.destroy!
    end
    changed_entry&.sync_account_later
    true
  rescue ActiveRecord::RecordNotFound, ActiveRecord::RecordNotDestroyed, ActiveRecord::RecordInvalid
    raise Changed
  end

  private
    def verifier = Rails.application.message_verifier(:zakat_undo)
    def state = [ payment.user_id, payment.id, payment.entry_id, payment.expense_digest, share.to_s, payment.updated_at.iso8601(6) ]
    def group = payment.user.zakat_fitr_payments.where(entry_id: payment.entry_id)
end
