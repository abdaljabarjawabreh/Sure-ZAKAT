# Keeps a user's Hawl cycles up to date.
#
# A year starts the first day the zakatable wealth reaches the nisab and runs
# for one complete lunar year (see Zakat::Calculator#year_end). A completed
# year stays `due` until paid, and the next one starts the day it ended, so
# unpaid years add up. Where debts reduce Zakat, what is still unpaid for
# earlier years of the same money comes off the later one. What happens
# on the way depends on the school (Zakat::Rules):
#
# * Hanafi: one cycle. Money received joins it, a dip below the nisab does not
#   matter, and only losing all the wealth breaks it. Zakat is due if the
#   wealth is above the nisab when the year ends.
# * Maliki, Shafi'i, Hanbali: every receipt (a salary, a gift, a sale) is a
#   "lot" with its own year from the day it arrives, so there can be several
#   cycles at once. A dip below the nisab breaks the years that are running; the
#   Maliki and Shafi'i schools judge trade goods at the year end only.
#   Spending takes from the newest lot first, so the old money keeps its year.
#
# Paying early closes a cycle and leaves the money it was paid on out of the
# calculation while it is held (see Zakat::Exclusions).
class Zakat::Tracker
  # A rise in cash smaller than this share of the nisab is taken to be growth
  # of the money already held, not a new receipt.
  RECEIPT_MINIMUM = BigDecimal("0.005")

  def initialize(user, calculator: Zakat::Calculator.new(user))
    @user = user
    @calculator = calculator
  end

  attr_reader :calculator

  def rules = calculator.rules

  # Every cycle that is still running or due, oldest first.
  def open_cycles
    @user.zakat_cycles.open.order(:started_on).to_a
  end

  # The one to show: the oldest due, otherwise the one ending first.
  def open_cycle
    cycles = open_cycles
    cycles.find(&:due?) || cycles.min_by(&:ends_on)
  end

  # Judges every day since the last time, from one year back the first time,
  # and updates the cycles. When the records of days already judged, or the
  # choices they are judged by, have changed, every unpaid year is worked out
  # again from the first tracked day.
  def refresh!
    return unless calculator.nisab

    @user.with_lock do
      evaluate
      settle_covered_years
    end
  end

  # Zakat on money owed now, on completed years only: nil when no year is open.
  def due_amount
    cycles = open_cycles
    return nil if cycles.empty?

    cycles.select(&:due?).sum(0.to_d) { |c| amount_due(c) }
  end

  def amount_due(cycle) = amount_on(cycle, cycle.matured_net.to_d)

  # --- Payments recorded (ZakatPayment) ---

  # Paid and not yet used up on a completed year, in the family currency.
  def credit
    @user.zakat_payments.with_credit.to_a.sum(0.to_d) { |p| calculator.convert(p.credit, p.currency) }
  end

  # Still to pay on completed years once that credit is counted.
  def remaining_due = [ due_amount.to_d - credit, 0.to_d ].max

  # Credit beyond what is due: Zakat paid ahead of the next year end.
  def advance_credit = [ credit - due_amount.to_d, 0.to_d ].max

  # Whether the school lets Zakat be paid ahead of the year now running: the
  # nisab must be owned, and the year end near enough.
  def advance_allowed?
    running = open_cycles.reject(&:due?).min_by(&:ends_on)
    running.present? && calculator.nisab_reached? && rules.early_payment_allowed?(running.days_left)
  end

  # What the years still running would come to if nothing changed. Not owed
  # yet. The year following an unpaid one is left to wait its turn.
  def expected_amount
    open_cycles.reject { |c| c.due? || follows_unpaid?(c) }.sum(0.to_d) { |c| expected_on(c) }
  end

  # The same for one running year.
  def expected_on(cycle)
    unpaid = unpaid_before(cycle)
    return amount_on(cycle, [ cycle.lot_net.to_d - unpaid, 0.to_d ].max) if rules.separate_receipts?
    return calculator.money_due if unpaid.zero?

    base = calculator.net_wealth - unpaid
    base < calculator.threshold ? 0.to_d : amount_on(cycle, base)
  end

  # What marking as paid would record now, early payment included.
  def payable_amount
    payment_parts.sum(0.to_d) { |_, _, amount| amount }
  end

  # The years payable now as [cycle, net, amount]: what `pay!` records, and what
  # Zakat::PaymentReview describes to the user, from one definition.
  def payment_parts
    payable_cycles.map do |cycle|
      net = payable_net(cycle)
      [ cycle, net, amount_on(cycle, net) ]
    end
  end

  # The same less what was already paid towards it.
  def payable_remaining = [ payable_amount - credit, 0.to_d ].max

  # Whether Zakat on this cycle may be paid now: once the year is complete, or
  # early where the school allows it and the nisab is owned.
  def payable?(cycle)
    return false unless payable_net(cycle).positive?
    return false if opened_by_todays_payment?(cycle)
    # The next year of money still owing is not offered for early payment.
    return false if !cycle.due? && follows_unpaid?(cycle)

    cycle.due? || (calculator.nisab_reached? && rules.early_payment_allowed?(cycle.days_left))
  end

  def payable_cycles = open_cycles.select { |c| payable?(c) }

  # Closes what can be paid as paid, recording what contributed to it; does
  # nothing when no Zakat is owed. Several
  # lots paid together are logged as one payment on the first of them.
  # `recipient` names who was given what is paid now. `parts` are the years already
  # worked out by `payment_parts`, so a caller that checked them pays exactly those.
  def pay!(recipient: nil, parts: nil)
    # Locked so that two requests at once cannot both pay the same money.
    @user.with_lock { record_payment(recipient, parts) }
  end

  # Zakat still owed for earlier years of this money, where debts reduce Zakat.
  def unpaid_before(cycle)
    return 0.to_d unless rules.deduct_debts?

    total = 0.to_d
    while (cycle = previous_year(cycle, "due"))
      total += amount_due(cycle)
    end
    total
  end

  def follows_unpaid?(cycle) = previous_year(cycle, "due").present?

  # Running receipts, the longest held first. Spending takes from the last.
  def by_receipt(cycles)
    cycles.select { |c| c.status == "active" }.sort_by { |c| received_on(c) }
  end

  # A year keeps the rate of the calendar it began on.
  def rate_for(cycle) = Zakat::MONEY_RATES.fetch(cycle.calendar)

  # Maliki and Shafi'i judge trade goods at the year end only, so a dip does
  # not break the year while trade goods are most of the wealth.
  def trade_dominant?(wealth, trade)
    rules.trade_judged_at_end? && trade.positive? && trade >= wealth - trade
  end

  private
    # Closes the completed years that recorded payments cover in full, oldest first.
    def settle_covered_years
      open_cycles.select(&:due?).each do |cycle|
        amount = amount_due(cycle)
        next unless amount.positive?
        break if credit < amount

        close([ [ cycle, payable_net(cycle), amount ] ])
      end
    end

    def evaluate
      today = Date.current
      last = @user.zakat_tracking.evaluated_on
      resume_from = [ last || today - calculator.hawl_days, today ].min
      tracked_from = @user.zakat_tracking.tracked_from || [ @user.zakat_cycles.minimum(:started_on), resume_from ].compact.min
      if (floor = judged_from)
        @user.zakat_cycles.where.not(status: "paid").where(started_on: ...floor).destroy_all
        resume_from = [ resume_from, floor ].max
        tracked_from = [ tracked_from, floor ].max
      end
      rebuild = last.present? && @user.zakat_tracking.history_fingerprint.present? &&
        @user.zakat_tracking.history_fingerprint != fingerprint(before: last)

      from = rebuild ? tracked_from : resume_from
      replay(from, today, rebuild: rebuild)

      @user.zakat_tracking.update_tracking(
        evaluated_on: today, tracked_from: tracked_from,
        fingerprint: fingerprint(before: today)
      )
    end

    # The first day that may be judged at all: a person who came of age where
    # a child owes nothing is not judged before then.
    def judged_from = @user.try(:zakat_judged_from)

    # What the past was judged on: the choices that decide what counts, and the
    # daily records. The calendar is left out (a running year keeps its own) and
    # so are typed prices, which say what a metal is worth now.
    def fingerprint(before:)
      choices = [
        @user.zakat_settings.madhhab, @user.zakat_settings.nisab_basis, @user.zakat_settings.gold_nisab_grams,
        @user.zakat_settings.debt_mode, @user.zakat_settings.include_interest?, @user.zakat_settings.crypto_status, judged_from
      ]

      "#{choices.join(",")}|#{Zakat::WealthHistory.fingerprint(calculator, before: before)}|#{entered_fingerprint(before)}"
    end

    # What is typed in rather than synced: gold and silver, animals and crops,
    # rent, what each stock is held for, and the exchange rates applied.
    def entered_fingerprint(before)
      accounts = calculator.accounts
      items = accounts.select { |a| %w[OtherAsset Property Vehicle].include?(a.accountable_type) }.filter_map do |account|
        values = account.accountable.attributes.select { |name, _| name.start_with?("zakat_") }.values
        [ account.id, account.currency, *values.map(&:to_s) ] if values.any?(&:present?)
      end
      stocks = ZakatSecurityPurpose.where(account_id: accounts.map(&:id)).order(:id)
                                   .pluck(:account_id, :security_id, :purpose, :company_pays, :dividends_amount, :dividends_outside)
      investments = accounts.select { |a| a.accountable_type == "Investment" }.map do |account|
        [ account.id, *account.accountable.attributes.select { |name, _| name.start_with?("zakat_") }.values.map(&:to_s) ]
      end
      rates = ExchangeRate.where(from_currency: accounts.map(&:currency).uniq - [ calculator.currency ], to_currency: calculator.currency, date: ...before)
                          .pick(Arel.sql("COUNT(*)"), Arel.sql("COALESCE(SUM(rate), 0)"))

      Digest::SHA256.hexdigest([ items.sort_by(&:first), stocks.map { |row| row.map(&:to_s) }, investments.sort_by(&:first), rates.map(&:to_s) ].to_json)
    end

    def replay(from, to, rebuild:)
      nisab = calculator.threshold
      paid = @user.zakat_cycles.paid.to_a
      # Back far enough to see whether money paid on early has been held since.
      reach = paid.select { |c| c.ends_on > from }.map(&:paid_on)
      history = Zakat::WealthHistory.new(calculator, from: [ from, *reach ].min, to: to)
      were_due = rebuild ? @user.zakat_cycles.where(status: "due").pluck(:started_on, :ends_on) : []
      forget_unpaid_cycles if rebuild

      cycles = rebuild ? [] : open_cycles
      @previous_cash = history.cash(from)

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

    # Remembers years that were due before the recalculation and are not now,
    # so the user can be told.
    def note_removed_years(were_due)
      return if were_due.empty?

      kept = @user.zakat_cycles.where(status: %w[due paid]).pluck(:started_on)
      removed = were_due.reject { |started_on, _| kept.include?(started_on) }.map { |_, ends_on| ends_on }
      @user.zakat_tracking.add_removed_years(removed) if removed.any?
    end

    def judge(cycles, history, date, paid, nisab)
      wealth = [ history.raw_net(date) - Zakat::Exclusions.held(paid, history, date), 0.to_d ].max
      return advance_lots(cycles, date, wealth, history.cash(date), history.trade(date), nisab) if rules.separate_receipts?

      advance_single(cycles, date, wealth, nisab)
    end

    # The unpaid years are worked out again. Each keeps its calendar, and a
    # year that starts on the same day again is the same record, updated in
    # place, so its id does not change.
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
        source: "Zakat::Tracker#close_paid",
        family: @user.family,
        user: (@user if @user.is_a?(User)),
        payment_id: payment.id,
        paid_year_started_on: payment.started_on.iso8601,
        closed_year_started_on: year.started_on.iso8601
      )
    end

    def record_payment(recipient, parts)
      parts ||= payment_parts
      return nil if parts.empty?

      close(parts, recipient: recipient)
      refresh!
      parts.first.first
    end

    # Marks the years paid: first with the credit there is, the rest recorded
    # as one payment made today.
    def close(parts, recipient: nil)
      total_net = parts.sum { |_, net, _| net }
      total_amount = parts.sum { |_, _, amount| amount }
      snapshot = snapshot_for(total_net, total_amount, parts)
      snapshot["payments"] = use_payments(total_amount, recipient)

      parts.each_with_index do |(cycle, net, amount), index|
        cycle.update!(
          status: "paid", paid_on: Date.current, paid_amount: amount, paid_net: net, currency: calculator.currency,
          snapshot: index.zero? ? snapshot : { "grouped" => true }
        )
      end
    end

    # Uses up credit for `amount`, oldest payment first, and returns what was
    # used as [{ recipient, category, amount, paid_on }] for the record.
    def use_payments(amount, recipient)
      used = @user.zakat_payments.with_credit.order(:paid_on, :created_at).filter_map do |payment|
        rate = calculator.convert(1, payment.currency)
        next unless amount.positive? && rate.positive?

        part = [ payment.credit * rate, amount ].min
        amount -= part
        payment.update!(applied: part == payment.credit * rate ? payment.amount : [ payment.applied + part / rate, payment.amount ].min)
        payment_record(payment, part)
      end
      if amount.positive?
        rest = @user.zakat_payments.create!(status: "paid", amount: amount, applied: amount, currency: calculator.currency, paid_on: Date.current, recipient: recipient)
        used << payment_record(rest, amount)
      end
      used
    end

    def payment_record(payment, amount)
      { "recipient" => payment.recipient, "category" => payment.recipient_category, "method" => payment.payment_method,
        "amount" => amount.to_s, "paid_on" => payment.paid_on.iso8601 }
    end

    def hanafi? = rules.hanafi?

    def amount_on(cycle, net) = calculator.round_down(net * rate_for(cycle))

    # The year that follows one paid today, or one opened by today's payment,
    # is on the same money. A second click must not pay that one too.
    def opened_by_todays_payment?(cycle)
      return false if cycle.due?

      paid_today = @user.zakat_cycles.paid.where(paid_on: Date.current)
      paid_today.exists?(ends_on: cycle.started_on) || (cycle.started_on == Date.current && paid_today.exists?)
    end

    # A later year starts the day the one before it ended.
    def previous_year(cycle, statuses)
      @user.zakat_cycles.where(status: statuses, ends_on: cycle.started_on).where.not(id: cycle.id).order(:started_on).first
    end

    # When the money of this year was first received.
    def received_on(cycle)
      while (earlier = previous_year(cycle, %w[due paid]))
        cycle = earlier
      end
      cycle.started_on
    end

    def lot_net(cycle) = cycle.due? ? cycle.matured_net.to_d : cycle.lot_net.to_d

    def payable_net(cycle)
      return lot_net(cycle) if rules.separate_receipts?

      cycle.due? ? cycle.matured_net.to_d : calculator.net_wealth
    end

    def start_cycle(date, lot_net: nil)
      calendar, ends_on = @began_with&.fetch(date, nil) || [ calculator.calendar, calculator.year_end(date) ]

      attributes = { started_on: date, ends_on: ends_on, calendar: calendar, madhhab: @user.zakat_settings.madhhab, status: "active", lot_net: lot_net }
      cycle = @reusable&.fetch(date, nil)&.shift
      return @user.zakat_cycles.create!(attributes) unless cycle

      cycle.update!(ZakatCycle.column_defaults.except("id", "user_id", "zakat_dependant_id", "created_at", "updated_at").merge(attributes.stringify_keys))
      cycle
    end

    # One running year for the whole wealth (Hanafi, or no school chosen),
    # beside any earlier ones still unpaid. Returns the cycles still open.
    def advance_single(cycles, date, wealth, nisab)
      current = cycles.find { |c| c.status == "active" }

      if current.nil?
        cycles += [ start_cycle(date) ] unless wealth < nisab
      elsif date >= current.ends_on
        base = [ wealth - unpaid_before(current), 0.to_d ].max
        if base >= nisab
          current.update!(status: "due", matured_on: date, matured_net: base)
          cycles += [ start_cycle(current.ends_on) ]
        else
          current.update!(status: hanafi? ? "lapsed" : "broken")
        end
      elsif (hanafi? && wealth.zero?) || (rules.dip_breaks_year? && wealth < nisab)
        current.update!(status: "broken")
      end

      cycles.select(&:open?)
    end

    # One cycle per receipt. Returns the cycles still open.
    def advance_lots(cycles, date, wealth, cash, trade, nisab)
      cycles.each { |c| c.update!(lot_net: wealth) if c.status == "active" && c.lot_net.nil? }

      # What was spent comes off before any year is judged, so a withdrawal on
      # the day a year ends lowers what that year is paid on.
      held = cycles.reject(&:due?).sum(0.to_d) { |c| lot_net(c) }
      cycles = take_from_lots(cycles, held - wealth) if wealth < held

      cycles.select { |c| c.status == "active" && date >= c.ends_on }.each do |c|
        if wealth >= nisab
          c.update!(status: "due", matured_on: date, matured_net: [ c.lot_net.to_d - unpaid_before(c), 0.to_d ].max)
          # The money is still held, so its next year starts where this ended.
          cycles += [ start_cycle(c.ends_on, lot_net: c.lot_net) ]
        else
          c.update!(status: "broken")
        end
      end

      if wealth < nisab && !trade_dominant?(wealth, trade)
        cycles.select { |c| c.status == "active" }.each { |c| c.update!(status: "broken") }
      end
      cycles = cycles.select(&:open?)

      # A due year's money is carried by the year that followed it.
      delta = wealth - cycles.reject(&:due?).sum { |c| lot_net(c) }
      cycles = add_to_lots(cycles, date, delta, [ cash - @previous_cash, 0.to_d ].max, nisab) if delta.positive? && wealth >= nisab

      @previous_cash = cash
      cycles
    end

    # Cash that came in starts its own year; the rest of the rise is growth of
    # what is already held and follows it.
    def add_to_lots(cycles, date, delta, cash_in, nisab)
      active = cycles.select { |c| c.status == "active" }
      receipt = active.empty? ? delta : [ cash_in, delta ].min
      receipt = 0.to_d if receipt < nisab * RECEIPT_MINIMUM && active.any?

      cycles += [ start_cycle(date, lot_net: receipt) ] if receipt.positive?
      growth = delta - receipt
      if growth.positive?
        newest = by_receipt(cycles).last
        if newest
          newest.update!(lot_net: newest.lot_net.to_d + growth)
        else
          cycles += [ start_cycle(date, lot_net: growth) ]
        end
      end
      cycles
    end

    def take_from_lots(cycles, amount)
      by_receipt(cycles).reverse_each do |c|
        break unless amount.positive?

        taken = [ c.lot_net.to_d, amount ].min
        amount -= taken
        remaining = c.lot_net.to_d - taken
        remaining.positive? ? c.update!(lot_net: remaining) : c.update!(lot_net: 0, status: "broken")
      end
      cycles.select(&:open?)
    end

    def snapshot_for(net, amount, parts)
      snapshot = {
        "rate" => rate_for(parts.first.first).to_s,
        "nisab" => calculator.nisab.to_s,
        "total_wealth" => calculator.total_wealth.to_s,
        "debts" => calculator.debts.to_s,
        "net_wealth" => net.to_s,
        "amount" => amount.to_s,
        "total_net" => net.to_s,
        "total_amount" => amount.to_s,
        "paid_flag" => true,
        "lines" => calculator.wealth_lines.map { |l| { "name" => l.name, "amount" => l.amount.to_s, "paid" => true } },
        "excluded" => calculator.exclusions.map { |c| { "paid_on" => c.paid_on.iso8601, "amount" => c.paid_net.to_s } }
      }
      snapshot["lots"] = parts.map { |c, n, a| { "started_on" => c.started_on.iso8601, "ends_on" => c.ends_on.iso8601, "net" => n.to_s, "amount" => a.to_s } } if rules.separate_receipts?
      snapshot
    end
end
