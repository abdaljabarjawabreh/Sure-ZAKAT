# Records Zakat given, or plans it: one recipient, in one payment or in monthly
# instalments. When the first is already paid, the rest are planned.
class Zakat::PaymentForm
  include ActiveModel::Model
  include ActiveModel::Attributes

  MAX_INSTALMENTS = 24

  attribute :amount, :decimal
  attribute :recipient, :string
  attribute :recipient_category, :string
  attribute :payment_method, :string, default: "money"
  attribute :status, :string, default: "paid"
  attribute :date, :date
  attribute :instalments, :integer, default: 1
  attribute :note, :string

  attr_accessor :holder, :tracker

  validates :amount, numericality: { greater_than: 0, less_than: 10**14 }
  validates :date, presence: true
  validates :status, inclusion: { in: ZakatPayment::STATUSES }
  validates :instalments, inclusion: { in: 1..MAX_INSTALMENTS }
  validate :parts_are_not_zero
  validate :paid_date_is_not_ahead
  validate :advance_is_allowed

  def self.model_name = ActiveModel::Name.new(self, nil, "ZakatPayment")

  # nil when `amount` may be paid today.
  def self.advance_error(tracker, amount)
    return if amount <= tracker.remaining_due || tracker.advance_allowed?
    return I18n.t("zakat.payments.errors.below_nisab") unless tracker.calculator.nisab_reached?

    I18n.t("zakat.payments.errors.too_early", days: tracker.rules.early_payment_days)
  end

  def currency = tracker.calculator.currency

  def save
    return false unless valid?

    holder.with_lock do
      parts.each_with_index do |part, index|
        paid = status == "paid" && index.zero?
        day = date.advance(months: index)
        holder.zakat_payments.create!(
          status: paid ? "paid" : "planned", amount: part, currency: currency, paid_on: (day if paid), planned_on: (day unless paid),
          recipient: recipient.presence, recipient_category: recipient_category.presence, payment_method: payment_method, note: note.presence
        )
      end
      tracker.refresh!
    end
    true
  rescue ActiveRecord::RecordInvalid => e
    e.record.errors.each { |error| errors.add(:base, error.full_message) }
    false
  end

  private
    # Equal parts, the last taking what rounding leaves.
    def parts
      each = Zakat.round_down(amount / instalments, currency)
      Array.new(instalments - 1, each) + [ amount - each * (instalments - 1) ]
    end

    def parts_are_not_zero
      return if errors.any?

      errors.add(:amount, :greater_than, count: 0) if parts.any? { |part| !part.positive? }
    end

    def paid_date_is_not_ahead
      errors.add(:date, I18n.t("zakat.payments.errors.future")) if status == "paid" && date&.future?
    end

    # More than is due is Zakat paid ahead, which each school limits.
    def advance_is_allowed
      return if errors.any? || status != "paid"

      message = self.class.advance_error(tracker, parts.first)
      errors.add(:base, message) if message
    end
end
