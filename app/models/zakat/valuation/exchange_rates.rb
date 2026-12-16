# Converts amounts into the family currency. Today's figures use today's rate.
# A past day uses the rate stored for that day, so rebuilding the past never
# calls the rate provider. A currency with no rate is left out of the figures
# and remembered, so the page can say which amounts are missing.
class Zakat::Valuation::ExchangeRates
  # How far before the first day to look for a rate: markets close at weekends
  # and on holidays, so the first day may have none of its own.
  PAST_RATE_LOOKBACK = 14.days

  attr_reader :currency

  def initialize(currency)
    @currency = currency
    @unconverted = Set.new
  end

  # Nothing is nothing in any currency, so an empty account needs no rate.
  def convert(amount, from_currency)
    return 0.to_d if amount.to_d.zero?

    Money.new(amount, from_currency).exchange_to(currency).amount
  rescue Money::ConversionError
    @unconverted << from_currency
    0.to_d
  end

  # Currencies with no exchange rate seen so far.
  def unconverted = @unconverted.to_a

  # [date, rate] pairs stored for converting `from_currency`, oldest first,
  # from a little before `from` up to `to`.
  def past_rates(from_currency, from:, to:)
    return [] if from_currency == currency

    (@past_rates ||= {})[[ from_currency, from, to ]] ||= ExchangeRate
      .where(from_currency: from_currency, to_currency: currency, date: (from - PAST_RATE_LOOKBACK)..to)
      .where("rate > 0").order(:date).pluck(:date, :rate)
      .map { |date, rate| [ date, rate.to_d ] }
  end
end
