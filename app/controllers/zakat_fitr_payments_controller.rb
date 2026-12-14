class ZakatFitrPaymentsController < ApplicationController
  include ZakatEnabled
  require_zakat_flag :family

  # One person when `person` is given, otherwise everyone not paid for yet.
  # Paid by value, Fitr is an expense like any payment. Paid as food there is no amount, so none is added.
  def create
    fitr = Zakat::Fitr.new(Current.user)
    key = params[:person].presence
    value = fitr.value_each && fitr.value_each * fitr.unpaid.count { |person| key.nil? || person.key == key }
    if (error = expense_error(value, fitr.currency))
      return redirect_to zakat_path(tab: "family"), alert: t("zakat.donate.#{error}")
    end

    entry = nil
    count = Account.transaction do
      paid = fitr.pay!(key)
      entry = add_expense!(value, fitr.currency) if paid.positive?
      paid
    end
    entry&.sync_account_later
    redirect_to zakat_path(tab: "family"), count.positive? ? { notice: t(".paid", count: count) } : { alert: t(".nothing_due") }
  end

  def destroy
    Zakat::Fitr.new(Current.user).undo!(params[:id])
    redirect_to zakat_path(tab: "family"), notice: t(".undone")
  end
end
