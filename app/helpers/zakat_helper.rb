module ZakatHelper
  def zakat_display_money(currency, amount, precision: 0)
    format_money(Money.new(amount, currency), precision: precision)
  end

  def zakat_tour_step(key)
    { tour_step: key, tour_title: t("zakat.tour.#{key}.title"), tour_body: t("zakat.tour.#{key}.body") }
  end

  # [["bint_labun", 2], ["hiqqa", 1]] in words.
  def zakat_animals(animals)
    animals.map { |animal, count| t("zakat.animals.#{animal}", count: count) }.to_sentence
  end

  # Animals and crops are offered only while switched on; an item that already
  # is one keeps its kind.
  def zakat_categories_for(user, asset)
    hidden = []
    hidden += Zakat::LIVESTOCK_CATEGORIES unless user.zakat_settings.livestock_enabled?
    hidden << "crops" unless user.zakat_settings.crops_enabled?
    Zakat::OTHER_ASSET_CATEGORIES - (hidden - [ asset&.zakat_category ])
  end

  def zakat_kilos(kilos)
    number_with_precision(kilos, precision: 3, strip_insignificant_zeros: true, delimiter: ",")
  end

  # The tabular Hijri date; a sighting of the moon can differ by a day.
  def zakat_hijri_date(date)
    year, month, day = Zakat::Hijri.from_date(date)
    t("zakat.hijri_date", day: day, month: t("zakat.hijri_months.m#{month}"), year: year)
  end
end
