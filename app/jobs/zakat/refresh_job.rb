# Works out the Zakat years again once accounts have changed. Queued for a family
# after one of its accounts syncs (Account::Syncer), and run each day for everyone
# with Zakat on, so a year that completes overnight is shown as due.
class Zakat::RefreshJob < ApplicationJob
  queue_as :low_priority
  # A sync that finishes while this family's refresh is running must still be
  # worked out, so a second job waits for the running one instead of being
  # dropped; only a copy still waiting in the queue is left out. This applies
  # where the sidekiq-unique-jobs middleware is installed; without it every copy
  # runs, one after another under the user's lock (Zakat::Tracker#refresh!).
  sidekiq_options lock: :until_and_while_executing, on_conflict: { client: :log, server: :reschedule }

  # family_id: the family whose accounts changed. Without one (the daily run) it queues
  # one job per family with Zakat on, so a slow or failing family neither holds up nor
  # repeats the others.
  def perform(family_id = nil)
    return queue_each_family unless family_id

    zakat_users.where(family_id: family_id).includes(:family).find_each { |user| refresh(user) }
  end

  private
    def zakat_users
      User.where(active: true).joins(:zakat_profile).where(zakat_profiles: { enabled: true })
    end

    def queue_each_family
      zakat_users.distinct.pluck(:family_id).each { |id| self.class.perform_later(id) }
    end

    # One user's failure is logged and the others still run.
    def refresh(user)
      Time.use_zone(user.family.resolved_time_zone) { Zakat::Refresh.call(user) }
    rescue StandardError => e
      Zakat.capture_failure("Zakat years could not be brought up to date", error: e, source: "Zakat::RefreshJob#perform",
                            user: user, family: user.family)
    end
end
