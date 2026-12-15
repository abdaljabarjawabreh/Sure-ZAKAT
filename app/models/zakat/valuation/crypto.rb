# Crypto counts at market value only when the user chose to count it; until
# then it is shown as needing a scholar's answer and kept out of the total.
class Zakat::Valuation::Crypto < Zakat::Valuation::Part
  def included? = settings.crypto_status == "include_at_market_value"

  def total
    @total ||= of_type("Crypto").sum { |a| convert(a.balance, a.currency) }
  end

  # nil when crypto is not counted or there is none.
  def line
    build_line(:crypto, total) if included? && total.positive?
  end

  def items = of_type("Crypto").map { |a| [ a.name, convert(a.balance, a.currency) ] }

  # Shown but not counted, while the user has not chosen to count it.
  def notice
    Zakat::Calculator::Notice.new(name: I18n.t("zakat.wealth.crypto"), amount: total, reason: "crypto") if total.positive? && !included?
  end
end
