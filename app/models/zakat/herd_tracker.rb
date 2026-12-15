# Keeps the year of each kind of animal, beside the money's own (Zakat::Tracker).
#
# A year starts the day the herd has enough animals (from the dates they were
# held since) and runs one complete year. Completed, it is `due` until the
# animals are given, and the next one starts the day it ended. A herd that
# falls below the nisab breaks its year, except in the Hanafi school, where
# only losing every animal does; below the nisab at the end nothing is due.
#
# There is no daily record of head counts, so a herd is judged by the count
# entered when the year is worked out, and only the last complete year before
# tracking began can be due.
class Zakat::HerdTracker
  # One herd as the page shows it: the running year, the completed ones still
  # owed, and what may be given now, as [[animal, count], ...].
  Card = Data.define(:category, :name, :count, :threshold, :herd_due, :year, :due_years, :payable_year, :payable, :unknown) do
    def due? = due_years.any?
    def owed = due_years.flat_map(&:remaining)
    def threshold_percent = (count.to_f / threshold * 100).round
    # Given ahead of the year end, in full.
    def paid_ahead? = !due? && year.present? && herd_due.any? && year.remaining(herd_due).empty?
  end

  def initialize(user, calculator: Zakat::Calculator.new(user))
    @user = user
    @calculator = calculator
  end

  attr_reader :calculator

  def rules = calculator.rules

  # With livestock switched off, the years are left exactly as they were.
  def refresh!
    return unless @user.zakat_settings.livestock_enabled?

    @user.with_lock { categories.each { |category| advance(category) } }
  end

  def cards
    return [] unless @user.zakat_settings.livestock_enabled?

    years = @user.zakat_herd_years.open.order(:started_on).group_by(&:category)
    (herds.keys | years.keys).map { |category| card(category, years.fetch(category, [])) }
  end

  # What [[animal, count], ...] is worth in money, or nil when that is turned
  # off or a price is missing.
  def value_of(animals, prices = @user.zakat_settings.animal_prices)
    return unless @user.zakat_settings.animals_by_value? && animals.any? && animals.all? { |animal, _| prices[animal].to_d.positive? }

    animals.sum(0.to_d) { |animal, count| prices[animal].to_d * count.to_i }
  end

  # Records animals given on one year: `animals` is { animal => count }. With
  # `paid_value` their value in money was given instead. Returns the
  # ZakatKindPayment, or nil when they are not owed or may not be given yet.
  def give!(year_id, animals, recipient: nil, recipient_category: nil, note: nil, paid_value: nil)
    return unless @user.zakat_settings.livestock_enabled?

    @user.with_lock do
      year = @user.zakat_herd_years.open.find_by(id: year_id)
      next unless year

      animals = animals.transform_values(&:to_i).select { |_, count| count.positive? }
      # The animals given must all belong to one of the valid forms.
      form = forms(year).find { |f| animals.all? { |animal, count| count <= year.remaining(f).to_h.fetch(animal, 0) } }
      next if animals.empty? || form.nil? || choices(year).empty?

      herd = herds[year.category]
      payment = @user.zakat_kind_payments.create!(
        kind: "livestock", category: year.category, name: herd&.name || I18n.t("zakat.categories.#{year.category}"),
        quantity: year.animal_count || herd.count, due: animals, paid_on: Date.current, ends_on: year.ends_on, zakat_herd_year: year,
        recipient: recipient.presence, recipient_category: recipient_category.presence, note: note.presence,
        paid_value: (paid_value if @user.zakat_settings.animals_by_value?)
      )
      year.given = year.given.merge(animals) { |_, before, now| before.to_i + now }
      if year.due?
        year.due = form.to_h
        year.status = "paid" if year.remaining.empty?
      end
      year.save!
      payment
    end
  end

  # [[animal, count], ...] that may be given on a year now: what is left of a
  # completed one, or the running one where the school allows paying early.
  def owed_on(year) = choices(year).first || []

  # The same for each valid form of payment: [[[animal, count], ...], ...].
  def choices(year)
    return [] unless year.due? || rules.early_payment_allowed?(year.days_left)

    forms(year).map { |form| year.remaining(form) }.reject(&:empty?)
  end

  # The valid forms of a year that agree with what was already given on it.
  def forms(year)
    all = if year.due?
      options = rules.livestock_options(year.category, year.animal_count)
      options.any? { |o| o.to_h == year.due.transform_values(&:to_i) } ? options : [ year.due.to_a ]
    else
      herds[year.category]&.options.to_a
    end
    fitting = all.select { |form| year.given.all? { |animal, count| form.to_h.fetch(animal, 0) >= count.to_i } }
    fitting.presence || all.first(1)
  end

  private
    def herds = @herds ||= calculator.herds.index_by(&:category)

    def categories = herds.keys | @user.zakat_herd_years.open.distinct.pluck(:category)

    def card(category, years)
      herd = herds[category]
      due_years = years.select(&:due?)
      running = years.find(&:active?)
      payable_year = due_years.first || running
      Card.new(
        category: category, name: herd&.name || I18n.t("zakat.categories.#{category}"), count: herd&.count.to_i,
        threshold: rules.livestock_threshold(category), herd_due: herd&.due || [], year: running, due_years: due_years,
        payable_year: payable_year, payable: payable_year ? owed_on(payable_year) : [], unknown: herd&.unknown.to_a
      )
    end

    def advance(category)
      herd = herds[category]
      count = herd&.count.to_i
      enough = count >= rules.livestock_threshold(category)
      restart_if_moved(category, herd.reached_on) if enough

      year = @user.zakat_herd_years.find_by(category: category, status: "active")
      # Animals sold since may still owe a year that ended before the sale.
      year ||= start(category, herd) if enough || (herd&.reached_on && !@user.zakat_herd_years.exists?(category: category))

      while year && year.ends_on <= Date.current
        year = finish(year)
      end
      close(year, "broken") if year && broken?(year, Date.current)
    end

    # A year that has ended, judged by the animals held during it: broken by a
    # dip where the school says so, due if the nisab is held at its end, even
    # when the animals were sold since.
    def finish(year)
      return close(year, "broken") if broken?(year, year.ends_on)

      count = calculator.herd_count_on(year.category, year.ends_on)
      count >= rules.livestock_threshold(year.category) ? complete(year, count) : close(year, "lapsed")
    end

    # Hanafi: only losing every animal breaks the year; the others: any day below the nisab.
    def broken?(year, to)
      lowest = calculator.herd_lowest_count(year.category, [ year.started_on, year.anchor_on ].max, to)
      lowest.zero? || (rules.dip_breaks_year? && lowest < rules.livestock_threshold(year.category))
    end

    # The running year, and the last complete one when the animals have been
    # held that long. After a broken year a new one starts today.
    def start(category, herd)
      return create_year(category, Date.current, herd.reached_on) if @user.zakat_herd_years.exists?(category: category)

      if (earlier = payment_without_year(category))
        year = create_year(category, earlier.paid_on, herd.reached_on, ends_on: earlier.ends_on, given: earlier.due)
        earlier.update!(zakat_herd_year: year)
        return year
      end

      started_on = herd.reached_on
      while (next_start = calculator.year_end(started_on)) && calculator.year_end(next_start) <= Date.current
        started_on = next_start
      end
      create_year(category, started_on, herd.reached_on)
    end

    # The date the animals were held since was corrected: years with nothing
    # given on them yet are worked out again from it.
    def restart_if_moved(category, reached_on)
      years = @user.zakat_herd_years.where(category: category)
      open = years.open.to_a
      return if open.empty? || open.all? { |y| y.anchor_on == reached_on }
      return if years.exists?(status: "paid") || open.any? { |y| y.given.any? }

      years.destroy_all
    end

    def complete(year, count)
      options = rules.livestock_options(year.category, count)
      due = options.find { |o| year.given.all? { |animal, given| o.to_h.fetch(animal, 0) >= given.to_i } } || options.first.to_a
      year.update!(animal_count: count, due: due.to_h, status: year.remaining(due).any? ? "due" : "paid")
      create_year(year.category, year.ends_on, year.anchor_on)
    end

    def close(year, status)
      year.update!(status: status)
      nil
    end

    def create_year(category, started_on, anchor_on, ends_on: calculator.year_end(started_on), given: {})
      @user.zakat_herd_years.create!(category: category, started_on: started_on, ends_on: ends_on, anchor_on: anchor_on, given: given)
    end

    # Animals marked as paid before herds had years of their own.
    def payment_without_year(category)
      @user.zakat_kind_payments.covering(Date.current).where(kind: "livestock", category: category, zakat_herd_year_id: nil).order(:paid_on).last
    end
end
