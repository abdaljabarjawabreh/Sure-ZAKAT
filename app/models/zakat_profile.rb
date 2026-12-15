# A user's Zakat settings, and where tracking of their years has reached.
#
# A user without a row reads the defaults (User#zakat_settings builds an unsaved
# one); the row is written the first time something is saved. Readers fall back
# to the default when a stored value is no longer one of the allowed ones.
class ZakatProfile < ApplicationRecord
  belongs_to :user

  validates :madhhab, inclusion: { in: Zakat::MADHHABS }, allow_nil: true
  validates :calendar, inclusion: { in: Zakat::CALENDARS }
  validates :nisab_basis, inclusion: { in: Zakat::NISAB_BASES }
  validates :gold_nisab_grams, inclusion: { in: Zakat::GOLD_NISAB_OPTIONS }
  validates :debt_mode, inclusion: { in: Zakat::DEBT_MODES }
  validates :crypto_status, inclusion: { in: Zakat::CRYPTO_STATUSES }
  validates :gold_price_override, :silver_price_override, :fitr_price_per_kg,
            numericality: { greater_than: 0 }, allow_nil: true

  BOOLEANS = (%i[enabled include_interest shared_with_family animals_by_value] +
              Zakat::FLAGS.map { |flag| :"#{flag}_enabled" }).freeze

  def madhhab = super.presence_in(Zakat::MADHHABS)
  def calendar = super.presence_in(Zakat::CALENDARS) || "hijri"
  def nisab_basis = super.presence_in(Zakat::NISAB_BASES) || "lowest"
  def gold_nisab_grams = super.presence_in(Zakat::GOLD_NISAB_OPTIONS) || Zakat::GOLD_NISAB_OPTIONS.first
  def debt_mode = super.presence_in(Zakat::DEBT_MODES) || "due_within_hawl_only"
  def crypto_status = super.presence_in(Zakat::CRYPTO_STATUSES) || "needs_scholar"
  def fitr_staple = super.presence_in(Zakat::Fitr::STAPLES) || Zakat::Fitr::STAPLES.first

  # A price per gram (family currency) the user typed in, used in place of the live price.
  def metal_price_override(metal)
    value = public_send(:"#{metal}_price_override")
    value if value.to_d.positive?
  end

  # What one of each animal costs in the family currency, as typed: { "sheep" => 200 }.
  def animal_prices = super.to_h.transform_values(&:to_d)

  def flag_enabled?(flag) = public_send(:"#{flag}_enabled?")

  # @param attrs [Hash] any of :enabled, :madhhab, :calendar, :nisab_basis, :gold_nisab_grams, :debt_mode,
  #   :include_interest, :crypto_status, :gold_price_override, :silver_price_override, :reminders,
  #   :<flag>_enabled, :shared_with_family, :fitr_staple, :fitr_price_per_kg, :animals_by_value,
  #   :animal_prices ({ animal => price }; an empty price removes it, others are kept).
  # A value that is not allowed clears the setting, so the default applies.
  def update_preferences(attrs)
    attrs = attrs.to_h.symbolize_keys
    persist { |profile| profile.assign_preferences(attrs) }
  end

  # The Zakat page tour opens by itself until it has been shown once.
  def mark_tour_seen! = persist { |profile| profile.tour_seen = true }

  # --- Tracking: where judging the user's daily wealth has reached ---

  def update_tracking(evaluated_on:, tracked_from:, fingerprint:)
    persist { |profile| profile.assign_attributes(evaluated_on:, evaluated_at: Time.current, tracked_from:, history_fingerprint: fingerprint) }
  end

  def update_evaluated_on(date) = persist { |profile| profile.evaluated_on = date }

  # End dates of years a recalculation removed that the user has not been told about yet.
  def add_removed_years(dates)
    persist { |profile| profile.removed_years = (profile.removed_years + dates).uniq.sort }
  end

  # Returns those dates and forgets them.
  def take_removed_years!
    return [] if removed_years.blank?

    dates = nil
    persist do |profile|
      dates = profile.removed_years
      profile.removed_years = []
    end
    dates
  end

  # Yields the profile to change, then saves it. An existing row is re-read
  # under a lock first, so two requests changing different settings do not
  # overwrite each other. When another request created the row first, the
  # change is applied to that row instead.
  def persist(&change)
    if new_record?
      self.class.transaction(requires_new: true) do
        change.call(self)
        save!
      end
    else
      with_lock do
        change.call(self)
        save!
      end
    end
    self
  rescue ActiveRecord::RecordNotUnique
    raise unless new_record?

    user.reload_zakat_profile.persist(&change)
  end

  protected
    def assign_preferences(attrs)
      self.madhhab = attrs[:madhhab].presence_in(Zakat::MADHHABS) if attrs.key?(:madhhab)
      self.calendar = attrs[:calendar].presence_in(Zakat::CALENDARS) || "hijri" if attrs.key?(:calendar)
      self.nisab_basis = attrs[:nisab_basis].presence_in(Zakat::NISAB_BASES) || "lowest" if attrs.key?(:nisab_basis)
      self.gold_nisab_grams = attrs[:gold_nisab_grams].to_i if attrs.key?(:gold_nisab_grams) && Zakat::GOLD_NISAB_OPTIONS.include?(attrs[:gold_nisab_grams].to_i)
      self.debt_mode = attrs[:debt_mode].presence_in(Zakat::DEBT_MODES) || "due_within_hawl_only" if attrs.key?(:debt_mode)
      self.crypto_status = attrs[:crypto_status].presence_in(Zakat::CRYPTO_STATUSES) || "needs_scholar" if attrs.key?(:crypto_status)
      self.fitr_staple = attrs[:fitr_staple].presence_in(Zakat::Fitr::STAPLES) if attrs.key?(:fitr_staple)
      self.fitr_price_per_kg = positive_or_nil(attrs[:fitr_price_per_kg]) if attrs.key?(:fitr_price_per_kg)
      self.reminders_enabled = boolean(attrs[:reminders]) if attrs.key?(:reminders)
      BOOLEANS.each { |key| self[key] = boolean(attrs[key]) if attrs.key?(key) }
      %w[gold silver].each do |metal|
        key = :"#{metal}_price_override"
        self[key] = positive_or_nil(attrs[key]) if attrs.key?(key)
      end
      return unless attrs.key?(:animal_prices)

      typed = attrs[:animal_prices].to_h.stringify_keys.slice(*Zakat::ANIMALS_OWED).transform_values { |price| price.to_s.to_d }
      self.animal_prices = self[:animal_prices].to_h.merge(typed.transform_values(&:to_s)).select { |_, price| price.to_d.positive? }
    end

  private
    def boolean(value) = ActiveModel::Type::Boolean.new.cast(value) == true

    def positive_or_nil(value)
      amount = value.to_s.to_d
      amount if amount.positive?
    end
end
