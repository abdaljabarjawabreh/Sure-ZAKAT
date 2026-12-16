# Walks the days from `from` to `to`, judges each against the nisab of that
# day, and lets the school's strategy (Zakat::Hawl::Strategy) move the years
# on. On a rebuild every unpaid year is worked out again: a year that starts on
# the same day again is the same record, updated in place, and recorded
# payments close the years they paid as the days are replayed.
class Zakat::Hawl::Replay
  def initialize(tracker)
    @tracker = tracker
    @user = tracker.user
    @strategy = tracker.strategy
  end

  def run(from, to, rebuild:)
    paid = @user.zakat_cycles.paid.to_a
    # Back far enough to see whether money paid on early has been held since.
    reach = paid.select { |c| c.ends_on > from }.map(&:paid_on)
    history = Zakat::WealthHistory.new(calculator, from: [ from, *reach ].min, to: to)
    were_due = rebuild ? @user.zakat_cycles.where(status: "due").pluck(:started_on, :ends_on) : []
    forget_unpaid_cycles if rebuild

    cycles = rebuild ? [] : @tracker.open_cycles
    @strategy.begin_replay(history.cash(from))

    (from..to).each do |date|
      nisab = calculator.on_prices_of(date) { calculator.threshold }
      # Paid "tomorrow" happens after moving to a time zone further west.
      paid_today = rebuild ? paid.select { |c| [ c.paid_on, to ].min == date } : []

      if paid_today.any?
        # As it happened: judge the day, close what was paid, judge it again
        # without that money.
        cycles = judge(cycles, history, date, paid - paid_today, nisab)
        cycles = close_paid(cycles, paid_today)
      end

      cycles = judge(cycles, history, date, paid, nisab)
    end

    drop_unused_cycles
    note_removed_years(were_due)
  end

  # A new running year from `date`, or an unpaid one found again. A year keeps
  # the calendar it began on.
  def start_cycle(date, lot_net: nil)
    calendar, ends_on = @began_with&.fetch(date, nil) || [ calculator.calendar, calculator.year_end(date) ]

    attributes = { started_on: date, ends_on: ends_on, calendar: calendar, madhhab: @user.zakat_settings.madhhab, status: "active", lot_net: lot_net }
    cycle = @reusable&.fetch(date, nil)&.shift
    return @user.zakat_cycles.create!(attributes) unless cycle

    cycle.restart!(ZakatCycle.column_defaults.except("id", "user_id", "zakat_dependant_id", "created_at", "updated_at").merge(attributes.stringify_keys))
    cycle
  end

  private
    def calculator = @tracker.calculator

    def judge(cycles, history, date, paid, nisab)
      wealth = [ history.raw_net(date) - Zakat::Exclusions.held(paid, history, date), 0.to_d ].max
      ending = paid.select { |c| c.paid_on < c.ends_on && c.ends_on == date }
      returning = ending.any? ? Zakat::Exclusions.held(ending, history, date - 1) : 0.to_d
      @strategy.advance(cycles, date, wealth: wealth, cash: history.cash(date), trade: history.trade(date), nisab: nisab, replay: self, returning: returning)
    end

    # Remembers years that were due before the recalculation and are not now,
    # so the user can be told.
    def note_removed_years(were_due)
      return if were_due.empty?

      kept = @user.zakat_cycles.where(status: %w[due paid]).pluck(:started_on)
      removed = were_due.reject { |started_on, _| kept.include?(started_on) }.map { |_, ends_on| ends_on }
      @user.zakat_tracking.add_removed_years(removed) if removed.any?
    end

    def forget_unpaid_cycles
      unpaid = @user.zakat_cycles.where.not(status: "paid").order(:created_at).to_a
      @began_with = unpaid.to_h { |c| [ c.started_on, [ c.calendar, c.ends_on ] ] }
      @reusable = unpaid.group_by(&:started_on)
    end

    # Unpaid years the replay did not find again.
    def drop_unused_cycles
      @reusable&.values&.flatten&.each(&:destroy!)
      @reusable = nil
    end

    # Takes out of a replay the years that a recorded payment closed. When the
    # history moved the start of that year, the payment closes the year that
    # started nearest to it, of the same kind (a due year for a payment made
    # after the year ended, a running one for an early payment), and support
    # is told which one it was.
    def close_paid(cycles, paid_today)
      paid_today.each do |payment|
        match = cycles.find { |c| c.started_on == payment.started_on } || nearest_year(cycles, payment)
        next unless match

        report_moved_year(payment, match) if match.started_on != payment.started_on
        cycles -= [ match ]
        match.destroy!
      end
      cycles
    end

    def nearest_year(cycles, payment)
      paid_early = payment.paid_on < payment.ends_on
      cycles.min_by { |c| [ c.due? == paid_early ? 1 : 0, (c.started_on - payment.started_on).abs ] }
    end

    def report_moved_year(payment, year)
      Zakat.capture_failure(
        "A recorded Zakat payment closed the nearest year: the history moved the start of the year it paid",
        source: "Zakat::Hawl::Replay#close_paid",
        family: @user.family,
        user: (@user if @user.is_a?(User)),
        payment_id: payment.id,
        paid_year_started_on: payment.started_on.iso8601,
        closed_year_started_on: year.started_on.iso8601
      )
    end
end
