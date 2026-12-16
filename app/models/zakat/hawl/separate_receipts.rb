# One year per receipt (Maliki, Shafi'i, Hanbali): a salary, a gift or a sale
# is a "lot" with its own year from the day it arrives, so several years run at
# once. A dip below the nisab breaks the years that are running; the Maliki and
# Shafi'i schools judge trade goods at the year end only. Spending takes from
# the newest lot first, so the old money keeps its year. Money paid on early
# is left out until its year ends, and then starts its next year on that day.
class Zakat::Hawl::SeparateReceipts < Zakat::Hawl::Strategy
  # A rise in cash smaller than this share of the nisab is taken to be growth
  # of the money already held, not a new receipt.
  RECEIPT_MINIMUM = BigDecimal("0.005")

  def begin_replay(cash)
    @previous_cash = cash
  end

  def advance(cycles, date, wealth:, cash:, trade:, nisab:, replay:, returning: 0.to_d)
    cycles.each { |c| c.update!(lot_net: wealth) if c.status == "active" && c.lot_net.nil? }

    # What was spent comes off before any year is judged, so a withdrawal on
    # the day a year ends lowers what that year is paid on.
    held = cycles.reject(&:due?).sum(0.to_d) { |c| lot_net(c) }
    cycles = take_from_lots(cycles, held - wealth) if wealth < held

    cycles.select { |c| c.status == "active" && date >= c.ends_on }.each do |c|
      if wealth >= nisab
        c.mature!(date: date, net: [ c.lot_net.to_d - tracker.unpaid_before(c), 0.to_d ].max)
        # The money is still held, so its next year starts where this ended.
        cycles += [ replay.start_cycle(c.ends_on, lot_net: c.lot_net) ]
      else
        c.break!
      end
    end

    if wealth < nisab && !tracker.trade_dominant?(wealth, trade)
      cycles.select { |c| c.status == "active" }.each(&:break!)
    end
    cycles = cycles.select(&:open?)

    # A due year's money is carried by the year that followed it.
    delta = wealth - cycles.reject(&:due?).sum { |c| lot_net(c) }
    if delta.positive? && wealth >= nisab
      back = [ returning, delta ].min
      if back.positive?
        cycles += [ replay.start_cycle(date, lot_net: back) ]
        delta -= back
      end
      cycles = add_to_lots(cycles, date, delta, [ cash - @previous_cash.to_d, 0.to_d ].max, nisab, replay) if delta.positive?
    end

    @previous_cash = cash
    cycles
  end

  def payable_net(cycle) = lot_net(cycle)

  def expected_on(cycle, unpaid) = tracker.amount_on(cycle, [ cycle.lot_net.to_d - unpaid, 0.to_d ].max)

  def payment_detail(parts)
    parts.map { |c, n, a| { "started_on" => c.started_on.iso8601, "ends_on" => c.ends_on.iso8601, "net" => n.to_s, "amount" => a.to_s } }
  end

  private
    def lot_net(cycle) = cycle.due? ? cycle.matured_net.to_d : cycle.lot_net.to_d

    # Cash that came in starts its own year; the rest of the rise is growth of
    # what is already held and follows it.
    def add_to_lots(cycles, date, delta, cash_in, nisab, replay)
      active = cycles.select { |c| c.status == "active" }
      receipt = active.empty? ? delta : [ cash_in, delta ].min
      receipt = 0.to_d if receipt < nisab * RECEIPT_MINIMUM && active.any?

      cycles += [ replay.start_cycle(date, lot_net: receipt) ] if receipt.positive?
      growth = delta - receipt
      if growth.positive?
        newest = tracker.by_receipt(cycles).last
        if newest
          newest.update!(lot_net: newest.lot_net.to_d + growth)
        else
          cycles += [ replay.start_cycle(date, lot_net: growth) ]
        end
      end
      cycles
    end

    def take_from_lots(cycles, amount)
      tracker.by_receipt(cycles).reverse_each do |c|
        break unless amount.positive?

        taken = [ c.lot_net.to_d, amount ].min
        amount -= taken
        remaining = c.lot_net.to_d - taken
        remaining.positive? ? c.update!(lot_net: remaining) : c.break!(lot_net: 0)
      end
      cycles.select(&:open?)
    end
end
