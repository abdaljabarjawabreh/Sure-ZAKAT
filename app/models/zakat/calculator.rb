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
class Zakat::Calculator
  Line = Data.define(:key, :name, :amount, :note)
  # Something counted inside a line: an account, a stock, the interest taken off.
  Item = Data.define(:name, :amount)
  # What the herd would owe today. `reached_on` is the day it first had enough
  # animals, nil below the nisab. Its year is kept by Zakat::HerdTracker.
  Herd = Data.define(:name, :category, :count, :due, :options, :reached_on, :unknown)
  # `payment` is the ZakatKindPayment that already covers it, if any.
  Harvest = Data.define(:account, :kg, :harvested_on, :irrigation, :due_kg, :payment, :debt_needs_scholar) do
    def paid? = !payment.nil?
    def owed? = due_kg.positive? && !paid?
  end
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
    @rules = Zakat::Rules.for(user.zakat_madhhab)
  end

  def currency = family.currency

  def accounts
    @accounts ||= user.zakat_accounts.visible.includes(:accountable).where.not(id: @without).to_a
  end

  # --- Nisab ---------------------------------------------------------------

  def nisab_basis = user.zakat_nisab_basis

  def metal_price_per_gram(metal)
    (@price_date && stored_price(metal, @price_date)) || user.zakat_metal_price_override(metal) || Zakat::MetalPrice.per_gram(metal, currency)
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

  def metal_price_overridden?(metal) = user.zakat_metal_price_override(metal).present?

  def nisab_grams(metal) = rules.nisab_grams(metal, gold_grams: user.zakat_gold_nisab_grams)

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

  def calendar = user.zakat_calendar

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
  def debts
    @debts ||= begin
      remaining = [ debt_before_offset - debt_offset, 0.to_d ].max
      case rules.debt_effect
      when :none then 0.to_d
      when :cash_only then [ remaining, cash_line.amount ].min
      else remaining
      end
    end
  end

  # Debts owed in full, before any offset or school rule.
  def debts_owed = debt_before_offset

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
    held - interest_excluded + (debt_before_offset - debts)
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
  def deposit_counted(account, balance)
    account.subtype == "cash" ? [ balance, 0.to_d ].max : balance
  end

  # [cash-like, other, trade goods]: the cash part includes debts (negative).
  # Trade goods are part of `other`.
  def component_parts(account, balance, cash_balance)
    rate = convert(1, account.currency)
    cash = other = trade = 0.to_d
    case account.accountable_type
    when "Depository"
      cash = deposit_counted(account, balance) if account.classification == "asset"
    when "Investment"
      if balance_only?(account)
        other = trade = account.accountable.zakat_purpose == "trading" ? balance : 0
      else
        cash = cash_balance
        other = trade = (balance - cash_balance) * trading_share(account)
      end
    when "Vehicle", "Property"
      other = trade = balance if account.accountable.zakat_purpose == "for_sale"
    when "OtherAsset"
      cash = balance if account.accountable.zakat_category == "money_owed" && receivable_for(account)&.treatment&.mode == :yearly
    when "Crypto"
      other = balance if include_crypto?
    end
    cash -= debt_component(account, balance) if account.classification == "liability"
    [ cash.to_d * rate, other.to_d * rate, trade.to_d * rate ]
  end

  # --- Interest, crypto, things left out --------------------------------------

  # Interest earned in the last year, kept out of the base unless the user
  # chose to include it. It cannot exceed the cash it sits in.
  def interest_excluded
    @interest_excluded ||= user.zakat_include_interest? ? 0.to_d : [ interest_total, gross_cash ].min
  end

  def interest_total
    @interest_total ||= interest_entries.sum { |e| e.amount }
  end

  InterestEntry = Data.define(:date, :name, :amount)

  # The transactions of the last year taken to be interest, in the family currency.
  def interest_entries
    @interest_entries ||= begin
      since = Date.current - hawl_days
      words = Zakat::INTEREST_WORDS.map { |w| "%#{w}%" }
      deposit_rows = Entry.where(account_id: of_type("Depository").map(&:id), entryable_type: "Transaction", excluded: false, date: since..Date.current)
                          .where("entries.amount < 0")
                          .joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
                          .joins("LEFT JOIN categories ON categories.id = transactions.category_id")
                          .where("categories.name ILIKE ANY (ARRAY[:words]) OR entries.name ILIKE ANY (ARRAY[:words])", words: words)
                          .pluck("entries.date", "entries.name", "entries.amount", "entries.currency", "categories.name")
                          .select { |_, name, _, _, category| [ name, category ].any? { |text| text.to_s.match?(Zakat::INTEREST_PATTERN) } }
      trade_rows = Entry.where(account_id: of_type("Investment").map(&:id), entryable_type: "Trade", excluded: false, date: since..Date.current)
                        .joins("INNER JOIN trades ON trades.id = entries.entryable_id")
                        .where(trades: { investment_activity_label: "Interest" })
                        .pluck("entries.date", "entries.name", "entries.amount", "entries.currency")
      (deposit_rows + trade_rows).map { |date, name, amount, cur| InterestEntry.new(date: date, name: name, amount: convert(amount.abs, cur)) }
                                 .sort_by(&:date).reverse
    end
  end

  def include_crypto? = user.zakat_crypto_status == "include_at_market_value"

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

  # One herd per kind of animal: the nisab is judged on all the owner has,
  # however many accounts they are entered in.
  def herds
    return [] unless user.zakat_livestock_enabled?

    @herds ||= other_assets.select { |a| Zakat::LIVESTOCK_CATEGORIES.include?(a.accountable.zakat_category) }
                           .group_by { |a| a.accountable.zakat_category }
                           .map do |category, herd_accounts|
      count = herd_count_on(category, Date.current)
      unknown = herd_accounts.select { |a| a.accountable.zakat_grazing_status.blank? }.map(&:name).sort
      Herd.new(name: herd_accounts.map(&:name).sort.to_sentence, category: category, count: count,
               due: rules.livestock_due(category, count), options: rules.livestock_options(category, count),
               reached_on: herd_reached_on(category), unknown: unknown)
    end
  end

  # The animals of one kind that owe Zakat as animals, held on `date`.
  def herd_count_on(category, date)
    head_counts(category).sum do |_, rows|
      row = rows.reverse_each.find { |r| r.counted_on <= date }
      row && rules.livestock_counts?(row.grazing_status) ? row.count : 0
    end
  end

  # The fewest such animals held on any day from `from` to `to`.
  def herd_lowest_count(category, from, to)
    days = head_counts(category).values.flatten.map(&:counted_on).select { |d| d > from && d <= to }
    ([ from ] + days).uniq.map { |date| herd_count_on(category, date) }.min
  end

  def harvests
    return [] unless user.zakat_crops_enabled?

    @harvests ||= other_assets.select { |a| a.accountable.zakat_category == "crops" }.map do |account|
      kg = account.accountable.zakat_quantity.to_d
      irrigation = account.accountable.zakat_irrigation
      harvested_on = account.accountable.zakat_harvested_on
      payment = crop_payments.find { |p| p.account_id == account.id && p.harvested_on == harvested_on }
      Harvest.new(account: account, kg: kg, harvested_on: harvested_on, irrigation: irrigation, due_kg: rules.crop_due_kg(kg, irrigation), payment: payment,
                  debt_needs_scholar: rules.crop_debt_deduction == :needs_scholar && owes_money?)
    end
  end

  def owes_money? = accounts.any? { |a| a.classification == "liability" && a.balance.positive? }

  # A harvest owes Zakat once, however long it is kept, so a crop payment does
  # not run out. A harvest is its account and its harvest date.
  def crop_payments
    @crop_payments ||= user.zakat_kind_payments.where(kind: "crop").newest_first.to_a
  end

  # Payments in kind whose year is not over.
  def kind_payments
    @kind_payments ||= user.zakat_kind_payments.covering(Date.current).to_a
  end

  # Records the crop owed on one harvest as paid, and returns the record; nil
  # when nothing is owed on it.
  def pay_crop!(account_id)
    harvest = harvests.find { |h| h.account.id == account_id && h.owed? }
    return unless harvest

    @crop_payments = @harvests = nil
    user.zakat_kind_payments.create!(
      kind: "crop", category: "crops", name: harvest.account.name, quantity: harvest.kg, irrigation: harvest.irrigation,
      account: harvest.account, harvested_on: harvest.harvested_on, due: { "kg" => harvest.due_kg.to_s }, paid_on: Date.current, ends_on: year_end(Date.current)
    )
  end

  # --- What is behind the figures -------------------------------------------

  # The accounts and stocks that make up one line of `wealth_lines`.
  def line_items(key)
    items = case key.to_sym
    when :cash
      (of_type("Depository").map { |a| [ a.name, convert(deposit_counted(a, a.balance), a.currency) ] } +
        of_type("Investment").reject { |a| balance_only?(a) }.map { |a| [ a.name, convert(a.cash_balance, a.currency) ] } +
        [ [ I18n.t("zakat.wealth.interest"), -interest_excluded ] ])
    when :trading_stocks
      holdings.select { |h| purpose_for(h) == "trading" }.map { |h| [ h.name, holding_value(h) ] } +
        of_type("Investment").select { |a| balance_only?(a) && a.accountable.zakat_purpose == "trading" }.map { |a| [ a.name, convert(a.balance, a.currency) ] }
    when :long_term_stocks then dividend_items.map { |a, amount| [ a.name, amount ] }
    when :for_sale
      (of_type("Vehicle") + of_type("Property")).select { |a| a.accountable.zakat_purpose == "for_sale" }.map { |a| [ a.name, convert(a.balance, a.currency) ] }
    when :rental_income then rental_accounts.map { |a| [ a.name, rental_amount(a) ] }
    when :gold_silver then counted_metals.map { |a| [ a.name, metal_value(a) ] }
    when :crypto then of_type("Crypto").map { |a| [ a.name, convert(a.balance, a.currency) ] }
    when :money_owed then receivables.select { |r| r.treatment.mode == :yearly }.map { |r| [ r.account.name, r.amount ] }
    when :debts then accounts.select { |a| a.classification == "liability" }.map { |a| [ a.name, convert(debt_component(a, a.balance), a.currency) ] }
    else []
    end
    items = items.reject { |_, amount| amount.zero? }.sort_by { |_, amount| -amount }.map { |name, amount| Item.new(name: name, amount: amount) }
    return items unless key.to_sym == :long_term_stocks

    # Shown with no amount of their own: they count as cash.
    items + dividends_in_cash.map do |_, amount, _, name|
      Item.new(name: I18n.t("zakat.dividends_in_cash", name: name, amount: Money.new(amount, currency).format), amount: 0.to_d)
    end
  end

  # An account's balance in the family currency.
  def account_value(account) = convert(account.balance, account.currency)

  # What other goods cover of the debts, so that much does not come off the wealth.
  def debts_covered_by_goods = [ debt_offset, debt_before_offset ].min

  # Cash the owner could spend.
  def spendable_cash = [ gross_cash, 0.to_d ].max

  # The part of today's wealth that is trade goods.
  def trade_goods = trading_stocks_line.amount + for_sale_line.amount

  def convert(amount, from_currency)
    Money.new(amount, from_currency).exchange_to(currency).amount
  rescue Money::ConversionError
    (@unconverted ||= Set.new) << from_currency
    0.to_d
  end

  private
    def other_assets
      @other_assets ||= accounts.select { |a| a.accountable_type == "OtherAsset" }
    end

    # The first day the animals held since then make up the nisab. Animals with
    # no date count from the day they were entered.
    def herd_reached_on(category)
      days = head_counts(category).values.flatten.map(&:counted_on).uniq.sort
      days.find { |date| herd_count_on(category, date) >= rules.livestock_threshold(category) }
    end

    # { entry id => [rows by date] } for one kind of animal: the rows on record,
    # and for an entry with none, its own fields from the day it was held since.
    HeadCountRow = Data.define(:counted_on, :count, :grazing_status)

    def head_counts(category)
      @head_counts ||= begin
        stored = ZakatHeadCount.where(user_id: user.id).order(:counted_on).to_a.group_by(&:category)
        Zakat::LIVESTOCK_CATEGORIES.index_with do |kind|
          rows = stored.fetch(kind, []).group_by(&:other_asset_id).transform_values { |list| list.map { |r| HeadCountRow.new(r.counted_on, r.count, r.grazing_status) } }
          other_assets.select { |a| a.accountable.zakat_category == kind && !rows.key?(a.accountable_id) }.each do |a|
            owned = a.accountable
            rows[a.accountable_id] = [ HeadCountRow.new(owned.zakat_held_since || a.created_at.to_date, owned.zakat_quantity.to_i, owned.zakat_grazing_status) ]
          end
          rows
        end
      end
      @head_counts.fetch(category)
    end

    def of_type(type) = accounts.select { |a| a.accountable_type == type && a.classification == "asset" }

    def line(key, amount, note = nil)
      Line.new(key: key, name: I18n.t("zakat.wealth.#{key}"), amount: amount, note: note)
    end

    def elapsed_years(since)
      since ? [ (Date.current - since).to_i / hawl_days, 0 ].max : 1
    end

    # --- Debts ---

    # Debts owed, in the family currency, that the school and the chosen mode
    # count against the wealth.
    def debt_before_offset
      @debt_before_offset ||= accounts.select { |a| a.classification == "liability" }.sum do |a|
        convert(debt_component(a, a.balance), a.currency)
      end
    end

    # The part of one liability that counts as a debt, in its own currency.
    def debt_component(account, balance)
      return 0.to_d if rules.debt_effect == :none

      case user.zakat_debt_mode
      when "none" then 0.to_d
      when "all" then balance.to_d
      else due_within_year(account, balance.to_d)
      end
    end

    # Only what falls due inside the next year: twelve instalments of a loan;
    # a card or other debt is due in full.
    def due_within_year(account, balance)
      return balance unless account.accountable_type == "Loan"

      loan = account.accountable
      payment = loan.monthly_payment&.amount
      payment ||= (loan.original_balance.amount / loan.term_months if loan.term_months.to_i.positive?)
      payment ? [ balance, payment.to_d * 12 ].min : balance
    rescue StandardError
      balance
    end

    # What the family owns and could sell to pay its debts, and that no Zakat
    # is due on: the home does not count. The Maliki school only counts what
    # has been owned for a year, land and other spare property included.
    def debt_offset
      @debt_offset ||= begin
        sellable = offset_assets
        sellable = sellable.select { |a| a.start_date <= Date.current - hawl_days } if rules.madhhab == "maliki"
        sellable.sum { |a| convert(offset_value(a), a.currency) }
      end
    end

    def offset_assets
      accounts.select do |a|
        next false unless a.classification == "asset"

        case a.accountable_type
        when "Vehicle" then a.accountable.zakat_purpose != "for_sale"
        when "Property" then a.accountable.zakat_purpose == "rental" || spare_property?(a)
        when "OtherAsset" then a.accountable.zakat_category.blank?
        when "Crypto" then !include_crypto?
        when "Investment" then true
        else false
        end
      end
    end

    # Personal property the Maliki school can set against a debt. Only the
    # kinds that are clearly not the family's home; one with no kind given is
    # taken to be the home.
    def spare_property?(account)
      rules.madhhab == "maliki" && account.accountable.zakat_purpose != "for_sale" &&
        Zakat::SPARE_PROPERTY_SUBTYPES.include?(account.accountable.subtype)
    end

    # Investments offer only long-term stock: trading stock is already zakatable.
    def offset_value(account)
      return account.balance unless account.accountable_type == "Investment"

      balance_only?(account) ? (account.accountable.zakat_purpose == "long_term" ? account.balance : 0) : (account.balance - account.cash_balance) * (1 - trading_share(account))
    end

    # --- Lines ---

    def gross_cash
      @gross_cash ||= of_type("Depository").sum { |a| convert(deposit_counted(a, a.balance), a.currency) } +
                      of_type("Investment").reject { |a| balance_only?(a) }.sum { |a| convert(a.cash_balance, a.currency) } + @cash_change
    end

    def cash_line
      @cash_line ||= line(:cash, gross_cash - interest_excluded)
    end

    def purposes
      @purposes ||= ZakatSecurityPurpose.where(account_id: accounts.map(&:id)).index_by { |p| [ p.account_id, p.security_id ] }
    end

    def purpose_for(holding)
      purposes[[ holding.account_id, holding.security_id ]]&.purpose || holding.account.accountable.zakat_purpose
    end

    # An investment account entered as a single balance, with no holdings. Its
    # balance is taken to be stock, counted by the account's own purpose.
    def balance_only?(account)
      account.accountable_type == "Investment" && holdings.none? { |h| h.account_id == account.id }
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

    # Long-term stock whose dividends are not given: shown, not counted.
    def stocks_without_share
      held = holdings.select { |h| purpose_for(h) == "long_term" && holding_dividends(h).nil? }
                     .map { |h| Notice.new(name: h.name, amount: holding_value(h), reason: "stock_share") }
      entered = long_term_accounts.select { |a| account_dividends(a).nil? }
                                  .map { |a| Notice.new(name: a.name, amount: convert(a.balance, a.currency), reason: "stock_share") }
      held + entered
    end

    def for_sale_line
      total = (of_type("Vehicle") + of_type("Property")).select { |a| a.accountable.zakat_purpose == "for_sale" }
                                                         .sum { |a| convert(a.balance, a.currency) }
      line(:for_sale, total)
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
