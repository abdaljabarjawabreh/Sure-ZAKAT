require "test_helper"

class Assistant::Function::GetZakatSummaryTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @user.family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "shafii", nisab_basis: "silver", silver_price_override: "1")
    @fn = Assistant::Function::GetZakatSummary.new(@user)
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  test "has the right name and takes no parameters" do
    assert_equal "get_zakat_summary", @fn.name
    assert_empty @fn.params_schema[:properties]
  end

  test "refuses when Zakat is off" do
    @user.zakat_settings.update_preferences(enabled: false)

    assert_equal "zakat_not_enabled", @fn.call[:error]
  end

  test "reports the school, the nisab and that nothing is due with no wealth" do
    result = @fn.call

    assert_equal "shafii", result[:madhhab]
    assert_equal "silver", result[:nisab][:metal]
    assert_equal false, result[:nisab_reached]
    assert_includes result[:disclaimer], "not a fatwa"
  end

  test "does not change any year" do
    assert_no_difference -> { @user.zakat_cycles.count } do
      @fn.call
    end
  end
end
