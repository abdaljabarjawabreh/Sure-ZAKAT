require "test_helper"

class Zakat::RefreshJobTest < ActiveJob::TestCase
  setup do
    @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.zakat_cycles.destroy_all
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "shafii", nisab_basis: "silver", silver_price_override: "1")
    @family.accounts.create!(name: "Cash", balance: 10_000, currency: @family.currency, accountable: Depository.new, owner: @user)
  end

  test "works out the years of the family's users with Zakat on" do
    Zakat::RefreshJob.perform_now(@family.id)

    assert_equal %w[active], @user.reload.zakat_cycles.pluck(:status)
    assert_equal Date.current, @user.zakat_tracking.evaluated_on
  end

  test "the daily run covers every family" do
    Zakat::RefreshJob.perform_now

    assert_equal %w[active], @user.reload.zakat_cycles.pluck(:status)
  end

  test "users with Zakat off are left alone" do
    @user.zakat_settings.update_preferences(enabled: false)
    Zakat::RefreshJob.perform_now(@family.id)

    assert_empty @user.reload.zakat_cycles
  end

  test "a failure is logged and the job does not stop" do
    Zakat::Refresh.any_instance.stubs(:call).raises(ActiveRecord::StatementInvalid, "boom")

    assert_difference -> { DebugLogEntry.where(category: "zakat", source: "Zakat::RefreshJob#perform").count }, 1 do
      Zakat::RefreshJob.perform_now(@family.id)
    end
  end
end
