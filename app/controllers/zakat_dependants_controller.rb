class ZakatDependantsController < ApplicationController
  include ZakatEnabled
  require_zakat_flag :family

  before_action :set_dependant, only: %i[edit update destroy pay archive]

  def new
    @dependant = Current.user.zakat_dependants.new(relation: "child", minor: true)
  end

  def create
    @dependant = Current.user.zakat_dependants.new(dependant_params)
    save_with_accounts(:new, t(".saved"))
  end

  def edit
  end

  def update
    @dependant.assign_attributes(dependant_params)
    save_with_accounts(:edit, t(".saved"))
  end

  def destroy
    if @dependant.destroy
      redirect_to zakat_path(tab: "family"), notice: t(".removed")
    else
      redirect_to zakat_path(tab: "family"), alert: t(".has_history", name: @dependant.name)
    end
  end

  # Hides the person and stops their years; the records and accounts stay with them.
  def archive
    @dependant.update!(archived: true)
    redirect_to zakat_path(tab: "family"), notice: t(".archived")
  end

  # Records the Zakat on this person's money as paid, with its expense.
  def pay
    entry = nil
    Current.user.with_lock do
      @dependant.with_lock do
        tracker = Zakat::Tracker.new(@dependant)
        tracker.refresh!
        reviewed = Zakat::Payments::Review.reviewed(params[:review_token], @dependant)
        review = Zakat::Payments::Review.for_payment(@dependant, tracker, include_early: reviewed&.early&.positive?)
        return redirect_to zakat_path(tab: "family"), alert: t("zakat.donate.incomplete") if review.held?
        if @dependant.archived? || @dependant.exempt? || !review.payable? || !review.matches?(reviewed)
          raise Zakat::Payments::Review::Changed
        end
        if (error = expense_error(review.remaining, review.currency))
          return redirect_to zakat_path(tab: "family"), alert: t("zakat.donate.#{error}")
        end

        paid = tracker.pay!(recipient: paid_to, parts: review.parts)
        raise Zakat::Payments::Review::Changed unless paid

        entry = add_expense!(review.remaining, review.currency)
        paid.link_expense!(entry) if entry && paid.is_a?(ZakatPayment)
      end
    end

    entry.sync_account_later
    redirect_to zakat_path(tab: "family"), notice: t(".paid")
  end

  private
    def set_dependant
      @dependant = Current.user.zakat_dependants.find(params[:id])
    end

    def save_with_accounts(form, message)
      if @dependant.save
        @dependant.assign_accounts(params.dig(:zakat_dependant, :account_ids))
        # Moving accounts between people changes whose wealth they count in.
        Zakat::Refresh.call(Current.user)
        redirect_to zakat_path(tab: "family"), notice: message
      else
        render form, status: :unprocessable_entity
      end
    end

    def dependant_params
      params.require(:zakat_dependant).permit(:name, :relation, :minor, :adult_since, :pays_fitr)
    end
end
