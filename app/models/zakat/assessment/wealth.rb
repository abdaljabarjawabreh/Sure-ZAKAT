# The zakatable wealth: each kind of wealth's line, the total, what comes off
# for debts and for money already paid on, and what one account adds on a
# past day (used by Zakat::WealthHistory to rebuild the past).
class Zakat::Assessment::Wealth
  def initialize(calculator)
    @calculator = calculator
  end

  def lines
    @lines ||= [ cash_line, investments.trading_line, investments.long_term_line, property.for_sale_line,
                 property.rental_line, metals.line, crypto.line, receivables_part.line ].compact
  end

  def total = lines.sum(&:amount)

  # Wealth after debts, before leaving out money already paid on.
  def raw_net = [ total - calculator.debts, 0.to_d ].max

  # Payments whose year is not over; see Zakat::Exclusions for what they leave out.
  def exclusions
    @exclusions ||= user.zakat_cycles.paid.to_a.select { |c| c.excluding?(today) }
  end

  def excluded
    @excluded ||= if exclusions.empty?
      0.to_d
    else
      history = Zakat::WealthHistory.new(calculator, from: exclusions.map(&:paid_on).min)
      [ Zakat::Exclusions.held(exclusions, history, today), raw_net ].min
    end
  end

  def net = raw_net - excluded

  # Money and goods held beside gold and silver, after debts.
  def beside_metals
    held = [ cash_line, investments.trading_line, property.for_sale_line, property.rental_line, crypto.line, receivables_part.line ].compact
    [ held.sum(&:amount) - calculator.debts, 0.to_d ].max
  end

  # What counts on a day with no daily record: rented assets, gold and silver,
  # dividends, less the interest left out and the debts set against other assets. An item
  # counts from the day it was entered, since nothing says it was held earlier.
  def standing_income(date)
    items = metals.on_prices_of(date) { standing_items }
    held = items.select { |account, _| account.created_at.to_date <= date }.sum { |_, amount| amount }
    held - calculator.interest_excluded + (calculator.debts_owed - calculator.debts)
  end

  # [cash-like, other, trade goods] that one account adds with the given
  # balances, in the family currency: the cash part includes debts (negative),
  # and trade goods are part of `other`. `rate` converts into the family
  # currency; today's rate when not given, and none is needed when nothing counts.
  def component_parts(account, balance, cash_balance, rate: nil)
    held = other = trade = 0.to_d
    case account.accountable_type
    when "Depository"
      held = cash.counted(account, balance) if account.classification == "asset"
    when "Investment"
      if investments.balance_only?(account)
        other = trade = account.accountable.zakat_purpose == "trading" ? balance : 0
      else
        held = cash_balance
        other = trade = (balance - cash_balance) * investments.trading_share(account)
      end
    when "Vehicle", "Property"
      other = trade = balance if account.accountable.zakat_purpose == "for_sale"
    when "OtherAsset"
      held = balance if account.accountable.zakat_category == "money_owed" && receivables_part.counted_yearly?(account)
    when "Crypto"
      other = balance if crypto.included?
    end
    held -= calculator.debts_part.component(account, balance) if account.classification == "liability"
    parts = [ held.to_d, other.to_d, trade.to_d ]
    return parts if parts.all?(&:zero?)

    rate ||= calculator.convert(1, account.currency)
    parts.map { |part| part * rate }
  end

  private
    attr_reader :calculator

    delegate :user, :cash, :investments, :property, :metals, :crypto, :receivables_part, :today, to: :calculator

    def cash_line
      @cash_line ||= Zakat::Calculator::Line.new(key: :cash, name: I18n.t("zakat.wealth.cash"), amount: cash.amount, note: nil)
    end

    def standing_items
      property.rental_accounts.map { |a| [ a, property.rental_amount(a) ] } +
        metals.counted.map { |a| [ a, metals.value(a) ] } + investments.dividend_items
    end
end
