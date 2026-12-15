# Vehicles and property, by what the owner holds them for: for sale they are
# trade goods and count at full value; rented out, the rental income counts.
# Those kept for use owe nothing.
class Zakat::Valuation::Property < Zakat::Valuation::Part
  def for_sale_accounts = owned.select { |a| a.accountable.zakat_purpose == "for_sale" }
  def rental_accounts = owned.select { |a| a.accountable.zakat_purpose == "rental" }

  def for_sale_line = build_line(:for_sale, for_sale_accounts.sum { |a| convert(a.balance, a.currency) })
  def rental_line = build_line(:rental_income, rental_accounts.sum { |a| rental_amount(a) })

  def for_sale_items = for_sale_accounts.map { |a| [ a.name, convert(a.balance, a.currency) ] }
  def rental_items = rental_accounts.map { |a| [ a.name, rental_amount(a) ] }

  def rental_amount(account) = convert(account.accountable.zakat_rental_income.to_d, account.currency)

  private
    def owned = of_type("Vehicle") + of_type("Property")
end
