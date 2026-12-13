class ZakatController < ApplicationController
  include ZakatEnabled

  TABS = %w[overview animals payments scenario family logs].freeze
  # The experimental part each tab belongs to.
  TAB_FLAGS = { "animals" => "livestock", "payments" => "planning", "scenario" => "planning", "family" => "family" }.freeze
  # The same for the "why" pages about one.
  WHY_FLAGS = { "livestock" => "livestock", "crops" => "crops", "fitr" => "family" }.freeze

  require_zakat_flag :planning, only: %i[scenario calendar]
  before_action :require_intention!, only: %i[pay donate pay_crop]

  def show
    @calculator = Zakat::Calculator.new(Current.user)
    @tracker = Zakat::Tracker.new(Current.user, calculator: @calculator)
    @tracker.refresh!
    warn_of_removed_years
    @insights = Zakat::Insights.new(@calculator)
    @cycles = @tracker.open_cycles
    @cycle = @tracker.open_cycle
    @due_years = @cycles.select(&:due?).map { |c| [ c, @tracker.amount_due(c) ] }
    @expected_amount = @tracker.expected_amount
    @can_pay = @tracker.payable_cycles.any?
    @payments = Current.user.zakat_cycles.paid.logged.newest_first
    @kind_payments = Current.user.zakat_kind_payments.newest_first.select { |p| flag?(p.kind == "crop" ? "crops" : "livestock") }
    @herd_tracker = Zakat::HerdTracker.new(Current.user, calculator: @calculator)
    @herd_tracker.refresh!
    @herds = @herd_tracker.cards
    @schedule = Zakat::Schedule.new(Current.user, tracker: @tracker)
    @zakat_payments = Current.user.zakat_payments.order(Arel.sql("COALESCE(paid_on, planned_on) DESC"), created_at: :desc).to_a
    @people = Zakat::People.new(Current.user, tracker: @tracker)
    @tabs = TABS.select { |tab| TAB_FLAGS[tab].nil? || flag?(TAB_FLAGS[tab]) }
    @fitr = Zakat::Fitr.new(Current.user)
    @fitr_payments = flag?("family") ? Current.user.zakat_fitr_payments.order(paid_on: :desc, name: :asc) : ZakatFitrPayment.none
    @scenario = scenario_for(@tracker)
    @active_tab = params[:tab].presence_in(@tabs) || "overview"
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.zakat"), nil ] ]
  end

  # The nisab basis, the year calendar, the debt, interest and crypto choices,
  # and an optional price typed in for each metal.
  def update
    submitted = params[:zakat]
    submitted = ActionController::Parameters.new unless submitted.is_a?(ActionController::Parameters)
    permitted = submitted.permit(
      :nisab_basis, :gold_nisab_grams, :calendar, :debt_mode, :include_interest, :crypto_status,
      :gold_price_override, :silver_price_override, :reminders, :shared_with_family, :fitr_staple, :fitr_price_per_kg,
      :animals_by_value, animal_prices: Zakat::ANIMALS_OWED
    ).to_h.symbolize_keys
    invalid = permitted.slice(:gold_price_override, :silver_price_override, :fitr_price_per_kg).reject { |_, value| valid_price?(value) }
    if permitted[:animal_prices].is_a?(Hash) && !permitted[:animal_prices].values.all? { |value| valid_price?(value) }
      invalid[:animal_prices] = permitted[:animal_prices]
    end
    Current.user.update_zakat_preferences(permitted.except(*invalid.keys))
    tab = params[:tab].presence_in(TABS)
    redirect_to (tab ? zakat_path(tab: tab) : zakat_path), alert: (t(".invalid_price") if invalid.any?)
  end

  # The rule behind one line of the page, opened in a dialog.
  def why
    flag = WHY_FLAGS[params[:item].to_s]
    return head(:not_found) if flag && !flag?(flag)

    @explanation = Zakat::Explanation.new(Current.user, params[:item].to_s, account_id: params[:account_id])
    head :not_found unless @explanation.known?
  end

  # The what-if figures, replaced as the form changes.
  def scenario
    @scenario = scenario_for(Zakat::Tracker.new(Current.user))
    render partial: "zakat/scenario_result", locals: { scenario: @scenario }
  end

  # The dates ahead as a file any calendar app can open.
  def calendar
    tracker = Zakat::Tracker.new(Current.user)
    tracker.refresh!
    Zakat::HerdTracker.new(Current.user, calculator: tracker.calculator).refresh!
    send_data Zakat::Schedule.new(Current.user, tracker: tracker).to_ical, filename: "zakat.ics", type: "text/calendar", disposition: "attachment"
  end

  # Marks the Zakat on the cycles that can be paid now as paid.
  def pay
    tracker = Zakat::Tracker.new(Current.user)
    tracker.refresh!
    if tracker.pay!
      redirect_to zakat_path(tab: "logs"), notice: t(".paid")
    else
      redirect_to zakat_path, alert: t(".nothing_due")
    end
  end

  # The "Pay Zakat" dialog: pick an organisation and the account to pay from.
  def donation
    calculator = Zakat::Calculator.new(Current.user)
    tracker = Zakat::Tracker.new(Current.user, calculator: calculator)
    tracker.refresh!
    @amount = tracker.payable_remaining
    @currency = calculator.currency
    @accounts = Zakat::Donation.accounts_for(Current.user, @currency).order(:name)
    redirect_to zakat_path, alert: t("zakat.pay.nothing_due") unless @amount.positive?
  end

  # Records the Zakat as paid to the named recipient, from the chosen account.
  def donate
    result = Zakat::Donation.new(
      user: Current.user, recipient: params[:recipient], account_id: params[:account_id], note: params[:note]
    ).call

    if result.ok?
      redirect_to zakat_path(tab: "logs"), notice: t(".paid", name: params[:recipient].to_s.strip.first(200))
    else
      redirect_to zakat_path, alert: t(".#{result.error}")
    end
  end

  # Marks one harvest's crop as paid.
  def pay_crop
    if Zakat::Calculator.new(Current.user).pay_crop!(params[:account_id].to_s)
      redirect_to zakat_path(tab: "logs"), notice: t(".paid")
    else
      redirect_to zakat_path, alert: t(".nothing_due")
    end
  end

  # Sent by the page tour once it has opened by itself, so it doesn't again.
  def tour_seen
    Current.user.mark_zakat_tour_seen!
    head :no_content
  end

  private
    def flag?(name) = Current.user.public_send(:"zakat_#{name}_enabled?")

    def scenario_for(tracker)
      submitted = params[:scenario].is_a?(ActionController::Parameters) ? params[:scenario].permit(:spend, :receive, :sell, :price) : {}
      Zakat::Scenario.new(Current.user, tracker: tracker, **submitted.to_h.symbolize_keys)
    end

    # The background refresh of the figures replaces only its own frame, so a
    # message sent with it would be lost: it waits for a full page.
    def warn_of_removed_years
      return if turbo_frame_request?

      dates = Current.user.take_zakat_removed_years
      return if dates.empty?

      flash.now[:alert] = t(".years_removed", count: dates.size, dates: dates.map { |date| helpers.format_date(date) }.to_sentence)
    end

    # Empty goes back to the live price. Anything else must be a plain positive
    # number: "1,5" would otherwise be saved as 1.
    def valid_price?(value)
      value.blank? || (value.to_s.match?(/\A\s*\d+(\.\d+)?\s*\z/) && value.to_d.positive? && value.to_d <= Zakat::MAX_METAL_PRICE)
    end
end
