# Stocks and investment accounts. Trading stock counts at full value. Long-term
# stock owes Zakat on the dividends paid to the owner, unless the company pays
# Zakat itself; the owner says how much was paid. A stock's purpose is the one
# set on the holding, else its account's.
class Zakat::Valuation::Investments < Zakat::Valuation::Part
  def holdings
    @holdings ||= of_type("Investment").flat_map { |a| a.current_holdings.to_a }
  end

  def purpose_for(holding)
    purposes[[ holding.account_id, holding.security_id ]]&.purpose || holding.account.accountable.zakat_purpose
  end

  # An investment account entered as a single balance, with no holdings. Its
  # balance is taken to be stock, counted by the account's own purpose.
  def balance_only?(account)
    account.accountable_type == "Investment" && holdings.none? { |h| h.account_id == account.id }
  end

  # The part of one account's holdings that is trading stock, by value.
  def trading_share(account)
    @trading_shares ||= {}
    @trading_shares[account.id] ||= begin
      held = holdings.select { |h| h.account_id == account.id }
      total = held.sum { |h| h.amount_in_account_currency(unconvertible: 0) }
      trading = held.select { |h| purpose_for(h) == "trading" }.sum { |h| h.amount_in_account_currency(unconvertible: 0) }
      total.positive? ? trading / total : 0.to_d
    end
  end

  def trading_line
    total = holdings.select { |h| purpose_for(h) == "trading" }.sum { |h| holding_value(h) }
    build_line(:trading_stocks, total + balance_only_total("trading"))
  end

  def long_term_line = build_line(:long_term_stocks, dividend_items.sum { |_, amount| amount })

  def trading_items
    holdings.select { |h| purpose_for(h) == "trading" }.map { |h| [ h.name, holding_value(h) ] } +
      of_type("Investment").select { |a| balance_only?(a) && a.accountable.zakat_purpose == "trading" }.map { |a| [ a.name, convert(a.balance, a.currency) ] }
  end

  def long_term_items = dividend_items.map { |a, amount| [ a.name, amount ] }

  # [account, dividends in the family currency] for the dividends to count:
  # those the owner says are not held in any account here. The rest are
  # already in a cash balance and would count twice.
  def dividend_items
    @dividend_items ||= entered_dividends.filter_map { |account, amount, outside, _| [ account, amount ] if outside }
  end

  # Dividends already in a cash balance, shown with no amount of their own.
  def dividends_in_cash_items
    dividends_in_cash.map do |_, amount, _, name|
      Zakat::Calculator::Item.new(name: I18n.t("zakat.dividends_in_cash", name: name, amount: Money.new(amount, currency).format), amount: 0.to_d)
    end
  end

  # Long-term stock whose dividends are not given: shown, not counted.
  def stocks_without_share
    held = holdings.select { |h| purpose_for(h) == "long_term" && holding_dividends(h).nil? }
                   .map { |h| Zakat::Calculator::Notice.new(name: h.name, amount: holding_value(h), reason: "stock_share") }
    entered = long_term_accounts.select { |a| account_dividends(a).nil? }
                                .map { |a| Zakat::Calculator::Notice.new(name: a.name, amount: convert(a.balance, a.currency), reason: "stock_share") }
    held + entered
  end

  private
    def purposes
      @purposes ||= ZakatSecurityPurpose.where(account_id: accounts.map(&:id)).index_by { |p| [ p.account_id, p.security_id ] }
    end

    def balance_only_total(purpose)
      of_type("Investment").select { |a| balance_only?(a) && a.accountable.zakat_purpose == purpose }
                           .sum { |a| convert(a.balance, a.currency) }
    end

    # [account, amount, held outside, name] for every dividend entered on a
    # long-term stock the company does not pay Zakat on.
    def entered_dividends
      @entered_dividends ||= begin
        held = holdings.select { |h| purpose_for(h) == "long_term" }.filter_map do |h|
          amount = holding_dividends(h)
          [ h.account, convert(amount, h.account.currency), dividends_outside?(h), h.name ] if amount
        end
        entered = long_term_accounts.filter_map do |a|
          amount = account_dividends(a)
          [ a, convert(amount, a.currency), a.accountable.zakat_dividends_outside, a.name ] if amount
        end
        held + entered
      end
    end

    def dividends_outside?(holding)
      record = purposes[[ holding.account_id, holding.security_id ]]
      record&.dividends_amount ? record.dividends_outside : holding.account.accountable.zakat_dividends_outside
    end

    def dividends_in_cash = entered_dividends.reject { |_, amount, outside, _| outside || amount.zero? }

    def long_term_accounts
      of_type("Investment").select { |a| balance_only?(a) && a.accountable.zakat_purpose == "long_term" }
    end

    def holding_value(holding) = convert(holding.amount_in_account_currency(unconvertible: 0), holding.account.currency)

    # Dividends paid on a long-term holding, in its account's currency: 0 when
    # the company pays Zakat itself, nil while the owner has not said.
    def holding_dividends(holding)
      record = purposes[[ holding.account_id, holding.security_id ]]
      terms = holding.account.accountable
      return 0.to_d if record ? record.company_pays : terms.zakat_company_pays

      (record&.dividends_amount || terms.zakat_dividends)&.to_d
    end

    # The same for an investment account entered as a single balance.
    def account_dividends(account)
      terms = account.accountable
      return 0.to_d if terms.zakat_company_pays

      terms.zakat_dividends&.to_d
    end
end
