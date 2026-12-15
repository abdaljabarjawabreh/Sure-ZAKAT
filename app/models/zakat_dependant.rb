# Someone whose Zakat the user looks after and who has no login: a child, a
# spouse, a parent. Accounts given to them are judged as theirs, with their own
# nisab and their own year: the schools judge each person's wealth alone.
#
# It answers to the same questions as User (zakat_settings, zakat_tracking,
# zakat_accounts), so Zakat::Calculator and Zakat::Tracker work for either. The
# settings followed are the user's; the tracking is the dependant's own.
class ZakatDependant < ApplicationRecord
  RELATIONS = %w[spouse child parent other].freeze
  # Animals and crops stay with the user: their years are kept per user.
  ASSIGNABLE_TYPES = %w[Depository Investment Crypto Property Vehicle OtherAsset].freeze

  belongs_to :user
  # A person with years or payments on record is archived, not removed. These
  # come first so that nothing else is touched when removal is refused.
  has_many :zakat_cycles, dependent: :restrict_with_error
  has_many :zakat_payments, dependent: :restrict_with_error
  has_many :accounts, dependent: :nullify

  validates :name, presence: true, length: { maximum: 100 }
  validates :relation, inclusion: { in: RELATIONS }
  validates :adult_since, comparison: { less_than_or_equal_to: -> { Date.current } }, allow_nil: true

  # The day "under age" is unticked is the day the person came of age, unless
  # another date is given.
  before_validation do
    if minor?
      self.adult_since = nil
    elsif minor_changed? && adult_since.blank?
      self.adult_since = Date.current
    end
  end

  scope :active, -> { where(archived: false) }
  # The ones shown: not archived.
  scope :by_name, -> { active.order(:name) }

  delegate :family, to: :user

  def zakat_settings = user.zakat_settings

  # Where judging this person's wealth has reached; kept in the `tracking` column.
  def zakat_tracking = self

  # Accounts of `user` that can be given to a dependant.
  def self.assignable_accounts(user)
    user.family.accounts.visible.where(owner_id: user.id, accountable_type: ASSIGNABLE_TYPES).includes(:accountable).order(:name)
        .reject { |account| (Zakat::LIVESTOCK_CATEGORIES + %w[crops]).include?(account.accountable.try(:zakat_category)) }
  end

  def zakat_accounts = family.accounts.where(owner_id: user_id, zakat_dependant_id: id)

  # Animals and crops are the user's.
  def zakat_kind_payments = ZakatKindPayment.none

  # In the Hanafi school a child owes no Zakat on money.
  def exempt? = minor? && Zakat::Rules.for(zakat_settings.madhhab).child_exempt?

  # Where a child owes nothing (Hanafi), no day before coming of age is judged:
  # the year starts then at the earliest. Nil where the schools charge a
  # child's wealth, or nothing changed.
  def zakat_judged_from = (adult_since if !minor? && Zakat::Rules.for(zakat_settings.madhhab).child_exempt?)

  # Replaces the accounts given to this person with the ones listed.
  def assign_accounts(ids)
    allowed = self.class.assignable_accounts(user).map(&:id)
    chosen = Array(ids) & allowed
    transaction do
      accounts.where.not(id: chosen).update_all(zakat_dependant_id: nil)
      Account.where(id: chosen).update_all(zakat_dependant_id: id)
    end
    accounts.reset
  end

  # --- Tracking, as ZakatProfile answers it for the user ---

  def evaluated_on = tracked_date("evaluated_on")

  def tracked_from = tracked_date("tracked_from")

  def history_fingerprint = tracking["fingerprint"]

  def update_tracking(evaluated_on:, tracked_from:, fingerprint:)
    update!(tracking: tracking.merge("evaluated_on" => evaluated_on.iso8601, "tracked_from" => tracked_from.iso8601, "fingerprint" => fingerprint))
  end

  # The message about a removed year is for the user's own page only.
  def add_removed_years(_dates) = nil

  private
    def tracked_date(key)
      Date.iso8601(tracking[key].to_s)
    rescue Date::Error
      nil
    end
end
