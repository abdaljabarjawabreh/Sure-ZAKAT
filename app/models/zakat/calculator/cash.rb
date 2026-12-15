# Cash the owner holds: bank-type accounts and the cash in investment accounts, less
# the interest earned in the last year unless the user chose to count it.
class Zakat::Calculator::Cash < Zakat::Calculator::Part
  InterestEntry = Data.define(:date, :name, :amount)

  def initialize(calculator, change: 0)
    super(calculator)
    @change = change.to_d
  end

  # Cash before the interest is taken off; `change` is the what-if amount that came or went.
  def gross
    @gross ||= of_type("Depository").sum { |a| convert(counted(a, a.balance), a.currency) } +
               cash_investments.sum { |a| convert(a.cash_balance, a.currency) } + @change
  end

  def amount = gross - interest_excluded

  # Cash the owner could spend.
  def spendable = [ gross, 0.to_d ].max

  # What a bank-type account adds to cash. Cash in hand can't be below zero, unlike
  # an overdraft, so a Cash account that went negative only means cash that was never
  # added to it (Zakat paid in cash is recorded there): it counts as nothing, and
  # doesn't lower the Zakat on the rest.
  def counted(account, balance)
    account.subtype == "cash" ? [ balance, 0.to_d ].max : balance
  end

  # Interest earned in the last year, kept out of the base unless the user
  # chose to include it. It cannot exceed the cash it sits in.
  def interest_excluded
    @interest_excluded ||= settings.include_interest? ? 0.to_d : [ interest_total, gross ].min
  end

  def interest_total
    @interest_total ||= interest_entries.sum(&:amount)
  end

  # The transactions of the last year taken to be interest, in the family currency.
  def interest_entries
    @interest_entries ||= (deposit_interest + trade_interest)
      .map { |date, name, amount, cur| InterestEntry.new(date: date, name: name, amount: convert(amount.abs, cur)) }
      .sort_by(&:date).reverse
  end

  # The accounts behind the cash line, and the interest taken off.
  def items
    of_type("Depository").map { |a| [ a.name, convert(counted(a, a.balance), a.currency) ] } +
      cash_investments.map { |a| [ a.name, convert(a.cash_balance, a.currency) ] } +
      [ [ I18n.t("zakat.wealth.interest"), -interest_excluded ] ]
  end

  private
    def cash_investments = of_type("Investment").reject { |a| calculator.balance_only?(a) }

    def since = Date.current - hawl_days

    def deposit_interest
      words = Zakat::INTEREST_WORDS.map { |w| "%#{w}%" }
      Entry.where(account_id: of_type("Depository").map(&:id), entryable_type: "Transaction", excluded: false, date: since..Date.current)
           .where("entries.amount < 0")
           .joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
           .joins("LEFT JOIN categories ON categories.id = transactions.category_id")
           .where("categories.name ILIKE ANY (ARRAY[:words]) OR entries.name ILIKE ANY (ARRAY[:words])", words: words)
           .pluck("entries.date", "entries.name", "entries.amount", "entries.currency", "categories.name")
           .select { |_, name, _, _, category| [ name, category ].any? { |text| text.to_s.match?(Zakat::INTEREST_PATTERN) } }
           .map { |row| row.first(4) }
    end

    def trade_interest
      Entry.where(account_id: of_type("Investment").map(&:id), entryable_type: "Trade", excluded: false, date: since..Date.current)
           .joins("INNER JOIN trades ON trades.id = entries.entryable_id")
           .where(trades: { investment_activity_label: "Interest" })
           .pluck("entries.date", "entries.name", "entries.amount", "entries.currency")
    end
end
