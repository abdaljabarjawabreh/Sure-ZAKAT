require "test_helper"

class ZakatProfileTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @user.zakat_profile&.destroy!
    @user.reload
  end

  test "a user without a row reads the defaults and nothing is written" do
    settings = @user.zakat_settings

    assert settings.new_record?
    assert_not settings.enabled?
    assert_nil settings.madhhab
    assert_equal "hijri", settings.calendar
    assert_equal "lowest", settings.nisab_basis
    assert_equal 85, settings.gold_nisab_grams
    assert_equal "due_within_hawl_only", settings.debt_mode
    assert_equal "needs_scholar", settings.crypto_status
    assert_equal Zakat::Fitr::STAPLES.first, settings.fitr_staple
    assert_nil settings.metal_price_override("gold")
    assert_equal 0, ZakatProfile.where(user: @user).count
  end

  test "saving a setting writes the row once and keeps the other settings" do
    @user.zakat_settings.update_preferences(enabled: "1", madhhab: "maliki")
    @user.zakat_settings.update_preferences(calendar: "gregorian", silver_price_override: "1.5")

    profile = @user.reload.zakat_settings
    assert_equal 1, ZakatProfile.where(user: @user).count
    assert profile.enabled?
    assert_equal "maliki", profile.madhhab
    assert_equal "gregorian", profile.calendar
    assert_equal BigDecimal("1.5"), profile.metal_price_override("silver")
  end

  test "a value that is not allowed falls back to the default" do
    @user.zakat_settings.update_preferences(madhhab: "unknown", calendar: "julian", gold_nisab_grams: "70", silver_price_override: "-3")

    profile = @user.reload.zakat_settings
    assert_nil profile.madhhab
    assert_equal "hijri", profile.calendar
    assert_equal 85, profile.gold_nisab_grams
    assert_nil profile.silver_price_override
  end

  test "flags are read by name" do
    @user.zakat_settings.update_preferences(livestock_enabled: true, reminders: true)

    assert @user.zakat_settings.flag_enabled?("livestock")
    assert @user.zakat_settings.flag_enabled?("reminders")
    assert_not @user.zakat_settings.flag_enabled?("crops")
  end

  test "animal prices merge, and an empty price removes one" do
    @user.zakat_settings.update_preferences(animal_prices: { "sheep" => "150", "dragon" => "9" })
    @user.zakat_settings.update_preferences(animal_prices: { "tabi" => "900" })
    @user.zakat_settings.update_preferences(animal_prices: { "sheep" => "" })

    assert_equal({ "tabi" => BigDecimal("900") }, @user.reload.zakat_settings.animal_prices)
  end

  test "removed years are handed over once" do
    first = Date.new(2026, 3, 1)
    second = Date.new(2026, 1, 1)
    @user.zakat_tracking.add_removed_years([ first ])
    @user.zakat_tracking.add_removed_years([ second, first ])

    assert_equal [ second, first ], @user.reload.zakat_settings.take_removed_years!
    assert_equal [], @user.reload.zakat_settings.take_removed_years!
  end

  test "a change is applied to the row another request created first" do
    # This copy holds an unsaved profile read before the row existed.
    stale = @user.zakat_settings
    User.find(@user.id).zakat_settings.update_preferences(madhhab: "hanbali")

    assert stale.new_record?
    stale.update_preferences(enabled: true)

    profile = @user.reload.zakat_settings
    assert_equal 1, ZakatProfile.where(user: @user).count
    assert profile.enabled?
    assert_equal "hanbali", profile.madhhab
  end

  test "a dependant follows the user's settings and keeps its own tracking" do
    @user.zakat_settings.update_preferences(madhhab: "shafii")
    @user.zakat_tracking.update_evaluated_on(Date.new(2026, 5, 1))
    person = @user.zakat_dependants.create!(name: "Sara", relation: "child")

    assert_equal "shafii", person.zakat_settings.madhhab
    assert_nil person.zakat_tracking.evaluated_on

    person.zakat_tracking.update_tracking(evaluated_on: Date.new(2026, 4, 1), tracked_from: Date.new(2026, 1, 1), fingerprint: "abc")
    assert_equal Date.new(2026, 4, 1), person.reload.zakat_tracking.evaluated_on
    assert_equal Date.new(2026, 5, 1), @user.reload.zakat_tracking.evaluated_on
  end
end
