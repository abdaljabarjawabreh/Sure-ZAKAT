# Emails each user 30 and 7 days before a Zakat date. Runs daily; what was sent
# is kept in ZakatReminder, so a missed or repeated run sends each once.
class ZakatRemindersJob < ApplicationJob
  queue_as :scheduled
  sidekiq_options lock: :until_executed, on_conflict: :log

  # False where email has nowhere to go: SMTP chosen but no server given.
  def self.mail_configured?
    ActionMailer::Base.delivery_method != :smtp || ActionMailer::Base.smtp_settings[:address].present?
  end

  def perform(user_id: nil)
    return unless self.class.mail_configured?

    if user_id
      remind(User.find_by(id: user_id))
    else
      User.where(active: true).joins(:zakat_profile).where(zakat_profiles: { enabled: true }).find_each do |user|
        ZakatRemindersJob.perform_later(user_id: user.id)
      end
    end
  rescue RedisClient::CannotConnectError, Redis::CannotConnectError => e
    Rails.logger.warn("Zakat reminders skipped, the job queue is not reachable: #{e.class}")
  end

  private
    def remind(user)
      return unless user&.active? && user.zakat_settings.enabled? && user.zakat_settings.reminders_enabled?

      Time.use_zone(user.family.resolved_time_zone) do
        I18n.with_locale(user.family.locale.presence || I18n.default_locale) do
          tracker = Zakat::Tracker.new(user)
          tracker.refresh!
          Zakat::HerdTracker.new(user, calculator: tracker.calculator).refresh!

          user.with_lock do
            schedule = Zakat::Schedule.new(user, tracker: tracker)
            reminders = schedule.due_reminders
            next if reminders.empty?

            ZakatMailer.reminder(user: user, events: reminders.map { |event, _| event.to_h.slice(:title, :date) }).deliver_later
            schedule.mark_sent(reminders)
          end
        end
      end
    end
end
