# Zakat al-Fitr: an amount of food for each person, given before the Eid prayer
# that ends Ramadan. It is owed per person, not on wealth.
#
# One sa' of the staple: in the Hanafi school 3.25 kg of dates or barley, or half
# a sa' (1.625 kg) of wheat or raisins; for the others about 3 kg of the local
# staple. Only the Hanafi school accepts its value in money.
class Zakat::Fitr
  STAPLES = %w[wheat dates barley raisins rice].freeze
  HANAFI_KILOS = { "wheat" => BigDecimal("1.625"), "raisins" => BigDecimal("1.625") }.freeze
  HANAFI_SA = BigDecimal("3.25")
  SA = BigDecimal("3")

  # How long after Eid the page keeps showing the Ramadan that ended.
  SHOWN_AFTER_EID = 30

  Person = Data.define(:key, :name, :relation, :payment) do
    def paid? = payment.present?
  end

  def initialize(user, today: Date.current)
    @user = user
    @today = today
  end

  def rules = @rules ||= Zakat::Rules.for(@user.zakat_madhhab)

  def currency = @user.family.currency

  def staple = @user.zakat_fitr_staple

  def kilos_each = rules.hanafi? ? HANAFI_KILOS.fetch(staple, HANAFI_SA) : SA

  # The Hijri year of the Ramadan in question, and its Eid (1 Shawwal) and first day.
  def hijri_year
    @hijri_year ||= begin
      year, = Zakat::Hijri.from_date(@today)
      eid_of(year) + SHOWN_AFTER_EID >= @today ? year : year + 1
    end
  end

  def eid_on = eid_of(hijri_year)

  def ramadan_on = Date.jd(Zakat::Hijri.to_jd(hijri_year, 9, 1))

  def days_left = [ (eid_on - @today).to_i, 0 ].max

  # nil unless the school accepts money and a price per kilo was given.
  def value_each
    price = @user.zakat_fitr_price_per_kg
    Zakat.round_down(kilos_each * price, currency) if price && rules.pay_by_value?
  end

  # The user and every dependant marked as paid for.
  def people
    @people ||= begin
      paid = @user.zakat_fitr_payments.where(hijri_year: hijri_year).index_by(&:person_key)
      own = Person.new(key: "self", name: @user.display_name, relation: nil, payment: paid["self"])
      [ own ] + @user.zakat_dependants.by_name.where(pays_fitr: true).map do |d|
        Person.new(key: d.id, name: d.name, relation: d.relation, payment: paid[d.id])
      end
    end
  end

  def unpaid = people.reject(&:paid?)

  def total_kilos = kilos_each * people.size

  def remaining_kilos = kilos_each * unpaid.size

  def remaining_value = value_each && value_each * unpaid.size

  # Marks one person, or everyone left when `key` is nil. Returns how many.
  def pay!(key = nil)
    @user.with_lock do
      @people = nil
      chosen = unpaid.select { |person| key.nil? || person.key == key }
      chosen.each do |person|
        @user.zakat_fitr_payments.create!(
          person_key: person.key, name: person.name, hijri_year: hijri_year, staple: staple, kilos: kilos_each,
          paid_value: value_each, currency: currency, paid_on: @today
        )
      end
      @people = nil
      chosen.size
    end
  end

  def undo!(key)
    @people = nil
    @user.zakat_fitr_payments.where(hijri_year: hijri_year, person_key: key).destroy_all.any?
  end

  private
    def eid_of(year) = Date.jd(Zakat::Hijri.to_jd(year, 10, 1))
end
