# Records the crop owed on one harvest as paid. A crop is paid in kind, so no
# expense is added; the record covers the harvest from now on.
class Zakat::Payments::Crop
  def self.call(user, account_id) = new(user).call(account_id)

  def initialize(user)
    @user = user
  end

  # Returns the ZakatKindPayment, or nil when nothing is owed on that harvest.
  def call(account_id)
    calculator = Zakat::Calculator.new(@user)
    harvest = calculator.crops.owed_on(account_id.to_s)
    return unless harvest

    @user.zakat_kind_payments.create!(
      kind: "crop", category: "crops", name: harvest.account.name, quantity: harvest.kg, irrigation: harvest.irrigation,
      account: harvest.account, harvested_on: harvest.harvested_on, due: { "kg" => harvest.due_kg.to_s },
      paid_on: Date.current, ends_on: calculator.year_end(Date.current)
    )
  end
end
