# The figures behind the charts on the Zakat page: how close the wealth is to
# the nisab, what the wealth is made of, how it moved over the year, and what
# has been paid so far.
class Zakat::Insights
  # Colors are design tokens so the charts follow the theme.
  MIX = {
    cash: { color: "var(--color-blue-500)", icon: "banknote" },
    trading_stocks: { color: "var(--color-violet-500)", icon: "chart-line" },
    long_term_stocks: { color: "var(--color-cyan-500)", icon: "landmark" },
    for_sale: { color: "var(--color-orange-500)", icon: "car" },
    rental_income: { color: "var(--color-green-500)", icon: "building-2" },
    gold_silver: { color: "var(--color-warning)", icon: "gem" },
    crypto: { color: "var(--color-gray-400)", icon: "bitcoin" },
    money_owed: { color: "var(--color-gray-500)", icon: "handshake" }
  }.freeze

  PALETTE = %w[
    var(--color-blue-500) var(--color-violet-500) var(--color-orange-500)
    var(--color-green-500) var(--color-warning) var(--color-gray-500)
  ].freeze

  TREND_POINTS = 13

  Segment = Data.define(:id, :name, :amount, :percentage, :color, :icon)

  def initialize(calculator)
    @calculator = calculator
    @user = calculator.user
  end

  attr_reader :calculator

  def currency = calculator.currency

  def nisab_gap
    [ calculator.threshold - calculator.net_wealth, 0.to_d ].max if calculator.threshold
  end

  def paid_percent(credit, remaining)
    return 0 unless credit.positive?

    (100 * credit / (credit + remaining)).floor
  end

  # Net wealth as a share of the nisab, uncapped.
  def nisab_percent
    limit = calculator.threshold
    return 0 unless limit&.positive?

    (calculator.net_wealth / limit * 100).round
  end

  # What the counted wealth is made of, largest first.
  def mix
    @mix ||= begin
      lines = calculator.wealth_lines.select { |l| l.amount.positive? }
      total = lines.sum(&:amount)
      lines.map do |line|
        style = MIX.fetch(line.key, { color: "var(--color-gray-400)", icon: "coins" })
        Segment.new(id: line.key.to_s, name: line.name, amount: line.amount, percentage: total.positive? ? (line.amount / total * 100).round : 0,
                    color: style[:color], icon: style[:icon])
      end.sort_by { |s| -s.amount }
    end
  end

  def mix_total = mix.sum(&:amount)

  # From wealth down to net: what is added, and what comes off.
  def net_steps
    wealth = calculator.total_wealth
    steps = [
      [ :total_wealth, wealth, "var(--color-blue-500)" ],
      [ :debts, -calculator.debts, "var(--color-destructive)" ],
      [ :already_paid, -calculator.excluded_amount, "var(--color-warning)" ],
      [ :net_wealth, calculator.net_wealth, "var(--color-success)" ]
    ]
    steps.reject { |key, amount, _| amount.zero? && !%i[total_wealth net_wealth].include?(key) }.map do |key, amount, color|
      { key: key, amount: amount, color: color, percent: wealth.positive? ? [ (amount.abs / wealth * 100).round, 100 ].min : 0 }
    end
  end

  # Net wealth against the nisab over the last year, as points for the chart.
  def trend
    @trend ||= begin
      today = Date.current
      from = today - calculator.hawl_days
      paid = @user.zakat_cycles.paid.to_a
      reach = paid.select { |c| c.ends_on > from }.map(&:paid_on)
      history = Zakat::WealthHistory.new(calculator, from: [ from, *reach ].min, to: today)
      dates = (0...TREND_POINTS).map { |i| from + (calculator.hawl_days * i / (TREND_POINTS - 1)) }
      wealth = dates.map { |d| [ history.raw_net(d) - Zakat::Exclusions.held(paid, history, d), 0.to_d ].max }
      nisab = calculator.nisab

      series = [ { name: I18n.t("zakat.insights.net_wealth"), color: "var(--color-success)", values: points(dates, wealth) } ]
      series << { name: I18n.t("zakat.insights.nisab"), color: "var(--color-warning)", values: points(dates, dates.map { nisab }) } if nisab
      { granularity: "month", series: series }
    end
  end

  # --- Payments -----------------------------------------------------------

  def payments
    @payments ||= @user.zakat_cycles.paid.logged.order(:paid_on).to_a
  end

  def paid_totals
    payments.group_by(&:currency).transform_values do |cycles|
      cycles.sum { |cycle| (cycle.snapshot["total_amount"] || cycle.paid_amount).to_d }
    end
  end

  def total_paid
    payments.sum { |c| (c.snapshot["total_amount"] || c.paid_amount).to_d }
  end

  # Running total of what has been paid, one point per payment.
  def paid_trend
    running = 0.to_d
    values = payments.map do |c|
      running += (c.snapshot["total_amount"] || c.paid_amount).to_d
      { date: c.paid_on.iso8601, label: I18n.l(c.paid_on, format: :long), short_label: I18n.l(c.paid_on, format: "%b %-d"), value: running.to_f }
    end
    { granularity: "month", series: [ { name: I18n.t("zakat.insights.paid_total"), color: "var(--color-success)", values: values } ] }
  end

  # What the payments were made on, across every payment.
  def paid_mix
    totals = Hash.new(0.to_d)
    payments.each { |c| c.snapshot.fetch("lines", []).each { |l| totals[l["name"]] += l["amount"].to_d } }
    total = totals.values.sum
    totals.select { |_, amount| amount.positive? }.sort_by { |_, amount| -amount }.each_with_index.map do |(name, amount), index|
      Segment.new(id: "paid_#{index}", name: name, amount: amount, percentage: total.positive? ? (amount / total * 100).round : 0,
                  color: PALETTE[index % PALETTE.size], icon: "coins")
    end
  end

  private
    def points(dates, values)
      dates.zip(values).map do |date, value|
        { date: date.iso8601, label: I18n.l(date, format: :long), short_label: I18n.l(date, format: "%b %-d"), value: value.to_f }
      end
    end
end
