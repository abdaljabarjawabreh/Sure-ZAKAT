# What would happen to the Zakat of the running year if money were spent or
# received, or something sold, today. Nothing is saved: the same calculator
# works on the changed figures.
#
# Completed years are left alone, since what they owe no longer depends on what
# is done now.
class Zakat::Scenario
  # outcome: what happens to the year
  #   :continues     it keeps running
  #   :starts        the nisab is reached, so a year starts today
  #   :breaks        it ends; a new one starts when the nisab is reached again
  #   :below_at_end  it runs on, but nothing is due if the wealth stays below the nisab
  #   :not_started   there is no year before or after
  Result = Data.define(:wealth_before, :wealth_after, :zakat_before, :zakat_after, :ends_on, :outcome) do
    def zakat_change = zakat_after - zakat_before
  end

  attr_reader :spend, :receive, :account, :price

  def initialize(user, spend: 0, receive: 0, sell: nil, price: nil, tracker: nil)
    @user = user
    @tracker = tracker || Zakat::Tracker.new(user)
    @spend = [ spend.to_s.to_d, 0.to_d ].max
    @receive = [ receive.to_s.to_d, 0.to_d ].max
    @account = sellable_accounts.find { |a| a.id == sell }
    @price = price.present? ? [ price.to_s.to_d, 0.to_d ].max : (@account ? before.account_value(@account) : 0.to_d)
  end

  def currency = before.currency

  # Owned things that could be sold for money. Animals and crops have their own Zakat.
  def sellable_accounts
    @sellable_accounts ||= before.accounts.select do |a|
      next false unless a.classification == "asset" && a.accountable_type != "Depository" && a.balance.positive?

      a.accountable_type != "OtherAsset" || (Zakat::LIVESTOCK_CATEGORIES + %w[crops money_owed]).exclude?(a.accountable.zakat_category)
    end.sort_by(&:name)
  end

  def changed? = spend.positive? || receive.positive? || account.present?

  def spendable = before.spendable_cash

  # How much can be spent before the wealth is below the nisab; nil below it already.
  def room
    limit = before.threshold
    before.net_wealth - limit if limit && before.net_wealth >= limit
  end

  def result
    @result ||= Result.new(
      wealth_before: before.net_wealth, wealth_after: after.net_wealth, zakat_before: running.sum(0.to_d) { |c| @tracker.expected_on(c) },
      zakat_after: zakat_after, ends_on: ends_on, outcome: outcome
    )
  end

  private
    def before = @tracker.calculator

    def rules = before.rules

    def after
      @after ||= Zakat::Calculator.new(@user, cash_change: receive - spend + (account ? price : 0), without: [ account&.id ].compact)
    end

    def running
      @running ||= @tracker.open_cycles.reject(&:due?)
    end

    def enough? = after.nisab_reached?

    def outcome
      return enough? ? :starts : :not_started if running.empty?
      return :continues if enough? || @tracker.trade_dominant?(after.net_wealth, after.trade_goods)

      rules.hanafi? && after.net_wealth.positive? ? :below_at_end : :breaks
    end

    def ends_on
      case outcome
      when :starts then before.year_end(Date.current)
      when :continues, :below_at_end then running.map(&:ends_on).min
      end
    end

    def zakat_after
      return 0.to_d unless enough? && %i[continues starts].include?(outcome)
      return after.money_due if running.empty?
      return lots_after if rules.separate_receipts?

      running.sum(0.to_d) do |cycle|
        base = after.net_wealth - @tracker.unpaid_before(cycle)
        base < after.threshold ? 0.to_d : @tracker.amount_on(cycle, base)
      end
    end

    # Spending comes off the newest receipt; money coming in is a receipt of its own.
    def lots_after
      change = after.net_wealth - before.net_wealth
      new_receipt = change.positive? ? after.round_down(change * after.money_rate) : 0.to_d
      to_take = [ -change, 0.to_d ].max

      @tracker.by_receipt(running).reverse.sum(new_receipt) do |cycle|
        taken = [ cycle.lot_net.to_d, to_take ].min
        to_take -= taken
        base = [ cycle.lot_net.to_d - taken - @tracker.unpaid_before(cycle), 0.to_d ].max
        @tracker.amount_on(cycle, base)
      end
    end
end
