# The debts set against the wealth: which debts count (the user's debt mode and the
# school's rule), and what the family owns that could pay them instead.
class Zakat::Calculator::Debts < Zakat::Calculator::Part
  # What is taken off the wealth for debts, after the school's rules.
  def amount
    @amount ||= begin
      remaining = [ owed - offset, 0.to_d ].max
      case rules.debt_effect
      when :none then 0.to_d
      when :cash_only then [ remaining, calculator.cash.amount ].min
      else remaining
      end
    end
  end

  # Debts owed, in the family currency, that the school and the chosen mode
  # count against the wealth, before any offset.
  def owed
    @owed ||= liabilities.sum { |a| convert(component(a, a.balance), a.currency) }
  end

  # What other goods cover of the debts, so that much does not come off the wealth.
  def covered_by_goods = [ offset, owed ].min

  # The part of one liability that counts as a debt, in its own currency.
  def component(account, balance)
    return 0.to_d if rules.debt_effect == :none

    case settings.debt_mode
    when "none" then 0.to_d
    when "all" then balance.to_d
    else due_within_year(account, balance.to_d)
    end
  end

  def items = liabilities.map { |a| [ a.name, convert(component(a, a.balance), a.currency) ] }

  private
    def liabilities = accounts.select { |a| a.classification == "liability" }

    # Only what falls due inside the next year: twelve instalments of a loan;
    # a card or other debt is due in full.
    def due_within_year(account, balance)
      return balance unless account.accountable_type == "Loan"

      loan = account.accountable
      payment = loan.monthly_payment&.amount
      payment ||= (loan.original_balance.amount / loan.term_months if loan.term_months.to_i.positive?)
      payment ? [ balance, payment.to_d * 12 ].min : balance
    rescue StandardError => e
      Zakat.capture_failure("Loan instalment could not be worked out; the whole balance counts as due",
                            error: e, source: "Zakat::Calculator::Debts#due_within_year", account: account)
      balance
    end

    # What the family owns and could sell to pay its debts, and that no Zakat
    # is due on: the home does not count. The Maliki school only counts what
    # has been owned for a year, land and other spare property included.
    def offset
      @offset ||= begin
        sellable = offset_assets
        sellable = sellable.select { |a| a.start_date <= Date.current - hawl_days } if rules.madhhab == "maliki"
        sellable.sum { |a| convert(offset_value(a), a.currency) }
      end
    end

    def offset_assets
      accounts.select do |a|
        next false unless a.classification == "asset"

        case a.accountable_type
        when "Vehicle" then a.accountable.zakat_purpose != "for_sale"
        when "Property" then a.accountable.zakat_purpose == "rental" || spare_property?(a)
        when "OtherAsset" then a.accountable.zakat_category.blank?
        when "Crypto" then !calculator.include_crypto?
        when "Investment" then true
        else false
        end
      end
    end

    # Personal property the Maliki school can set against a debt. Only the
    # kinds that are clearly not the family's home; one with no kind given is
    # taken to be the home.
    def spare_property?(account)
      rules.madhhab == "maliki" && account.accountable.zakat_purpose != "for_sale" &&
        Zakat::SPARE_PROPERTY_SUBTYPES.include?(account.accountable.subtype)
    end

    # Investments offer only long-term stock: trading stock is already zakatable.
    def offset_value(account)
      return account.balance unless account.accountable_type == "Investment"
      return (account.accountable.zakat_purpose == "long_term" ? account.balance : 0) if calculator.balance_only?(account)

      (account.balance - account.cash_balance) * (1 - calculator.trading_share(account))
    end
end
