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
# Cash, debts, livestock and crops are each worked out by a part of their own
# (Zakat::Calculator::Cash, ::Debts, ::Livestock, ::Crops); this class adds
# them up with stocks, assets for sale, rent, metals, crypto and money owed.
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
  def initialize(user, cash_change: 0, without: [])
    @user = user
    @cash_change = cash_change.to_d
    @without = without
    @family = user.family
    @rules = Zakat::Rules.for(settings.madhhab)
  end

  def settings = user.zakat_settings

  def currency = family.currency

  def cash = @cash ||= Zakat::Calculator::Cash.new(self, change: @cash_change)
  def debts_part = @debts_part ||= Zakat::Calculator::Debts.new(self)
  def livestock = @livestock ||= Zakat::Calculator::Livestock.new(self)
  def crops = @crops ||= Zakat::Calculator::Crops.new(self)

  def accounts
    @accounts ||= user.zakat_accounts.visible.includes(:accountable).where.not(id: @without).to_a
  end

  # --- Nisab ---------------------------------------------------------------

  def nisab_basis = settings.nisab_basis

  def metal_price_per_gram(metal)
    (@price_date && stored_price(metal, @price_date)) || settings.metal_price_override(metal) || Zakat::MetalPrice.per_gram(metal, currency)
  end

  # Runs the block with gold and silver valued as on `date`: the price kept for
  # that day, else the nearest earlier one, else today's.
  def on_prices_of(date)
    return yield if date >= Date.current || stored_prices.empty?

    before = [ @price_date, @counted_metals ]
    @price_date = date
    @counted_metals = nil
    begin
      yield
    ensure
      @price_date, @counted_metals = before
    end
  end

  def price_estimated?(metal, date) = date < Date.current && stored_price(metal, date).nil?

  # nil when the price in use is one the user typed in, or none could be fetched.
  def metal_price_fetched_at(metal)
    metal_price_overridden?(metal) ? nil : Zakat::MetalPrice.fetched_at(metal)
  end

  def metal_price_overridden?(metal) = settings.metal_price_override(metal).present?

  def nisab_grams(metal) = rules.nisab_grams(metal, gold_grams: settings.gold_nisab_grams)

  # nil when no price is available.
  def nisab_value(metal)
    price = metal_price_per_gram(metal)
    price && price * nisab_grams(metal)
  end

  # The threshold in use: gold's, silver's, or the lower of the two.
  def nisab
    values = (nisab_basis == "lowest" ? Zakat::NISAB_GRAMS["default"].keys : [ nisab_basis ]).filter_map { |m| nisab_value(m) }
    values.min
  end

  # The metal whose value sets the threshold.
  def nisab_metal
    return nisab_basis unless nisab_basis == "lowest"

    %w[gold silver].select { |m| nisab_value(m) }.min_by { |m| nisab_value(m) }
  end

  # --- Year -----------------------------------------------------------------

  def calendar = settings.calendar

  def hawl_days = Zakat::HAWL_DAYS.fetch(calendar)

  # The day a year that began on `date` is complete.
  def year_end(date)
    calendar == "hijri" ? Zakat::Hijri.one_year_after(date) : date + hawl_days
  end

  def money_rate = Zakat::MONEY_RATES.fetch(calendar)

  # --- Money ---------------------------------------------------------------

  def wealth_lines
    @wealth_lines ||= [ cash_line, trading_stocks_line, long_term_stocks_line, for_sale_line, rental_line, metals_line, crypto_line, owed_to_family_line ].compact
  end

  def total_wealth = wealth_lines.sum(&:amount)

  # Currencies with no exchange rate, whose amounts are missing from the figures.
  def unconverted_currencies
    total_wealth
    debts
    @unconverted.to_a
  end

  # What is taken off the wealth for debts, after the school's rules.
  def debts = debts_part.amount

  # Debts owed in full, before any offset or school rule.
  def debts_owed = debts_part.owed

  # Wealth after debts, before leaving out money already paid on.
  def raw_net_wealth = [ total_wealth - debts, 0.to_d ].max

  # Payments whose year is not over; see Zakat::Exclusions for what they leave out.
  def exclusions
    @exclusions ||= user.zakat_cycles.paid.to_a.select { |c| c.excluding?(Date.current) }
  end

  def excluded_amount
    @excluded_amount ||= if exclusions.empty?
      0.to_d
    else
      history = Zakat::WealthHistory.new(self, from: exclusions.map(&:paid_on).min)
      [ Zakat::Exclusions.held(exclusions, history, Date.current), raw_net_wealth ].min
    end
  end

  def net_wealth = raw_net_wealth - excluded_amount

  def nisab_reached?
    limit = threshold
    !limit.nil? && net_wealth >= limit
  end

  # What the net wealth must reach for Zakat to fall due. It is the nisab,
  # except where gold and silver count by parts: the metals held are then each
  # a share of the nisab already, so they lower what the rest must make up.
  def threshold
    base = nisab
    return base unless base && rules.metal_combining == :parts

    items = counted_metals
    return base if items.empty? || items.any? { |a| !nisab_value(metal_kind(a))&.positive? }

    metals = items.sum { |a| metal_value(a) }
    shares = items.sum { |a| metal_value(a) / nisab_value(metal_kind(a)) }
    metals + [ base * (1 - shares), 0.to_d ].max
  end

  def money_due = nisab_reached? ? round_down(net_wealth * money_rate) : 0.to_d

  def round_down(amount) = Zakat.round_down(amount, currency)

  # What counts on a day with no daily record: rented assets, gold and silver,
  # dividends, less the interest left out and the debts set against other assets. An item
  # counts from the day it was entered, since nothing says it was held earlier.
  def standing_income(date = Date.current)
    items = on_prices_of(date) { standing_items }
    held = items.select { |account, _| account.created_at.to_date <= date }.sum { |_, amount| amount }
    held - interest_excluded + (debts_owed - debts)
  end

  # What one account adds to the zakatable wealth with the given balances, in
  # the family currency; negative for a debt.
  def component_amount(account, balance, cash_balance)
    cash, other, = component_parts(account, balance, cash_balance)
    cash + other
  end

  # What a bank-type account adds to cash. Cash in hand can't be below zero, unlike
  # an overdraft, so a Cash account that went negative only means cash that was never
  # added to it (Zakat paid in cash is recorded there): it counts as nothing, and
  # doesn't lower the Zakat on the rest.
  def deposit_counted(account, balance) = cash.counted(account, balance)

  # [cash-like, other, trade goods]: the cash part includes debts (negative).
  # Trade goods are part of `other`.
  # `rate` converts into the user's currency; today's rate when not given.
  def component_parts(account, balance, cash_balance, rate: nil)
    rate ||= convert(1, account.currency)
    held = other = trade = 0.to_d
    case account.accountable_type
    when "Depository"
      held = deposit_counted(account, balance) if account.classification == "asset"
    when "Investment"
      if balance_only?(account)
        other = trade = account.accountable.zakat_purpose == "trading" ? balance : 0
      else
        held = cash_balance
        other = trade = (balance - cash_balance) * trading_share(account)
      end
    when "Vehicle", "Property"
      other = trade = balance if account.accountable.zakat_purpose == "for_sale"
    when "OtherAsset"
      held = balance if account.accountable.zakat_category == "money_owed" && receivable_for(account)&.treatment&.mode == :yearly
    when "Crypto"
      other = balance if include_crypto?
    end
    held -= debts_part.component(account, balance) if account.classification == "liability"
    [ held.to_d * rate, other.to_d * rate, trade.to_d * rate ]
  end

  # --- Interest, crypto, things left out --------------------------------------

  def interest_excluded = cash.interest_excluded
  def interest_total = cash.interest_total
  def interest_entries = cash.interest_entries

  def include_crypto? = settings.crypto_status == "include_at_market_value"

  # Amounts shown to the user but not counted, each with the reason why.
  def needs_scholar
    @needs_scholar ||= begin
      items = []
      crypto = crypto_total
      items << Notice.new(name: I18n.t("zakat.wealth.crypto"), amount: crypto, reason: "crypto") if crypto.positive? && !include_crypto?
      receivables.select { |r| r.treatment.mode == :needs_scholar }.each do |r|
        items << Notice.new(name: r.account.name, amount: r.amount, reason: "receivable")
      end
      items.concat(stocks_without_share)
      items
    end
  end

  # Wealth that is exempt in this school, with the reason.
  def exempt_items
    @exempt_items ||= begin
      items = []
      items << Notice.new(name: I18n.t("zakat.wealth.interest"), amount: interest_excluded, reason: "interest") if interest_excluded.positive?
      metal_assets.each do |account|
        next if counted_metals.include?(account)

        reason = metal_counts?(account) ? "below_nisab" : "worn_jewelry"
        items << Notice.new(name: account.name, amount: metal_value(account), reason: reason)
      end
      items
    end
  end

  # Money the family is owed, and what each school does with it.
  def receivables
    @receivables ||= other_assets.select { |a| a.accountable.zakat_category == "money_owed" }.map do |account|
      owed = account.accountable
      status = owed.zakat_debtor_status.presence || "solvent_acknowledged"
      origin = owed.zakat_debt_origin.presence || "loan"
      treatment = rules.receivable(status, origin, deferred: owed.zakat_debt_deferred)
      amount = convert(account.balance, account.currency)
      years = treatment.years == :all ? elapsed_years(owed.zakat_debt_since) : 1
      due = treatment.mode == :at_collection ? round_down(amount * money_rate * years) : 0.to_d
      Receivable.new(account: account, amount: amount, status: status, origin: origin, treatment: treatment, years: years, collection_due: due)
    end
  end

  def receivable_for(account) = receivables.find { |r| r.account.id == account.id }

  # --- In kind -------------------------------------------------------------

  def herds = livestock.herds
  def herd_count_on(category, date) = livestock.count_on(category, date)
  def herd_lowest_count(category, from, to) = livestock.lowest_count(category, from, to)
  def harvests = crops.harvests

  # Payments in kind whose year is not over.
  def kind_payments
    @kind_payments ||= user.zakat_kind_payments.covering(Date.current).to_a
  end

  # --- What is behind the figures -------------------------------------------

  # The accounts and stocks that make up one line of `wealth_lines`.
  def line_items(key)
    key = key.to_sym
    rows = LINE_ITEM_SOURCES.key?(key) ? send(LINE_ITEM_SOURCES.fetch(key)) : []
    items = rows.reject { |_, amount| amount.zero? }.sort_by { |_, amount| -amount }.map { |name, amount| Item.new(name: name, amount: amount) }
    key == :long_term_stocks ? items + dividends_in_cash_items : items
  end

  # An account's balance in the family currency.
  def account_value(account) = convert(account.balance, account.currency)

  # What other goods cover of the debts, so that much does not come off the wealth.
  def debts_covered_by_goods = debts_part.covered_by_goods

  # Cash the owner could spend.
  def spendable_cash = cash.spendable

  # The part of today's wealth that is trade goods.
  def trade_goods = trading_stocks_line.amount + for_sale_line.amount

  def convert(amount, from_currency)
    Money.new(amount, from_currency).exchange_to(currency).amount
  rescue Money::ConversionError
    (@unconverted ||= Set.new) << from_currency
    0.to_d
  end

  # --- Used by the parts ---

  def other_assets
    @other_assets ||= accounts.select { |a| a.accountable_type == "OtherAsset" }
  end

  def of_type(type) = accounts.select { |a| a.accountable_type == type && a.classification == "asset" }

  # An investment account entered as a single balance, with no holdings. Its
  # balance is taken to be stock, counted by the account's own purpose.
  def balance_only?(account)
    account.accountable_type == "Investment" && holdings.none? { |h| h.account_id == account.id }
  end

  # The part of one account's holdings that is trading stock, by value.
  def trading_share(account)
    @trading_shares ||= {}
    @trading_shares[account.id] ||= begin
      held = holdings.select { |h| h.account_id == account.id }
      total = held.sum { |h| h.amount_in_account_currency(unconvertible: 0) }
      trading = held.select { |h| purpose_for(h) == "trading" }.sum { |h| h.amount_in_account_currency(unconvertible: 0) }
      total.positive? ? trading / total : 0.to_d
    end
  end

  private
    LINE_ITEM_SOURCES = {
      cash: :cash_items, trading_stocks: :trading_stock_items, long_term_stocks: :long_term_stock_items,
      for_sale: :for_sale_items, rental_income: :rental_items, gold_silver: :metal_items, crypto: :crypto_items,
      money_owed: :money_owed_items, debts: :debt_items
    }.freeze

    def cash_items = cash.items
    def debt_items = debts_part.items
    def long_term_stock_items = dividend_items.map { |a, amount| [ a.name, amount ] }
    def for_sale_items = for_sale_accounts.map { |a| [ a.name, convert(a.balance, a.currency) ] }
    def rental_items = rental_accounts.map { |a| [ a.name, rental_amount(a) ] }
    def metal_items = counted_metals.map { |a| [ a.name, metal_value(a) ] }
    def crypto_items = of_type("Crypto").map { |a| [ a.name, convert(a.balance, a.currency) ] }
    def money_owed_items = receivables.select { |r| r.treatment.mode == :yearly }.map { |r| [ r.account.name, r.amount ] }

    def trading_stock_items
      holdings.select { |h| purpose_for(h) == "trading" }.map { |h| [ h.name, holding_value(h) ] } +
        of_type("Investment").select { |a| balance_only?(a) && a.accountable.zakat_purpose == "trading" }.map { |a| [ a.name, convert(a.balance, a.currency) ] }
    end

    # Dividends already in a cash balance, shown with no amount of their own.
    def dividends_in_cash_items
      dividends_in_cash.map do |_, amount, _, name|
        Item.new(name: I18n.t("zakat.dividends_in_cash", name: name, amount: Money.new(amount, currency).format), amount: 0.to_d)
      end
    end

    def for_sale_accounts = (of_type("Vehicle") + of_type("Property")).select { |a| a.accountable.zakat_purpose == "for_sale" }

    def line(key, amount, note = nil)
      Line.new(key: key, name: I18n.t("zakat.wealth.#{key}"), amount: amount, note: note)
    end

    def elapsed_years(since)
      since ? [ (Date.current - since).to_i / hawl_days, 0 ].max : 1
    end

    # --- Lines ---

    def gross_cash = cash.gross

    def cash_line
      @cash_line ||= line(:cash, cash.amount)
    end

    def purposes
      @purposes ||= ZakatSecurityPurpose.where(account_id: accounts.map(&:id)).index_by { |p| [ p.account_id, p.security_id ] }
    end

    def purpose_for(holding)
      purposes[[ holding.account_id, holding.security_id ]]&.purpose || holding.account.accountable.zakat_purpose
    end

    def balance_only_total(purpose)
      of_type("Investment").select { |a| balance_only?(a) && a.accountable.zakat_purpose == purpose }
                           .sum { |a| convert(a.balance, a.currency) }
    end

    def holdings
      @holdings ||= of_type("Investment").flat_map { |a| a.current_holdings.to_a }
    end

    def trading_stocks_line
      total = holdings.select { |h| purpose_for(h) == "trading" }.sum { |h| holding_value(h) }
      line(:trading_stocks, total + balance_only_total("trading"))
    end

    # Long-term stock owes Zakat on the dividends paid to the owner, unless the
    # company pays Zakat itself. The owner says how much was paid.
    def long_term_stocks_line
      line(:long_term_stocks, dividend_items.sum { |_, amount| amount })
    end

    # [account, dividends in the family currency] for the dividends to count:
    # those the owner says are not held in any account here. The rest are
    # already in a cash balance and would count twice.
    def dividend_items
      @dividend_items ||= entered_dividends.filter_map { |account, amount, outside, _| [ account, amount ] if outside }
    end

    # [account, amount, held outside, name] for every dividend entered on a
    # long-term stock the company does not pay Zakat on.
    def entered_dividends
      @entered_dividends ||= begin
        held = holdings.select { |h| purpose_for(h) == "long_term" }.filter_map do |h|
          amount = holding_dividends(h)
          [ h.account, convert(amount, h.account.currency), dividends_outside?(h), h.name ] if amount
        end
        entered = long_term_accounts.filter_map do |a|
          amount = account_dividends(a)
          [ a, convert(amount, a.currency), a.accountable.zakat_dividends_outside, a.name ] if amount
        end
        held + entered
      end
    end

    def dividends_outside?(holding)
      record = purposes[[ holding.account_id, holding.security_id ]]
      record&.dividends_amount ? record.dividends_outside : holding.account.accountable.zakat_dividends_outside
    end

    def dividends_in_cash = entered_dividends.reject { |_, amount, outside, _| outside || amount.zero? }

    def long_term_accounts
      of_type("Investment").select { |a| balance_only?(a) && a.accountable.zakat_purpose == "long_term" }
    end

    def holding_value(holding) = convert(holding.amount_in_account_currency(unconvertible: 0), holding.account.currency)

    # Dividends paid on a long-term holding, in its account's currency: 0 when
    # the company pays Zakat itself, nil while the owner has not said.
    def holding_dividends(holding)
      record = purposes[[ holding.account_id, holding.security_id ]]
      terms = holding.account.accountable
      return 0.to_d if record ? record.company_pays : terms.zakat_company_pays

      (record&.dividends_amount || terms.zakat_dividends)&.to_d
    end

    # The same for an investment account entered as a single balance.
    def account_dividends(account)
      terms = account.accountable
      return 0.to_d if terms.zakat_company_pays

      terms.zakat_dividends&.to_d
    end

    # Long-term stock whose dividends are not given: shown, not counted.
    def stocks_without_share
      held = holdings.select { |h| purpose_for(h) == "long_term" && holding_dividends(h).nil? }
                     .map { |h| Notice.new(name: h.name, amount: holding_value(h), reason: "stock_share") }
      entered = long_term_accounts.select { |a| account_dividends(a).nil? }
                                  .map { |a| Notice.new(name: a.name, amount: convert(a.balance, a.currency), reason: "stock_share") }
      held + entered
    end

    def for_sale_line
      line(:for_sale, for_sale_accounts.sum { |a| convert(a.balance, a.currency) })
    end

    def rental_accounts
      (of_type("Vehicle") + of_type("Property")).select { |a| a.accountable.zakat_purpose == "rental" }
    end

    def rental_amount(account) = convert(account.accountable.zakat_rental_income.to_d, account.currency)

    def rental_line
      line(:rental_income, rental_accounts.sum { |a| rental_amount(a) })
    end

    # The rented assets, metals and dividends counted, each with what it adds.
    def stored_prices
      @stored_prices ||= ZakatMetalPrice.order(:date).to_a.group_by(&:metal)
    end

    def stored_price(metal, date)
      record = stored_prices.fetch(metal, []).reverse_each.find { |r| r.date <= date }
      record && convert(record.price, record.currency)
    end

    def standing_items
      rental_accounts.map { |a| [ a, rental_amount(a) ] } + counted_metals.map { |a| [ a, metal_value(a) ] } + dividend_items
    end

    # --- Gold and silver ---

    def metal_assets
      other_assets.select { |a| Zakat::METAL_CATEGORIES.include?(a.accountable.zakat_category) }
    end

    # Value of the pure metal in one item, at today's price, in the family currency.
    def metal_value(account)
      owned = account.accountable
      metal = owned.zakat_category
      grams = owned.zakat_quantity.to_d
      price = metal_price_per_gram(metal) if Zakat::NISAB_GRAMS["default"].key?(metal)
      return convert(account.balance, account.currency) unless grams.positive? && price

      grams = grams * (owned.zakat_karat || 24) / 24 if metal == "gold"
      grams * price
    end

    # Worn jewelry is zakatable in the Hanafi school only.
    def metal_counts?(account)
      worn = account.accountable.zakat_category == "jewellery" || account.accountable.zakat_metal_use == "worn_jewelry"
      !worn || rules.worn_jewelry_counts?
    end

    def metals_line
      return nil if metal_assets.empty?

      line(:gold_silver, counted_metals.sum { |a| metal_value(a) })
    end

    # The metal items that enter the total: those the school counts at all,
    # and that reach the nisab by its way of combining.
    def counted_metals
      @counted_metals ||= begin
        items = metal_assets.select { |a| metal_counts?(a) }
        case rules.metal_combining
        when :parts then reaches_nisab?(items) ? items : []
        when :none then items.group_by { |a| metal_kind(a) }.values.select { |group| reaches_nisab?(group) }.flatten
        else items
        end
      end
    end

    # Worn jewellery entered without saying which metal is taken as gold.
    def metal_kind(account)
      account.accountable.zakat_category == "silver" ? "silver" : "gold"
    end

    # Whether these items, with the money held, make up one nisab when each is
    # taken as a share of its own. Without a price nothing can be judged, so
    # the items are counted.
    def reaches_nisab?(items)
      shares = items.map do |account|
        threshold = nisab_value(metal_kind(account))
        return true unless threshold&.positive?

        metal_value(account) / threshold
      end
      money = money_beside_metals
      return true if money.positive? && !nisab&.positive?

      shares.sum + (money.positive? ? money / nisab : 0) >= 1
    end

    # Money and goods held beside the metals, after debts.
    def money_beside_metals
      lines = [ cash_line, trading_stocks_line, for_sale_line, rental_line, crypto_line, owed_to_family_line ].compact
      [ lines.sum(&:amount) - debts, 0.to_d ].max
    end

    # --- Crypto ---

    def crypto_total
      @crypto_total ||= of_type("Crypto").sum { |a| convert(a.balance, a.currency) }
    end

    def crypto_line
      return nil unless include_crypto? && crypto_total.positive?

      line(:crypto, crypto_total)
    end

    # --- Money owed ---

    def owed_to_family_line
      line(:money_owed, receivables.select { |r| r.treatment.mode == :yearly }.sum(&:amount))
    end
end
