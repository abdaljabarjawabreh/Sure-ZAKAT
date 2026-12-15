# The nisab: the least wealth on which Zakat is due, set by the price of gold or
# silver (or the lower of the two). Where the school counts gold and silver by
# parts, the metals held are each a share of the nisab already, so they lower
# what the rest of the wealth must make up.
class Zakat::Assessment::Nisab
  def initialize(calculator)
    @calculator = calculator
  end

  def basis = settings.nisab_basis

  def grams(metal) = rules.nisab_grams(metal, gold_grams: settings.gold_nisab_grams)

  # nil when no price is available.
  def value(metal)
    price = metals.price_per_gram(metal)
    price && price * grams(metal)
  end

  # The nisab in use: gold's, silver's, or the lower of the two.
  def amount
    (basis == "lowest" ? Zakat::NISAB_GRAMS["default"].keys : [ basis ]).filter_map { |m| value(m) }.min
  end

  # The metal whose value sets the nisab.
  def metal
    return basis unless basis == "lowest"

    %w[gold silver].select { |m| value(m) }.min_by { |m| value(m) }
  end

  # What the net wealth must reach for Zakat to fall due.
  def threshold
    base = amount
    return base unless base && rules.metal_combining == :parts

    items = metals.counted
    return base if items.empty? || items.any? { |a| !value(metals.kind(a))&.positive? }

    held = items.sum { |a| metals.value(a) }
    shares = items.sum { |a| metals.value(a) / value(metals.kind(a)) }
    held + [ base * (1 - shares), 0.to_d ].max
  end

  private
    attr_reader :calculator

    delegate :settings, :rules, :metals, to: :calculator
end
