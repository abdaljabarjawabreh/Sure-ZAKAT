class ZakatFitrPaymentsController < ApplicationController
  include ZakatEnabled
  require_zakat_flag :family

  def create
    key = params[:person].presence
    entry = nil
    fitr = Zakat::Fitr.new(Current.user)
    count = fitr.pay!(key) do |chosen|
      unless chosen.any? && fitr.reviewed?(params[:review_token], key, chosen)
        raise Zakat::Payments::Review::Changed
      end

      value = fitr.value_each && fitr.value_each * chosen.size
      if (error = expense_error(value, fitr.currency))
        return redirect_to zakat_path(tab: "family"), alert: t("zakat.donate.#{error}")
      end
      entry = add_expense!(value, fitr.currency)
    end
    entry&.sync_account_later
    redirect_to zakat_path(tab: "family"), notice: t(".paid", count: count)
  end

  def show
    show_reversal(payment, zakat_fitr_payment_path(params[:id]))
  end

  def destroy
    reverse_payment(payment)
    redirect_to zakat_path(tab: "family"), notice: t(".undone")
  end

  private
    def payment
      Current.user.zakat_fitr_payments.find_by!(hijri_year: Zakat::Fitr.new(Current.user).hijri_year, person_key: params[:id])
    end
end
