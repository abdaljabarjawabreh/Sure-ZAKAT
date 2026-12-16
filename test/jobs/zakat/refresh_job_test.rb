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

  test "the daily run queues one job per family with Zakat on, and each works its family out" do
    users(:family_member).zakat_settings.update_preferences(enabled: true)
    other = users(:empty)
    other.zakat_settings.update_preferences(enabled: true)
    users(:inactive_trial_user).zakat_settings.update_preferences(enabled: false)

    assert_enqueued_jobs 2, only: Zakat::RefreshJob do
      Zakat::RefreshJob.perform_now
    end
    assert_enqueued_with job: Zakat::RefreshJob, args: [ @family.id ]
    assert_enqueued_with job: Zakat::RefreshJob, args: [ other.family_id ]

    perform_enqueued_jobs only: Zakat::RefreshJob
    assert_equal %w[active], @user.reload.zakat_cycles.pluck(:status)
  end

  test "one family's failure does not stop another family's refresh" do
    other = users(:empty)
    other.zakat_settings.update_preferences(enabled: true)
    Zakat::Refresh.stubs(:call).with { |user| user.family_id == other.family_id }.raises(ActiveRecord::StatementInvalid, "boom")
    Zakat::Refresh.stubs(:call).with { |user| user.family_id == @family.id }.returns(nil)

    Zakat::RefreshJob.perform_now
    assert_difference -> { DebugLogEntry.where(category: "zakat", source: "Zakat::RefreshJob#perform").count }, 1 do
      perform_enqueued_jobs only: Zakat::RefreshJob
    end
  end

  test "a refresh queued while another runs waits for it instead of being dropped" do
    options = Zakat::RefreshJob.get_sidekiq_options.deep_stringify_keys
    assert_equal "until_and_while_executing", options["lock"].to_s
    assert_equal "reschedule", options.dig("on_conflict", "server").to_s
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
