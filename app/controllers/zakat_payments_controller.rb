class ZakatPaymentsController < ApplicationController
  include ZakatEnabled
  require_zakat_flag :planning

  before_action :set_tracker, only: %i[new create]
  before_action :set_payment, only: %i[pay show destroy]

  def new
    @tracker.refresh!
    amount = @tracker.remaining_due.positive? ? @tracker.remaining_due : nil
    @form = build_form(amount: amount, date: Date.current, status: params[:status].presence_in(ZakatPayment::STATUSES) || "paid")
  end

  def create
    @form = build_form(form_params)
    if @form.save
      redirect_to zakat_path(tab: "payments"), notice: t(".saved")
    else
      render :new, status: :unprocessable_entity
    end
  end

  # A planned payment that has now been given.
  def pay
    if @payment.payment_method == "money" && (error = expense_error(@payment.amount, @payment.currency))
      return redirect_to zakat_path(tab: "payments"), alert: t("zakat.donate.#{error}")
    end

    error = nil
    entry = nil
    Current.user.with_lock do
      @payment.lock!
      next if @payment.paid?

      @tracker = Zakat::Tracker.new(Current.user)
      @tracker.refresh!

      error = Zakat::Payments::Form.advance_error(@tracker, @tracker.calculator.convert(@payment.amount, @payment.currency))
      next if error

      @payment.update!(status: "paid", paid_on: Date.current)
      if @payment.payment_method == "money"
        entry = add_expense!(@payment.amount, @payment.currency)
        @payment.update!(recipient: paid_to, note: params.fetch(:note, @payment.note).to_s.strip.first(200).presence,
                         entry: entry, expense_digest: Zakat::Payments::Reversal.digest(entry))
      end
      @tracker.refresh!
    end
    entry&.sync_account_later
    redirect_to zakat_path(tab: "payments"), error ? { alert: error } : { notice: t(".paid") }
  end

  def show
    show_reversal(@payment, zakat_payment_path(@payment))
  end

  def destroy
    return redirect_to zakat_path(tab: "payments"), alert: t(".used") if @payment.used?

    reverse_payment(@payment)
    redirect_to zakat_path(tab: "payments"), notice: t(".removed")
  end

  private
    def set_tracker
      @tracker = Zakat::Tracker.new(Current.user)
    end

    def set_payment
      @payment = Current.user.zakat_payments.find(params[:id])
    end

    def build_form(attributes)
      Zakat::Payments::Form.new(attributes).tap do |form|
        form.holder = Current.user
        form.tracker = @tracker
      end
    end

    def form_params
      params.require(:zakat_payment).permit(:amount, :recipient, :recipient_category, :payment_method, :account_id, :import_choice, :status, :date, :instalments, :note)
    end
end
