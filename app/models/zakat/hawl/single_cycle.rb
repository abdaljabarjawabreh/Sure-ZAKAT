# One running year for the whole wealth (Hanafi, or no school chosen), beside
# any earlier ones still unpaid. Money received joins the year. Zakat is due if
# the wealth is above the nisab when the year ends. For the Hanafi school a dip
# below the nisab does not matter and only losing all the wealth breaks the
# year; for the others a dip breaks it.
#
# Paying early is paying in advance: the year still ends on its date and its
# Zakat is worked out then, on all the money held, less what was paid ahead.
class Zakat::Hawl::SingleCycle < Zakat::Hawl::Strategy
  def advance(cycles, date, wealth:, nisab:, replay:, **)
    current = cycles.find { |c| c.status == "active" }

    if current.nil?
      cycles += [ replay.start_cycle(date) ] unless wealth < nisab
    elsif date >= current.ends_on
      base = [ wealth - tracker.unpaid_before(current), 0.to_d ].max
      if base >= nisab
        current.mature!(date: date, net: base)
        cycles += [ replay.start_cycle(current.ends_on) ]
      else
        rules.hanafi? ? current.lapse! : current.break!
      end
    elsif (rules.hanafi? && wealth.zero?) || (rules.dip_breaks_year? && wealth < nisab)
      current.break!
    end

    cycles.select(&:open?)
  end

  def early_payment_is_credit? = true

  def payable_net(cycle) = cycle.due? ? cycle.matured_net.to_d : calculator.net_wealth

  def expected_on(cycle, unpaid)
    threshold = calculator.threshold
    base = calculator.net_wealth - unpaid
    return 0.to_d if threshold.nil? || base < threshold

    tracker.amount_on(cycle, base)
  end
end
