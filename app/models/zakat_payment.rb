# Zakat given, or planned to be given, to one recipient: one charity, one
# instalment, or a payment made ahead of the year end.
#
# Payments are not tied to a year. What has been paid is a credit, and
# Zakat::Tracker uses it up on the completed years it covers, oldest first.
# What is left over counts towards the next year.
class ZakatPayment < ApplicationRecord
  STATUSES = %w[planned paid].freeze
  METHODS = %w[money goods].freeze

  belongs_to :user
  belongs_to :zakat_dependant, optional: true

  before_validation { self.user ||= zakat_dependant&.user }

  validates :status, inclusion: { in: STATUSES }
  validates :payment_method, inclusion: { in: METHODS }
  validates :recipient_category, inclusion: { in: Zakat::RECIPIENT_CATEGORIES }, allow_blank: true
  validates :amount, numericality: { greater_than: 0, less_than: 10**14 }
  validates :currency, presence: true
  validates :recipient, :note, length: { maximum: 200 }
  validates :paid_on, presence: true, if: :paid?
  validates :planned_on, presence: true, unless: :paid?
  validate :paid_on_is_not_ahead

  scope :paid, -> { where(status: "paid") }
  scope :planned, -> { where(status: "planned") }
  scope :with_credit, -> { paid.where("applied < amount") }

  def paid? = status == "paid"

  def credit = paid? ? amount - applied : 0.to_d

  # Once part of it has closed a year, it is part of that year's record.
  def used? = applied.positive?

  # Allocation and removal take the same holder lock. A payment loaded before
  # the lock was acquired may have been applied while this request waited.
  def remove_if_unused
    (zakat_dependant || user).with_lock do
      lock!
      next false if used?

      destroy!
      true
    end
  end

  def overdue? = !paid? && planned_on < Date.current

  private
    def paid_on_is_not_ahead
      errors.add(:paid_on, :less_than_or_equal_to, count: I18n.l(Date.current)) if paid_on&.future?
    end
end
