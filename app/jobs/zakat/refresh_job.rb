# Works out the Zakat years again once accounts have changed. Queued for a family
# after one of its accounts syncs (Account::Syncer), and run each day for everyone
# with Zakat on, so a year that completes overnight is shown as due.
class Zakat::RefreshJob < ApplicationJob
  queue_as :low_priority
  sidekiq_options lock: :until_executed, on_conflict: :log

  # family_id: the family whose accounts changed; nil refreshes every user with Zakat on.
  def perform(family_id = nil)
    users = User.where(active: true).joins(:zakat_profile).where(zakat_profiles: { enabled: true }).includes(:family)
    users = users.where(family_id: family_id) if family_id
    users.find_each { |user| refresh(user) }
  end

  private
    # One user's failure is logged and the others still run.
    def refresh(user)
      Time.use_zone(user.family.resolved_time_zone) { Zakat::Refresh.call(user) }
    rescue StandardError => e
      Zakat.capture_failure("Zakat years could not be brought up to date", error: e, source: "Zakat::RefreshJob#perform",
                            user: user, family: user.family)
    end
end
