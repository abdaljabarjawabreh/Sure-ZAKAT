class ZakatFitrPaymentsController < ApplicationController
  include ZakatEnabled
  require_zakat_flag :family

  # One person when `person` is given, otherwise everyone not paid for yet.
  def create
    count = Zakat::Fitr.new(Current.user).pay!(params[:person].presence)
    redirect_to zakat_path(tab: "family"), count.positive? ? { notice: t(".paid", count: count) } : { alert: t(".nothing_due") }
  end

  def destroy
    Zakat::Fitr.new(Current.user).undo!(params[:id])
    redirect_to zakat_path(tab: "family"), notice: t(".undone")
  end
end
