# One area of the Zakat::Calculator (cash, debts, livestock, crops). A part reads the
# accounts, rules, settings and currency conversion of the calculator it belongs to,
# so every part sees the same accounts and the same what-if.
class Zakat::Calculator::Part
  def initialize(calculator)
    @calculator = calculator
  end

  private
    attr_reader :calculator

    delegate :user, :settings, :rules, :accounts, :other_assets, :of_type, :convert, :currency,
             :hawl_days, :round_down, to: :calculator
end
