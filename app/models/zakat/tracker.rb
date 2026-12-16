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
# Paying early depends on the school too. For the Hanafi school it is credit
# towards the running year, which still ends on its date, and money received
# meanwhile joins it. For the others it closes the lot and leaves the money it
# was paid on out of the calculation while it is held (see Zakat::Exclusions);
# when that year ends the money starts its next year.
#
# The two ways of keeping years are Zakat::Hawl::SingleCycle and
# Zakat::Hawl::SeparateReceipts; Zakat::Hawl::Replay walks the days with them.
# This class decides when to replay, and records payments.
class Zakat::Tracker
  def initialize(user, calculator: Zakat::Calculator.new(user))
    @user = user
    @calculator = calculator
  end

  attr_reader :user, :calculator

  def strategy = @strategy ||= Zakat::Hawl::Strategy.for(self)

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
  #
  # While an account's currency has no exchange rate its money would count as
  # nothing, which could break or lapse a year that is really running, so the
  # years are held as they are until the rate arrives.
  def refresh!
    return unless calculator.nisab
    return if held?

    @user.with_lock do
      evaluate
      settle_covered_years
    end
  end

  # Whether the years are on hold because some money cannot be valued.
  def held? = calculator.unconverted_currencies.any?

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

  # Only the credit used on completed years belongs in their breakdown.
  def applied_credit = [ credit, due_amount.to_d ].min

  def forecast = [ expected_amount - advance_credit, 0.to_d ].max

  # The same for one running year.
  def expected_on(cycle) = strategy.expected_on(cycle, unpaid_before(cycle))

  # What marking as paid would record now, early payment included.
  def payable_amount
    payment_parts.sum(0.to_d) { |_, _, amount| amount }
  end

  # The years payable now as [cycle, net, amount]: what `pay!` records, and what
  # Zakat::Payments::Review describes to the user, from one definition.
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
  # lots paid together are logged as one payment on the first of them. Where
  # the school takes an early payment as credit, the running year stays open
  # and the payment is returned instead of the year.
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

  # Zakat on `net` at the rate of the year's own calendar. The forecast, the
  # payment and the what-if all work a year's Zakat out through this.
  def amount_on(cycle, net) = calculator.round_down(net * rate_for(cycle))

  # The rate Zakat on money is worked out at now: the rate of the open year
  # shown, which keeps the calendar it began on, else the chosen calendar's.
  def money_rate
    cycle = open_cycle
    cycle ? rate_for(cycle) : calculator.money_rate
  end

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
      today = calculator.today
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
      Zakat::Hawl::Replay.new(self).run(from, today, rebuild: rebuild)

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

    def record_payment(recipient, parts)
      parts ||= payment_parts
      return nil if parts.empty?

      ahead, closing = parts.partition { |cycle, _, _| !cycle.due? && strategy.early_payment_is_credit? }
      close(closing, recipient: recipient) if closing.any?
      advance = pay_ahead(ahead, recipient) if ahead.any?
      refresh!
      advance || closing.first&.first
    end

    # Records what is paid ahead of the running year as credit towards it,
    # beyond the credit already there.
    def pay_ahead(parts, recipient)
      amount = parts.sum { |_, _, amount| amount } - credit
      return unless amount.positive?

      @user.zakat_payments.create!(status: "paid", amount: amount, currency: calculator.currency, paid_on: calculator.today, recipient: recipient)
    end

    # Marks the years paid: first with the credit there is, the rest recorded
    # as one payment made today.
    def close(parts, recipient: nil)
      total_net = parts.sum { |_, net, _| net }
      total_amount = parts.sum { |_, _, amount| amount }
      snapshot = snapshot_for(total_net, total_amount, parts)
      snapshot["payments"] = use_payments(total_amount, recipient)

      parts.each_with_index do |(cycle, net, amount), index|
        cycle.settle!(paid_on: calculator.today, amount: amount, net: net, currency: calculator.currency,
                      snapshot: index.zero? ? snapshot : { "grouped" => true })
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
        rest = @user.zakat_payments.create!(status: "paid", amount: amount, applied: amount, currency: calculator.currency, paid_on: calculator.today, recipient: recipient)
        used << payment_record(rest, amount)
      end
      used
    end

    def payment_record(payment, amount)
      { "recipient" => payment.recipient, "category" => payment.recipient_category, "method" => payment.payment_method,
        "amount" => amount.to_s, "paid_on" => payment.paid_on.iso8601 }
    end

    # The year that follows one paid today, or one opened by today's payment,
    # is on the same money. A second click must not pay that one too.
    def opened_by_todays_payment?(cycle)
      return false if cycle.due?

      paid_today = @user.zakat_cycles.paid.where(paid_on: calculator.today)
      paid_today.exists?(ends_on: cycle.started_on) || (cycle.started_on == calculator.today && paid_today.exists?)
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

    def payable_net(cycle) = strategy.payable_net(cycle)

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
      lots = strategy.payment_detail(parts)
      snapshot["lots"] = lots if lots
      snapshot
    end
end
