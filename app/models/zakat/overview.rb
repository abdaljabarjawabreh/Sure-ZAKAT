# Everything the Zakat page shows for one user, read from their accounts and the
# years already worked out (Zakat::Refresh keeps those up to date). Nothing is
# written here, so the page can poll for fresh figures as often as it likes.
class Zakat::Overview
  TABS = %w[overview animals payments scenario family logs].freeze
  # The experimental part each tab belongs to.
  TAB_FLAGS = { "animals" => "livestock", "payments" => "planning", "scenario" => "planning", "family" => "family" }.freeze

  attr_reader :user, :calculator, :tracker

  # `tab` is the tab asked for; `scenario` the what-if form's values.
  def initialize(user, tab: nil, scenario: {})
    @user = user
    @calculator = Zakat::Calculator.new(user)
    @tracker = Zakat::Tracker.new(user, calculator: @calculator)
    @requested_tab = tab
    @scenario_values = scenario
  end

  def settings = user.zakat_settings

  def insights = @insights ||= Zakat::Insights.new(calculator)
  def cycles = @cycles ||= tracker.open_cycles
  def cycle = @cycle ||= tracker.open_cycle
  def due_years = cycles.select(&:due?)
  def expected_amount = @expected_amount ||= tracker.expected_amount

  # A forecast spans all eligible running years. Only unused credit after
  # settling completed years can reduce it.
  def forecast = @forecast ||= tracker.forecast

  def money_status
    return :paused if tracker.held?
    return :due if remaining_due.positive?
    return :empty if calculator.accounts.empty? && cycle.nil?
    return :unavailable unless calculator.threshold
    return :covered if expected_amount.positive? && forecast.zero?
    return :running if cycle
    return :below unless calculator.nisab_reached?

    :waiting
  end

  # When the first running year ends, shown beside the forecast on the dashboard.
  def next_year_end = cycles.reject(&:due?).map(&:ends_on).min

  def dashboard_amount
    return unless cycle && %i[due running].include?(money_status)

    amount = remaining_due.positive? ? remaining_due : forecast
    Money.new(amount, calculator.currency) if amount.positive?
  end

  # --- Payment ---

  def remaining_due = @remaining_due ||= tracker.remaining_due
  def payable = @payable ||= tracker.payable_remaining
  def early_only = remaining_due.zero?
  def optional_early_amount = [ payable - remaining_due, 0.to_d ].max
  def mixed_payment = remaining_due.positive? && optional_early_amount.positive?

  # The day paying early opens, when nothing can be paid yet only because it is too early.
  def early_payment_on
    return unless payable.zero? && cycle && calculator.nisab_reached? && expected_amount > tracker.advance_credit
    return if calculator.rules.early_payment_allowed?(cycle.days_left)

    cycle.ends_on - calculator.rules.early_payment_days
  end

  # --- Records ---

  def payments = user.zakat_cycles.paid.logged.newest_first

  def kind_payments
    user.zakat_kind_payments.newest_first.select { |p| settings.flag_enabled?(p.kind == "crop" ? "crops" : "livestock") }
  end

  def zakat_payments
    @zakat_payments ||= user.zakat_payments.order(Arel.sql("COALESCE(paid_on, planned_on) DESC"), created_at: :desc).to_a
  end

  def fitr = @fitr ||= Zakat::Fitr.new(user)

  def fitr_payments
    return ZakatFitrPayment.none unless settings.family_enabled?

    user.zakat_fitr_payments.order(paid_on: :desc, name: :asc)
  end

  # --- Other parts ---

  def herd_tracker = @herd_tracker ||= Zakat::HerdTracker.new(user, calculator: calculator)
  def herds = @herds ||= herd_tracker.cards
  def schedule = @schedule ||= Zakat::Schedule.new(user, tracker: tracker)
  def people = @people ||= Zakat::People.new(user, tracker: tracker)
  def scenario = @scenario ||= Zakat::Scenario.new(user, tracker: tracker, **@scenario_values)

  # --- Tabs ---

  def tabs = @tabs ||= TABS.select { |tab| TAB_FLAGS[tab].nil? || settings.flag_enabled?(TAB_FLAGS[tab]) }
  def active_tab = @requested_tab.presence_in(tabs) || "overview"
end
