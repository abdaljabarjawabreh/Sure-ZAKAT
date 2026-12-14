# The expense Sure records for Zakat the user paid from an account, or in cash: one Transaction in the
# "Zakat" category, flagged with Zakat::PAYMENT_MARKER so a later bank import of the same payment
# is linked to it instead of added twice (see Account::ProviderImportAdapter#find_zakat_payment).
#
# It records the payment in Sure. It does not transfer money.
class Zakat::PaymentExpense
  # Sent as `account_id` to pay in cash. Cash is recorded on the user's Cash account, created the
  # first time it is needed.
  CASH = "cash".freeze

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
    @account = self.class.accounts_for(user, currency).find_by(id: account_id) unless @cash
  end

  # False when the chosen account is not one the user can pay from.
  def usable? = @cash || @account.present?

  # Adds the expense and returns its entry. Call inside the transaction that marks the Zakat as paid,
  # then `sync_account_later` on the entry once it has committed.
  def record!(amount:, recipient:, note: nil)
    account = @account || cash_account
    # user_modified keeps a later bank sync from renaming or recategorising what the user paid as Zakat.
    entry = account.entries.new(
      name: "Zakat: #{recipient}", date: Date.current, amount: amount, currency: account.currency, user_modified: true,
      notes: [ "Zakat paid to #{recipient}", note ].compact.join(". "), entryable_type: "Transaction",
      entryable_attributes: { category_id: category.id, extra: { Zakat::PAYMENT_MARKER => true } }
    )
    entry.save!
    entry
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
      self.class.cash_accounts_for(@user, @currency).order(:created_at).first || Account.create_and_sync(
        { family: @user.family, owner: @user, name: I18n.t("zakat.donation.cash_account_name"), balance: 0,
          currency: @currency, accountable_type: "Depository", subtype: "cash", accountable_attributes: {} },
        skip_initial_sync: true
      )
    end
end
