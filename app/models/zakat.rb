module Zakat
  PURPOSES = %w[personal rental for_sale].freeze

  # Set in the `extra` of the expense recorded for a Zakat payment (Zakat::Payments::Donation), so a bank
  # import of the same payment can be linked to it instead of added twice.
  PAYMENT_MARKER = "zakat_payment".freeze

  # Experimental parts, each off until turned on in Settings > Preferences. Off
  # hides it and leaves its amounts out; the records are kept.
  FLAGS = %w[family livestock crops planning assistant reminders].freeze
  LIVESTOCK_CATEGORIES = %w[camels sheep cows].freeze
  # grazing: on open pasture most of the year; fed: by the owner; working: ploughing, carrying.
  GRAZING_STATUSES = %w[grazing fed working].freeze
  # Gold and silver are priced from their weight when it is given, otherwise
  # at their balance; worn jewellery is always taken at its balance.
  METAL_CATEGORIES = %w[gold silver jewellery].freeze
  OTHER_ASSET_CATEGORIES = (METAL_CATEGORIES + LIVESTOCK_CATEGORIES + %w[money_owed crops]).freeze
  IRRIGATIONS = %w[rain mixed paid].freeze
  METAL_USES = %w[savings worn_jewelry trade rented].freeze
  KARATS = [ 24, 22, 21, 18, 14 ].freeze

  # Property subtypes that are not where the family lives.
  SPARE_PROPERTY_SUBTYPES = %w[plot agri_land commercial investment_property second_home].freeze

  # Words that mark a transaction as interest, matched whole.
  INTEREST_WORDS = [ "interest", "فائدة", "الفائدة", "فوائد", "الفوائد", "ربا", "الربا" ].freeze
  INTEREST_PATTERN = /(?<![[:alpha:]])(?:#{INTEREST_WORDS.join("|")})(?![[:alpha:]])/i

  # No currency prices a gram of gold or silver above this; more is a typing slip.
  MAX_METAL_PRICE = 10**10

  # `lowest` tests against whichever of the two thresholds is smaller.
  NISAB_BASES = %w[lowest gold silver].freeze
  MADHHABS = %w[hanafi maliki shafii hanbali].freeze

  # Grams of pure metal. The Hanafi school counts 20 mithqal and 200 dirham in
  # its own weights; the other three use 85 g and 595 g.
  NISAB_GRAMS = {
    "hanafi" => { "gold" => BigDecimal("87.48"), "silver" => BigDecimal("612.36") },
    "default" => { "gold" => BigDecimal("85"), "silver" => BigDecimal("595") }
  }.freeze
  # Ibn Baz counts the gold nisab as 92 g; offered as an option.
  GOLD_NISAB_OPTIONS = [ 85, 92 ].freeze

  # Hijri is the real lunar year (354 or 355 days). The Gregorian year is not
  # a ruling: its 2.577% rate is only the lunar rate scaled to 365 days.
  CALENDARS = %w[hijri gregorian].freeze
  HAWL_DAYS = { "hijri" => 354, "gregorian" => 365 }.freeze
  MONEY_RATES = { "hijri" => BigDecimal("0.025"), "gregorian" => BigDecimal("0.02577") }.freeze

  DEBT_MODES = %w[due_within_hawl_only all none].freeze
  CRYPTO_STATUSES = %w[needs_scholar include_at_market_value].freeze

  DEBTOR_STATUSES = %w[solvent_acknowledged insolvent_acknowledged delaying denied_with_proof denied_no_proof].freeze
  DEBT_ORIGINS = %w[loan trade_sale non_trade_sale dowry_khul_diya gift_or_inheritance].freeze

  # The animals that can be owed on a herd; translated under zakat.animals.
  ANIMALS_OWED = %w[sheep bint_makhad bint_labun hiqqa jadha tabi musinna].freeze

  # Those who may receive Zakat (Quran 9:60).
  RECIPIENT_CATEGORIES = %w[poor needy collectors hearts_reconciled captives debtors in_gods_way traveller].freeze

  # Records a failure that Zakat works around (a missing price, a loan it cannot read) in
  # the debug log, so support can see why a figure fell back to a default.
  def self.capture_failure(message, source:, error: nil, family: nil, user: nil, account: nil, **metadata)
    metadata = { error_class: error.class.name, error_message: error.message, **metadata } if error
    DebugLogEntry.capture(
      category: "zakat", level: "warn", message: message, source: source, family: family, user: user, account: account,
      metadata: metadata
    )
  end

  # An amount of money rounded down to the smallest unit of its currency.
  def self.round_down(amount, currency)
    amount.to_d.floor(Money::Currency.new(currency).default_precision)
  rescue Money::Currency::UnknownCurrencyError
    amount.to_d.floor(2)
  end
end
