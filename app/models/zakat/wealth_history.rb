# Net zakatable wealth for each past day, rebuilt from the accounts' daily
# balances so the year can start on the day the nisab was actually reached.
# Today's figure is the calculator's own. What has no daily record (rentals,
# gold and silver, interest left out, debts set against other assets) is
# counted at its current level, and rentals and metals only from the day they
# were entered.
#
# Alongside the total it gives the cash-like part, whose rises are money
# received, and the trade-goods part, which the Maliki and Shafi'i schools
# judge at the year end only.
class Zakat::WealthHistory
  # How far before the first day to look for a rate: markets close at
  # weekends and on holidays, so the first day may have none of its own.
  PAST_RATE_LOOKBACK = 14.days

  # Changes when any daily record before `before`, or an exchange rate the past
  # days are converted with, is added, edited or removed. A hash of every row
  # in order: sums alone stay the same when one day goes up as another goes down.
  def self.fingerprint(calculator, before:)
    accounts = calculator.accounts.select { |a| a.classification.present? }
    foreign = accounts.map(&:currency).uniq - [ calculator.currency ]

    balances = Balance.where(account_id: accounts.map(&:id), date: ...before).pick(
      Arel.sql("md5(string_agg(concat_ws(':', account_id, date, currency, balance, cash_balance), ',' ORDER BY account_id, date, currency))")
    )
    rates = if foreign.any?
      ExchangeRate.where(from_currency: foreign, to_currency: calculator.currency, date: ...before).pick(
        Arel.sql("md5(string_agg(concat_ws(':', from_currency, date, rate), ',' ORDER BY from_currency, date))")
      )
    end
    [ balances, rates ].join(":")
  end

  def initialize(calculator, from:, to: Date.current)
    @calculator = calculator
    @from = from
    @to = to
  end

  # Wealth after debts, before leaving out money already paid on.
  def raw_net(date)
    return @calculator.raw_net_wealth if date >= @to

    [ series[:total].fetch(date, 0.to_d) + @calculator.standing_income(date), 0.to_d ].max
  end

  # Whether any account has a figure for that day.
  def recorded?(date) = date >= @to || series[:total].key?(date)

  # The cash-like part of the wealth that day (debts counted against it).
  def cash(date) = series[:cash].fetch(date, 0.to_d)

  # The part of the wealth that is trade goods that day.
  def trade(date) = series[:trade].fetch(date, 0.to_d)

  private
    def series
      @series ||= build_series
    end

    def build_series
      accounts = @calculator.accounts.select { |a| a.classification.present? }
      rows = Balance.where(account_id: accounts.map(&:id), date: ..@to).order(:date).group_by(&:account_id)

      totals = { total: Hash.new(0.to_d), cash: Hash.new(0.to_d), trade: Hash.new(0.to_d) }
      accounts.each do |account|
        account_rows = rows.fetch(account.id, [])
        rates = past_rates(account.currency)
        index = rate_index = 0
        current = rate = nil
        (@from..@to).each do |date|
          while index < account_rows.size && account_rows[index].date <= date
            current = account_rows[index]
            index += 1
          end
          while rate_index < rates.size && rates[rate_index].first <= date
            rate = rates[rate_index].last
            rate_index += 1
          end
          today = date == @to && @to >= Date.current
          balance, cash_balance = if today
            [ account.balance.to_d, account.cash_balance.to_d ]
          elsif current
            [ current.balance.to_d, current.cash_balance.to_d ]
          else
            next
          end

          # Today, or a day before any stored rate, uses today's rate.
          cash, other, trade = @calculator.component_parts(account, balance, cash_balance, rate: (rate unless today))
          totals[:total][date] += cash + other
          totals[:cash][date] += cash
          totals[:trade][date] += trade
        end
      end
      totals
    end

    # [date, rate] pairs stored for converting `from` into the user's currency.
    # Only stored rates: rebuilding the past never calls the rate provider.
    def past_rates(from)
      return [] if from == @calculator.currency

      (@past_rates ||= {})[from] ||= ExchangeRate
        .where(from_currency: from, to_currency: @calculator.currency, date: (@from - PAST_RATE_LOOKBACK)..@to)
        .where("rate > 0").order(:date).pluck(:date, :rate)
        .map { |date, rate| [ date, rate.to_d ] }
    end
end
