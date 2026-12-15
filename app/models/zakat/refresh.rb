# Brings a user's stored Zakat years up to date with their accounts: their own
# years, their herds' years and the years of the people they look after.
#
# Runs in Zakat::RefreshJob after an account sync and once a day, and right
# after a request that changes what counts (a setting, a payment, accounts given
# to a family member). Pages and dialogs only read what is stored: when it was
# last worked out before today they queue the job (.later) instead.
class Zakat::Refresh
  def self.call(user) = new(user).call

  # Queues the job for the user's family; the job runs once at a time per family.
  def self.later(user) = Zakat::RefreshJob.perform_later(user.family_id)

  # Whether the user's years were last worked out before today, or never.
  def self.behind?(user)
    evaluated_on = user.zakat_tracking.evaluated_on
    evaluated_on.nil? || evaluated_on < Date.current
  end

  def initialize(user)
    @user = user
  end

  # Returns the user's tracker, already refreshed.
  def call
    tracker = Zakat::Tracker.new(@user)
    tracker.refresh!
    Zakat::HerdTracker.new(@user, calculator: tracker.calculator).refresh!
    refresh_dependants if @user.zakat_settings.family_enabled?
    tracker
  end

  private
    # A Hanafi child owes nothing, so their years are not tracked.
    def refresh_dependants
      @user.zakat_dependants.by_name.reject(&:exempt?).each { |dependant| Zakat::Tracker.new(dependant).refresh! }
    end
end
