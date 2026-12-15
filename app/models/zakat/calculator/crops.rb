# Crops owed in kind: each harvest owes once, however long it is kept, at the
# rate its irrigation sets. A harvest is its account and its harvest date.
class Zakat::Calculator::Crops < Zakat::Calculator::Part
  # `payment` is the ZakatKindPayment that already covers it, if any.
  Harvest = Data.define(:account, :kg, :harvested_on, :irrigation, :due_kg, :payment, :debt_needs_scholar) do
    def paid? = !payment.nil?
    def owed? = due_kg.positive? && !paid?
  end

  def harvests
    return [] unless settings.crops_enabled?

    @harvests ||= other_assets.select { |a| a.accountable.zakat_category == "crops" }.map { |account| harvest_of(account) }
  end

  # The harvest on this account that still owes, if any.
  def owed_on(account_id) = harvests.find { |h| h.account.id == account_id && h.owed? }

  private
    def harvest_of(account)
      owned = account.accountable
      kg = owned.zakat_quantity.to_d
      payment = payments.find { |p| p.account_id == account.id && p.harvested_on == owned.zakat_harvested_on }
      Harvest.new(account: account, kg: kg, harvested_on: owned.zakat_harvested_on, irrigation: owned.zakat_irrigation,
                  due_kg: rules.crop_due_kg(kg, owned.zakat_irrigation), payment: payment,
                  debt_needs_scholar: rules.crop_debt_deduction == :needs_scholar && owes_money?)
    end

    def owes_money? = accounts.any? { |a| a.classification == "liability" && a.balance.positive? }

    def payments
      @payments ||= user.zakat_kind_payments.where(kind: "crop").newest_first.to_a
    end
end
