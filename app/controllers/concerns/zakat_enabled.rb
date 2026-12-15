# For pages that only exist once Zakat is switched on in Settings > Preferences.
module ZakatEnabled
  extend ActiveSupport::Concern

  included do
    before_action :require_zakat_enabled!

    # Nothing was recorded. The stored years are brought up to date, so the dialog
    # opened again shows the figures the next check expects.
    rescue_from Zakat::Payments::Review::Changed do
      Zakat::Refresh.call(Current.user)
      tab = is_a?(ZakatPaymentsController) ? "payments" : "family"
      redirect_to zakat_path(tab: tab), alert: t("zakat.safety.changed")
    end

    rescue_from Zakat::Payments::Expense::AccountUnavailable do
      redirect_to zakat_path, alert: t("zakat.donation.account_unavailable")
    end
  end

  class_methods do
    # Pages of an experimental part do not exist while it is switched off.
    def require_zakat_flag(flag, **options)
      before_action(**options) { head :not_found if Current.user.zakat_settings.enabled? && !Current.user.zakat_settings.flag_enabled?(flag) }
    end
  end

  private
    def show_reversal(payment, url)
      @undo = Zakat::Payments::Reversal.new(payment)
      @url = url
      render "zakat/reversal"
    end

    def reverse_payment(payment)
      Zakat::Payments::Reversal.new(payment).call(choice: params[:choice], token: params[:undo_token])
    end

    def require_zakat_enabled!
      redirect_to settings_preferences_path unless Current.user.zakat_settings.enabled?
    end

    # Every payment is recorded the same way as "Pay Zakat": who it went to, and where it was paid from
    # (an account or cash), which adds the expense. Something paid in kind has no amount, so no expense.
    def expense_error(amount, currency)
      return unless amount.to_d.positive?
      return :no_recipient if params[:recipient].to_s.strip.blank?

      :no_account unless Zakat::Payments::Expense.new(user: Current.user, account_id: params[:account_id], currency: currency).usable?
    end

    def paid_to = params[:recipient].to_s.strip.first(200)

    # Adds the expense for a payment just marked as paid. Call inside the transaction that marks it.
    def add_expense!(amount, currency)
      return unless amount.to_d.positive?

      Zakat::Payments::Expense.new(user: Current.user, account_id: params[:account_id], currency: currency)
        .record!(amount: amount, recipient: paid_to, note: params[:note].to_s.strip.first(200).presence)
    end
end
