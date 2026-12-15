class ZakatController < ApplicationController
  include ZakatEnabled

  TABS = %w[overview animals payments scenario family logs].freeze
  # The experimental part each tab belongs to.
  TAB_FLAGS = { "animals" => "livestock", "payments" => "planning", "scenario" => "planning", "family" => "family" }.freeze
  # The same for the "why" pages about one.
  WHY_FLAGS = { "livestock" => "livestock", "crops" => "crops", "fitr" => "family" }.freeze

  require_zakat_flag :planning, only: %i[scenario calendar]

  def show
    @calculator = Zakat::Calculator.new(Current.user)
    @tracker = Zakat::Tracker.new(Current.user, calculator: @calculator)
    @tracker.refresh!
    warn_of_removed_years
    @insights = Zakat::Insights.new(@calculator)
    @cycles = @tracker.open_cycles
    @cycle = @tracker.open_cycle
    @due_years = @cycles.select(&:due?)
    @expected_amount = @tracker.expected_amount
    set_payment_state(@tracker)
    if @payable.zero? && @cycle && !@calculator.rules.early_payment_allowed?(@cycle.days_left) &&
        @calculator.nisab_reached? && @expected_amount > @tracker.advance_credit
      @early_payment_on = @cycle.ends_on - @calculator.rules.early_payment_days
    end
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
    return head(:not_found) unless @explanation.known?

    if @explanation.key == :money_due
      @tracker = Zakat::Tracker.new(Current.user, calculator: @explanation.calculator)
      @tracker.refresh!
    end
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

  # Record a payment already given, including any eligible early amount. The dialog carries a signed
  # token for the figures it shows, so the payment is only recorded if they are still the current ones.
  def donation
    prepare_payment_dialog
    redirect_to zakat_path, alert: t("zakat.pay.nothing_due") unless @payable.positive?
  end

  # Records the Zakat as paid to the named recipient, from the chosen account or in cash.
  def donate
    result = Zakat::Donation.new(
      user: Current.user, recipient: params[:recipient], account_id: params[:account_id], note: params[:note],
      review_token: params[:review_token]
    ).call

    if result.ok?
      redirect_to zakat_path(tab: "logs"), notice: t(".paid", name: params[:recipient].to_s.strip.first(200))
    elsif %i[review_required stale_review].include?(result.error) || (result.error == :no_account && params[:account_id].present?)
      review_payment_again
    else
      redirect_to zakat_path, alert: t(".#{result.error}")
    end
  end

  # The dialog for recording one payment other than the Zakat on your own money: a crop, a family
  # member, Fitr or a planned instalment. Everything shown is worked out here, not taken from the request.
  def record
    @target = record_target(params[:kind].to_s, params[:key].to_s)
    return redirect_to zakat_path, alert: t("zakat.pay.nothing_due") unless @target

    @accounts = Zakat::PaymentExpense.accounts_for(Current.user, @target.currency).order(:name) if @target.amount
    @cash_option = @target.amount && Zakat::PaymentExpense.cash_accounts_for(Current.user, @target.currency).none?
  end

  # Records one harvest's crop as paid. A crop is paid in kind, so there is no expense.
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
    # What `record` offers: where the form is sent, and what is being paid. `amount` is nil when paid in kind.
    RecordTarget = Data.define(:title, :name, :url, :amount, :currency, :in_kind)

    def record_target(kind, key)
      user = Current.user
      currency = user.family.currency
      case kind
      when "dependant"
        return unless user.zakat_family_enabled?

        person = user.zakat_dependants.find_by(id: key)
        tracker = person && !person.archived? && !person.exempt? && Zakat::Tracker.new(person)
        return unless tracker

        tracker.refresh!
        review = Zakat::PaymentReview.new(person, tracker)
        @review_token = review.token
        @family_review = review
        @early_only = review.due_remaining.zero?
        @missing_currencies = tracker.calculator.unconverted_currencies
        amount = review.remaining
        RecordTarget.new(t("zakat.record.title"), person.name, pay_zakat_dependant_path(person), amount, tracker.calculator.currency, nil) if amount.positive?
      when "instalment"
        return unless user.zakat_planning_enabled?

        payment = user.zakat_payments.find_by(id: key, status: "planned")
        return unless payment

        @planned_payment = payment
        goods = payment.payment_method == "goods"
        name = payment.recipient.presence || t("zakat.payment_row.no_recipient")
        in_kind = t("zakat.payment_methods.goods") if goods
        RecordTarget.new(t("zakat.record.title"), name, pay_zakat_payment_path(payment), goods ? nil : payment.amount, payment.currency, in_kind)
      when "fitr"
        return unless user.zakat_family_enabled?

        fitr = Zakat::Fitr.new(user)
        selected = key == "all" ? nil : key
        chosen = fitr.selection(selected)
        return if chosen.empty?

        @review_token = fitr.review_token(selected, chosen)

        url = zakat_fitr_payments_path(key == "all" ? {} : { person: key })
        name = chosen.map(&:name).to_sentence
        value = fitr.value_each && fitr.value_each * chosen.size
        RecordTarget.new(t("zakat.record.title"), name, url, value, fitr.currency, (value ? nil : t("zakat.show.crop_kg", kg: helpers.zakat_kilos(fitr.kilos_each * chosen.size))))
      when "crop"
        harvest = Zakat::Calculator.new(user).harvests.find { |h| h.account.id == key && h.owed? }
        RecordTarget.new(t("zakat.record.title"), harvest.account.name, pay_crop_zakat_path(account_id: key), nil, currency, t("zakat.show.crop_kg", kg: helpers.zakat_kilos(harvest.due_kg))) if harvest
      end
    end

    # What the payment dialog shows, worked out here and sealed in the token it sends back.
    # `entered` is what the user had typed when the figures changed, so they keep it.
    def prepare_payment_dialog(entered: {})
      calculator = Zakat::Calculator.new(Current.user)
      tracker = Zakat::Tracker.new(Current.user, calculator: calculator)
      tracker.refresh!
      @review = Zakat::PaymentReview.new(Current.user, tracker)
      @review_token = @review.token
      @missing_currencies = calculator.unconverted_currencies
      @payable = @review.remaining
      @remaining_due = @review.due_remaining
      @early_only = @remaining_due.zero?
      @mixed_payment = @remaining_due.positive? && @payable > @remaining_due
      @currency = calculator.currency
      @accounts = Zakat::Donation.accounts_for(Current.user, @currency).order(:name)
      # Paying in cash is offered until there is a Cash account to choose from the list.
      @cash_option = Zakat::Donation.cash_accounts_for(Current.user, @currency).none?
      @entered = entered
      choice = entered[:account_id].to_s
      available = @accounts.map { |account| account.id.to_s } + (@cash_option ? [ Zakat::Donation::CASH ] : [])
      @account_unavailable = choice.present? && !available.include?(choice)
      @selected_account = choice if available.include?(choice)
    end

    # The figures changed since the dialog was opened, or its token is missing or no longer valid:
    # nothing was recorded. Shows the dialog again with the current figures and what was typed.
    def review_payment_again
      reviewed = Zakat::PaymentReview.reviewed(params[:review_token], Current.user)
      prepare_payment_dialog(entered: { recipient: params[:recipient].to_s.strip.first(200), note: params[:note].to_s.strip.first(200), account_id: params[:account_id] })
      return redirect_to zakat_path, alert: t("zakat.pay.nothing_due") unless @payable.positive?

      @reviewed = reviewed
      # A token that is still good means only the chosen account was refused: say that, not that the figures changed.
      @change = reviewed.nil? ? :expired : (@review.change_from(reviewed) unless @review.matches?(reviewed))
      respond_to do |format|
        format.turbo_stream do
          dialog = render_to_string(template: "zakat/donation", formats: [ :html ], layout: false)
          render turbo_stream: turbo_stream.replace("modal", html: dialog.html_safe), status: :unprocessable_entity
        end
        format.html { redirect_to zakat_path, alert: t("zakat.donate.stale") }
      end
    end

    def set_payment_state(tracker)
      @remaining_due = tracker.remaining_due
      @payable = tracker.payable_remaining
      @early_only = @remaining_due.zero?
      @mixed_payment = @remaining_due.positive? && @payable > @remaining_due
    end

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
