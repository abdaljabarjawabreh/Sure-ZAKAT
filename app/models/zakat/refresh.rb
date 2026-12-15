# Brings a user's stored Zakat years up to date with their accounts: their own
# years, their herds' years and the years of the people they look after.
#
# Runs in Zakat::RefreshJob after an account sync and once a day, and right
# after a setting that changes what counts is saved. The Zakat page only reads
# what is stored; it refreshes itself only when the years were last brought up
# to date before today (see .behind?).
class Zakat::Refresh
  def self.call(user) = new(user).call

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
