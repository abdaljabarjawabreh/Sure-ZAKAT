# Gold and silver: the price per gram, the value of each item, and which items
# count. Worn jewellery counts in the Hanafi school only. Depending on the
# school, the metals count only when they make up a nisab: each kind on its
# own, or gold, silver and money together, each as a share of its own nisab.
class Zakat::Valuation::PreciousMetals < Zakat::Valuation::Part
  # The price per gram in the family currency: for a past day, the price kept
  # for it; else the price the user typed in; else today's.
  def price_per_gram(metal)
    (@price_date && stored_price(metal, @price_date)) || settings.metal_price_override(metal) || Zakat::MetalPrice.per_gram(metal, currency)
  end

  # Runs the block with gold and silver valued as on `date`: the price kept for
  # that day, else the nearest earlier one, else today's.
  def on_prices_of(date)
    return yield if date >= Date.current || stored_prices.empty?

    before = [ @price_date, @counted ]
    @price_date = date
    @counted = nil
    begin
      yield
    ensure
      @price_date, @counted = before
    end
  end

  def price_estimated?(metal, date) = date < Date.current && stored_price(metal, date).nil?

  def overridden?(metal) = settings.metal_price_override(metal).present?

  # nil when the price in use is one the user typed in, or none could be fetched.
  def fetched_at(metal) = overridden?(metal) ? nil : Zakat::MetalPrice.fetched_at(metal)

  def assets
    other_assets.select { |a| Zakat::METAL_CATEGORIES.include?(a.accountable.zakat_category) }
  end

  # The items that enter the total: those the school counts at all, and that
  # reach the nisab by its way of combining.
  def counted
    @counted ||= begin
      items = assets.select { |a| counts?(a) }
      case rules.metal_combining
      when :parts then reaches_nisab?(items) ? items : []
      when :none then items.group_by { |a| kind(a) }.values.select { |group| reaches_nisab?(group) }.flatten
      else items
      end
    end
  end

  # Value of the pure metal in one item, at the price in use, in the family currency.
  def value(account)
    owned = account.accountable
    metal = owned.zakat_category
    grams = owned.zakat_quantity.to_d
    price = price_per_gram(metal) if Zakat::NISAB_GRAMS["default"].key?(metal)
    return convert(account.balance, account.currency) unless grams.positive? && price

    grams = grams * (owned.zakat_karat || 24) / 24 if metal == "gold"
    grams * price
  end

  # Worn jewellery entered without saying which metal is taken as gold.
  def kind(account) = account.accountable.zakat_category == "silver" ? "silver" : "gold"

  # nil when there are no metals at all.
  def line
    build_line(:gold_silver, counted.sum { |a| value(a) }) if assets.any?
  end

  def items = counted.map { |a| [ a.name, value(a) ] }

  # Metals held but not counted: worn jewellery, or too little to make a nisab.
  def notices
    (assets - counted).map do |account|
      reason = counts?(account) ? "below_nisab" : "worn_jewelry"
      Zakat::Calculator::Notice.new(name: account.name, amount: value(account), reason: reason)
    end
  end

  private
    def counts?(account)
      worn = account.accountable.zakat_category == "jewellery" || account.accountable.zakat_metal_use == "worn_jewelry"
      !worn || rules.worn_jewelry_counts?
    end

    # Whether these items, with the money held, make up one nisab when each is
    # taken as a share of its own. Without a price nothing can be judged, so
    # the items are counted.
    def reaches_nisab?(items)
      shares = items.map do |account|
        threshold = calculator.nisab_value(kind(account))
        return true unless threshold&.positive?

        value(account) / threshold
      end
      nisab = calculator.nisab
      money = calculator.money_beside_metals
      return true if money.positive? && !nisab&.positive?

      shares.sum + (money.positive? ? money / nisab : 0) >= 1
    end

    def stored_prices
      @stored_prices ||= ZakatMetalPrice.order(:date).to_a.group_by(&:metal)
    end

    def stored_price(metal, date)
      record = stored_prices.fetch(metal, []).reverse_each.find { |r| r.date <= date }
      record && convert(record.price, record.currency)
    end
end
