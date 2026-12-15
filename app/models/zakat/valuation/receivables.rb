# Money the family is owed, and what the school does with it: counted every
# year, owed once it is collected (for every year it was owed, or one), left
# out, or needing a scholar's answer. It depends on whether the debtor admits
# the debt and can pay, and where the debt came from.
class Zakat::Valuation::Receivables < Zakat::Valuation::Part
  def all
    @all ||= other_assets.select { |a| a.accountable.zakat_category == "money_owed" }.map do |account|
      owed = account.accountable
      status = owed.zakat_debtor_status.presence || "solvent_acknowledged"
      origin = owed.zakat_debt_origin.presence || "loan"
      treatment = rules.receivable(status, origin, deferred: owed.zakat_debt_deferred)
      amount = convert(account.balance, account.currency)
      years = treatment.years == :all ? elapsed_years(owed.zakat_debt_since) : 1
      due = treatment.mode == :at_collection ? round_down(amount * money_rate * years) : 0.to_d
      Zakat::Calculator::Receivable.new(account: account, amount: amount, status: status, origin: origin,
                                        treatment: treatment, years: years, collection_due: due)
    end
  end

  def for(account) = all.find { |r| r.account.id == account.id }

  def counted_yearly?(account) = self.for(account)&.treatment&.mode == :yearly

  def line = build_line(:money_owed, yearly.sum(&:amount))

  def items = yearly.map { |r| [ r.account.name, r.amount ] }

  def notices
    all.select { |r| r.treatment.mode == :needs_scholar }
       .map { |r| Zakat::Calculator::Notice.new(name: r.account.name, amount: r.amount, reason: "receivable") }
  end

  private
    def yearly = all.select { |r| r.treatment.mode == :yearly }

    def elapsed_years(since)
      since ? [ (Date.current - since).to_i / hawl_days, 0 ].max : 1
    end
end
