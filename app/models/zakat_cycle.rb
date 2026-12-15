# One Hawl: the year a person's wealth has to stay above the nisab before
# Zakat falls due on it. Open cycles are `active` (the year is running) or
# `due` (the year is complete and Zakat is owed); the rest are closed:
# `paid`, `lapsed` (reached the end of the year below the nisab) or `broken`
# (fell below the nisab, which resets the year for every school but Hanafi).
#
# A paid cycle keeps what contributed to it in `snapshot`, and its
# `paid_net` is left out of later calculations until `ends_on`. For the
# schools that give each receipt its own year, a cycle is one receipt and
# `lot_net` is the money it covers.
#
# Statuses change only through Zakat::Hawl::Transitions (mature!, break!,
# lapse!, settle!), which refuses any other change.
class ZakatCycle < ApplicationRecord
  include Zakat::Hawl::Transitions

  STATUSES = %w[active due paid lapsed broken].freeze
  OPEN_STATUSES = %w[active due].freeze

  belongs_to :user
  belongs_to :zakat_dependant, optional: true

  before_validation { self.user ||= zakat_dependant&.user }

  validates :started_on, :ends_on, presence: true
  validates :calendar, inclusion: { in: Zakat::CALENDARS }
  validates :status, inclusion: { in: STATUSES }

  scope :open, -> { where(status: OPEN_STATUSES) }
  scope :paid, -> { where(status: "paid") }
  scope :newest_first, -> { order(paid_on: :desc, started_on: :desc) }
  # Payments made together are logged once, on the first of their cycles.
  scope :logged, -> { where("zakat_cycles.snapshot ->> 'grouped' IS DISTINCT FROM 'true'") }

  def open? = OPEN_STATUSES.include?(status)
  def due? = status == "due"
  def paid? = status == "paid"

  def days_left(today = Date.current)
    [ (ends_on - today).to_i, 0 ].max
  end

  def days_total = (ends_on - started_on).to_i

  def percent_elapsed(today = Date.current)
    return 100 if days_total.zero?

    [ [ ((today - started_on).to_f / days_total * 100).round, 0 ].max, 100 ].min
  end

  # Whether this cycle's paid money is still left out of new calculations.
  def excluding?(date = Date.current)
    paid? && paid_on <= date && date < ends_on
  end
end
