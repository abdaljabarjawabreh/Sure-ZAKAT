# The expense Sure records for Zakat the user paid from an account, or in cash: one Transaction in the
# "Zakat" category, flagged with Zakat::PAYMENT_MARKER so a later bank import of the same payment
# is linked to it instead of added twice (see Account::ProviderImportAdapter#find_zakat_payment).
#
# It records the payment in Sure. It does not transfer money.
class Zakat::Payments::Expense
  # Sent as `account_id` to pay in cash. Cash is recorded on the user's Cash account, created the
  # first time it is needed.
  CASH = "cash".freeze
  # Violet, from Sure's own category palette.
  CATEGORY_COLOR = Category::COLORS.fetch(8)
  AccountUnavailable = Class.new(StandardError)

  # Accounts money can be paid from: writable, open, in the given currency.
  def self.accounts_for(user, currency)
    user.accessible_accounts.writable_by(user).visible.where(accountable_type: "Depository", currency: currency)
  end

  # The Cash accounts among those: where a cash payment goes when there is one.
  def self.cash_accounts_for(user, currency)
    accounts_for(user, currency).where(accountable_id: Depository.where(subtype: "cash").select(:id))
  end

  def initialize(user:, account_id:, currency:)
    @user = user
    @currency = currency
    @cash = account_id.to_s == CASH
    @account_id = account_id.to_s
  end

  # False when the chosen account is not one the user can pay from.
  def usable? = @cash || self.class.accounts_for(@user, @currency).exists?(id: @account_id)

  # Adds the expense and returns its entry. Call inside the transaction that marks the Zakat as paid,
  # then `sync_account_later` on the entry once it has committed.
  def record!(amount:, recipient:, note: nil, date: Date.current)
    account = @cash ? cash_account : locked_account(@account_id)
    # user_modified keeps a later bank sync from renaming or recategorising what the user paid as Zakat.
    entry = account.entries.new(
      name: I18n.t("zakat.expense.name", recipient: recipient), date: date, amount: amount, currency: account.currency, user_modified: true,
      notes: [ I18n.t("zakat.expense.notes", recipient: recipient), note ].compact.join(". "), entryable_type: "Transaction",
      entryable_attributes: { category_id: category.id, extra: { Zakat::PAYMENT_MARKER => true } }
    )
    entry.save!
    entry
  end

  # The bank may already have imported this payment. Return choices for
  # explicit confirmation, limited to the account locked for this write.
  def imported_matches(amount:, date:)
    return [] if @cash

    window = Account::ProviderImportAdapter::SCHEDULED_MATCH_WINDOW_DAYS
    lock_source!.entries.where(entryable_type: "Transaction", amount: amount, currency: @currency,
      date: (date - window)..(date + window), excluded: false, parent_entry_id: nil)
      .where.not(external_id: nil)
      .where.not(id: ZakatPayment.where.not(entry_id: nil).select(:entry_id))
      .where.not(id: ZakatFitrPayment.where.not(entry_id: nil).select(:entry_id))
      .order(:date, :id).lock
      .reject { |row| row.entryable.transfer? || row.child_entries.exists? || row.entryable.extra.to_h[Zakat::PAYMENT_MARKER] }
  end

  def lock_source! = locked_account(@account_id)

  private
    # The account picker uses DISTINCT and a left join, which cannot be locked
    # directly. Lock the source and, for a shared account, its permission row.
    def locked_account(id)
      account = @user.family.accounts.visible.where(accountable_type: "Depository", currency: @currency).lock.find_by(id: id)
      raise AccountUnavailable unless account
      return account if account.owner_id == @user.id

      share = account.account_shares.lock.find_by(user_id: @user.id)
      raise AccountUnavailable unless share&.can_edit?

      account
    end

    # Its own category, so the cash flow and budgets show Zakat as a line of its own.
    def category
      family = @user.family
      family.categories.find_by(name: I18n.t("zakat.category_name")) ||
        family.categories.create!(name: I18n.t("zakat.category_name"), color: CATEGORY_COLOR, lucide_icon: "hand-heart")
    end

    # The user's Cash account, or a new one. It starts empty: a payment takes it below zero, which
    # Zakat reads as nothing (see Zakat::Calculator#deposit_counted) rather than as less wealth.
    def cash_account
      existing = self.class.cash_accounts_for(@user, @currency).order(:created_at).first
      return locked_account(existing.id) if existing

      Account.create_and_sync(
        { family: @user.family, owner: @user, name: I18n.t("zakat.donation.cash_account_name"), balance: 0,
          currency: @currency, accountable_type: "Depository", subtype: "cash", accountable_attributes: {} },
        skip_initial_sync: true
      )
    end
end
