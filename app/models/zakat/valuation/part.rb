# One kind of wealth the Zakat::Calculator values: cash, stocks, property,
# gold and silver, crypto, money owed, debts, livestock or crops. A part reads
# the accounts, rules, settings and currency conversion of the calculator it
# belongs to, so every part sees the same accounts and the same what-if.
class Zakat::Valuation::Part
  def initialize(calculator)
    @calculator = calculator
  end

  private
    attr_reader :calculator

    delegate :user, :settings, :rules, :accounts, :other_assets, :of_type, :convert, :currency,
             :hawl_days, :money_rate, :round_down, :today, :prices, to: :calculator

    def build_line(key, amount, note = nil)
      Zakat::Calculator::Line.new(key: key, name: I18n.t("zakat.wealth.#{key}"), amount: amount, note: note)
    end
end
