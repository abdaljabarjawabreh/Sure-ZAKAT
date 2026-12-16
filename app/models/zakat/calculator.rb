# Works out what one user owes in Zakat from the accounts they own, by the
# rules of the madhhab they chose (see Zakat::Rules).
#
# Money-like wealth is added up in the family currency: cash, trading stocks
# at full value, long-term stocks by the dividends paid to the owner (none
# when the company pays Zakat itself),
# assets for sale at full value, rented assets at their rental income, gold and
# silver, and money owed to the family when the school counts it every year.
# Debts come off that total as the school allows. Livestock and crops are owed
# in kind, so they are worked out separately. Anything the sources leave
# unsettled is listed in `needs_scholar` and kept out of the total.
#
# This class is the entry point. Each kind of wealth is valued by a part under
# Zakat::Valuation (cash, investments, property, precious metals, crypto, money
# owed, debts, livestock, crops, exchange rates), and Zakat::Assessment adds
# them up (Wealth) and sets the threshold (Nisab). Callers ask this class.
class Zakat::Calculator
  Line = Data.define(:key, :name, :amount, :note)
  # Something counted inside a line: an account, a stock, the interest taken off.
  Item = Data.define(:name, :amount)
  # An amount shown but not counted: `reason` is a key under zakat.notices.
  Notice = Data.define(:name, :amount, :reason)
  # Money owed to the family and how the school treats it.
  Receivable = Data.define(:account, :amount, :status, :origin, :treatment, :years, :collection_due)

  attr_reader :user, :family, :rules

  # `user` is a User or a ZakatDependant. `cash_change` and `without` describe
  # a what-if (Zakat::Scenario): money that came or went, and accounts sold.
  #
  # What the figures depend on from outside can be passed in: `today` (the day
  # they are worked out for), `prices` (answers per_gram(metal, currency) and
  # fetched_at(metal), like Zakat::MetalPrice) and `exchange_rates` (like
  # Zakat::Valuation::ExchangeRates). Left out, they are the live ones.
  def initialize(user, cash_change: 0, without: [], today: nil, prices: Zakat::MetalPrice, exchange_rates: nil)
    @user = user
    @cash_change = cash_change.to_d
    @without = without
    @today = today
    @prices = prices
    @exchange_rates = exchange_rates
    @family = user.family
    @rules = Zakat::Rules.for(settings.madhhab)
  end

  attr_reader :prices

  # The day the figures are worked out for.
  def today = @today || Date.current

  def settings = user.zakat_settings

  def currency = family.currency

  def accounts
    @accounts ||= user.zakat_accounts.visible.includes(:accountable).where.not(id: @without).to_a
  end

  def other_assets
    @other_assets ||= accounts.select { |a| a.accountable_type == "OtherAsset" }
  end

  def of_type(type) = accounts.select { |a| a.accountable_type == type && a.classification == "asset" }

  # --- Parts -----------------------------------------------------------------

  def cash = @cash ||= Zakat::Valuation::Cash.new(self, change: @cash_change)
  def investments = @investments ||= Zakat::Valuation::Investments.new(self)
  def property = @property ||= Zakat::Valuation::Property.new(self)
  def metals = @metals ||= Zakat::Valuation::PreciousMetals.new(self)
  def crypto = @crypto ||= Zakat::Valuation::Crypto.new(self)
  def receivables_part = @receivables_part ||= Zakat::Valuation::Receivables.new(self)
  def debts_part = @debts_part ||= Zakat::Valuation::Debts.new(self)
  def livestock = @livestock ||= Zakat::Valuation::Livestock.new(self)
  def crops = @crops ||= Zakat::Valuation::Crops.new(self)
  def exchange_rates = @exchange_rates ||= Zakat::Valuation::ExchangeRates.new(currency)
  def wealth = @wealth ||= Zakat::Assessment::Wealth.new(self)
  def nisab_part = @nisab_part ||= Zakat::Assessment::Nisab.new(self)

  # --- Nisab -------------------------------------------------------------------

  def nisab_basis = nisab_part.basis
  def nisab_grams(metal) = nisab_part.grams(metal)
  def nisab_value(metal) = nisab_part.value(metal)
  def nisab = nisab_part.amount
  def nisab_metal = nisab_part.metal
  def threshold = nisab_part.threshold

  def metal_price_per_gram(metal) = metals.price_per_gram(metal)
  def on_prices_of(date, &) = metals.on_prices_of(date, &)
  def price_estimated?(metal, date) = metals.price_estimated?(metal, date)
  def metal_price_fetched_at(metal) = metals.fetched_at(metal)
  def metal_price_overridden?(metal) = metals.overridden?(metal)

  # --- Year ------------------------------------------------------------------

  def calendar = settings.calendar

  def hawl_days = Zakat::HAWL_DAYS.fetch(calendar)

  # The day a year that began on `date` is complete.
  def year_end(date)
    calendar == "hijri" ? Zakat::Hijri.one_year_after(date) : date + hawl_days
  end

  def money_rate = Zakat::MONEY_RATES.fetch(calendar)

  # --- Money -----------------------------------------------------------------

  def wealth_lines = wealth.lines
  def total_wealth = wealth.total
  def raw_net_wealth = wealth.raw_net
  def exclusions = wealth.exclusions
  def excluded_amount = wealth.excluded
  def net_wealth = wealth.net
  def money_beside_metals = wealth.beside_metals

  # What is taken off the wealth for debts, after the school's rules.
  def debts = debts_part.amount

  # Debts owed in full, before any offset or school rule.
  def debts_owed = debts_part.owed

  def nisab_reached?
    limit = threshold
    !limit.nil? && net_wealth >= limit
  end

  def money_due = nisab_reached? ? round_down(net_wealth * money_rate) : 0.to_d

  def round_down(amount) = Zakat.round_down(amount, currency)

  def convert(amount, from_currency) = exchange_rates.convert(amount, from_currency)

  # Currencies with no exchange rate, whose amounts are missing from the figures.
  def unconverted_currencies
    total_wealth
    debts
    exchange_rates.unconverted
  end

  def standing_income(date = today) = wealth.standing_income(date)

  # What one account adds to the zakatable wealth with the given balances, in
  # the family currency; negative for a debt.
  def component_amount(account, balance, cash_balance)
    cash, other, = component_parts(account, balance, cash_balance)
    cash + other
  end

  def component_parts(...) = wealth.component_parts(...)

  def deposit_counted(account, balance) = cash.counted(account, balance)

  # --- Interest, crypto, things left out ----------------------------------------

  def interest_excluded = cash.interest_excluded
  def interest_total = cash.interest_total
  def interest_entries = cash.interest_entries

  def include_crypto? = crypto.included?

  # Amounts shown to the user but not counted, each with the reason why.
  def needs_scholar
    @needs_scholar ||= [ crypto.notice, *receivables_part.notices, *investments.stocks_without_share ].compact
  end

  # Wealth that is exempt in this school, with the reason.
  def exempt_items
    @exempt_items ||= begin
      interest = Notice.new(name: I18n.t("zakat.wealth.interest"), amount: interest_excluded, reason: "interest") if interest_excluded.positive?
      [ interest, *metals.notices ].compact
    end
  end

  # Money the family is owed, and what each school does with it.
  def receivables = receivables_part.all
  def receivable_for(account) = receivables_part.for(account)

  # --- In kind ---------------------------------------------------------------

  def herds = livestock.herds
  def herd_count_on(category, date) = livestock.count_on(category, date)
  def herd_lowest_count(category, from, to) = livestock.lowest_count(category, from, to)
  def harvests = crops.harvests

  # Payments in kind whose year is not over.
  def kind_payments
    @kind_payments ||= user.zakat_kind_payments.covering(today).to_a
  end

  # --- What is behind the figures ---------------------------------------------

  # The accounts and stocks that make up one line of `wealth_lines`.
  def line_items(key)
    key = key.to_sym
    rows = LINE_ITEM_SOURCES.key?(key) ? LINE_ITEM_SOURCES.fetch(key).call(self) : []
    items = rows.reject { |_, amount| amount.zero? }.sort_by { |_, amount| -amount }.map { |name, amount| Item.new(name: name, amount: amount) }
    key == :long_term_stocks ? items + investments.dividends_in_cash_items : items
  end

  # An account's balance in the family currency.
  def account_value(account) = convert(account.balance, account.currency)

  # What other goods cover of the debts, so that much does not come off the wealth.
  def debts_covered_by_goods = debts_part.covered_by_goods

  # Cash the owner could spend.
  def spendable_cash = cash.spendable

  # The part of today's wealth that is trade goods.
  def trade_goods = investments.trading_line.amount + property.for_sale_line.amount

  def balance_only?(account) = investments.balance_only?(account)
  def trading_share(account) = investments.trading_share(account)

  LINE_ITEM_SOURCES = {
    cash: ->(c) { c.cash.items },
    trading_stocks: ->(c) { c.investments.trading_items },
    long_term_stocks: ->(c) { c.investments.long_term_items },
    for_sale: ->(c) { c.property.for_sale_items },
    rental_income: ->(c) { c.property.rental_items },
    gold_silver: ->(c) { c.metals.items },
    crypto: ->(c) { c.crypto.items },
    money_owed: ->(c) { c.receivables_part.items },
    debts: ->(c) { c.debts_part.items }
  }.freeze

  private
    def gross_cash = cash.gross
end
