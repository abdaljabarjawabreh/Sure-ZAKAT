class Assistant::Function::GetZakatSummary < Assistant::Function
  class << self
    def name
      "get_zakat_summary"
    end

    def description
      <<~INSTRUCTIONS
        Use this to read where the user stands on Zakat, worked out by the madhhab they chose.

        This is great for answering questions like:
        - Do I owe Zakat? How much, and when does my year end?
        - What counts towards my Zakat and what was left out, and why?
        - What nisab is being used?
        - What is owed on my animals, and when does their year end?
        - What have I paid ahead or planned, what do my dependants owe, how much is Zakat al-Fitr?

        It only reads. It never marks Zakat as paid. Amounts it lists under
        needs_scholar are NOT counted: tell the user a scholar must decide them
        and do not give a ruling on them. This is a calculation aid, not a fatwa.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(required: [], properties: {})
  end

  def call(_params = {})
    return { error: "zakat_not_enabled", message: "Zakat is not turned on for this user. It can be enabled in Settings -> Preferences." } unless user.zakat_settings.enabled?

    calc = Zakat::Calculator.new(user)
    tracker = Zakat::Tracker.new(user, calculator: calc)

    {
      disclaimer: "A calculation aid based on the chosen madhhab, not a fatwa. Ask a qualified scholar about anything marked needs_scholar.",
      madhhab: calc.rules.madhhab || "not_chosen",
      calendar: calc.calendar,
      currency: calc.currency,
      nisab: nisab_data(calc),
      wealth: calc.wealth_lines.map { |l| { name: l.name, amount: money(calc, l.amount), note: l.note }.compact },
      total_wealth: money(calc, calc.total_wealth),
      debts_deducted: money(calc, calc.debts),
      already_paid_and_excluded: money(calc, calc.excluded_amount),
      net_wealth: money(calc, calc.net_wealth),
      nisab_reached: calc.nisab_reached?,
      zakat_on_money_if_due_today: money(calc, calc.nisab_reached? ? calc.round_down(calc.net_wealth * tracker.money_rate) : 0),
      rate: "#{(tracker.money_rate * 100).round(3).to_s('F')}%",
      open_years: tracker.open_cycles.map { |c| cycle_data(c) },
      exempt_in_this_school: calc.exempt_items.map { |n| notice(calc, n) },
      needs_scholar: calc.needs_scholar.map { |n| notice(calc, n) },
      currencies_without_exchange_rate: calc.unconverted_currencies.map(&:to_s),
      still_to_pay_now: money(calc, tracker.remaining_due),
      paid_ahead: money(calc, tracker.advance_credit),
      planned_payments: user.zakat_payments.planned.order(:planned_on).map { |p| { date: p.planned_on, amount: Money.new(p.amount, p.currency).format, recipient: p.recipient } },
      animals: Zakat::HerdTracker.new(user, calculator: calc).cards.map { |c| herd_data(c) },
      dependants: user.zakat_settings.family_enabled? ? user.zakat_dependants.by_name.map { |d| dependant_data(calc, d) } : [],
      zakat_al_fitr: (fitr_data(Zakat::Fitr.new(user)) if user.zakat_settings.family_enabled?),
      crops_due: calc.harvests.map { |h| { kg: h.kg.to_f, irrigation: h.irrigation, due_kg: h.due_kg.to_f } }
    }
  end

  private
    def money(calc, amount)
      Money.new(amount, calc.currency).format
    end

    def nisab_data(calc)
      value = calc.nisab
      { basis: calc.nisab_basis, metal: calc.nisab_metal, value: value && money(calc, value) }
    end

    def cycle_data(cycle)
      { status: cycle.status, started_on: cycle.started_on, ends_on: cycle.ends_on, days_left: cycle.days_left }
    end

    def herd_data(card)
      {
        category: card.category, count: card.count, nisab: card.threshold, due_now: card.owed, due_if_year_ended_today: card.herd_due,
        year_started_on: card.year&.started_on, year_ends_on: card.year&.ends_on
      }
    end

    def dependant_data(calc, dependant)
      return { name: dependant.name, relation: dependant.relation, exempt_as_a_child: true } if dependant.exempt?

      tracker = Zakat::Tracker.new(dependant)
      {
        name: dependant.name, relation: dependant.relation, net_wealth: money(calc, tracker.calculator.net_wealth),
        due_now: money(calc, tracker.remaining_due), year_ends_on: tracker.open_cycle&.ends_on
      }
    end

    def fitr_data(fitr)
      { eid_on: fitr.eid_on, kilos_per_person: fitr.kilos_each.to_f, staple: fitr.staple, people_not_paid_for: fitr.unpaid.map(&:name) }
    end

    def notice(calc, item)
      { name: item.name, amount: money(calc, item.amount), reason: item.reason }
    end
end
