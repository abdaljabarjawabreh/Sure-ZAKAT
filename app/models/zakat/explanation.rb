# Why one line of the Zakat page is what it is: the rule, what the chosen
# school says, what went into the figure, and where the rule comes from.
# The wording is under zakat.why and follows docs/zakat/ZAKAT_INDIVIDUAL_RULES_EN_v5.md,
# whose section numbers and sources are the ones listed here.
class Zakat::Explanation
  # section:   the section of the rulebook
  # certainty: :settled, :fewer_sources or :differs, from the rulebook's A, B and C tags
  # schools:   the wording differs by school
  Topic = Data.define(:section, :certainty, :schools, :sources)

  ZATCA = "https://www.zatca.gov.sa/ar/HelpCenter/guidelines/Documents/Zakat_Individual.pdf".freeze
  # Those with no address are cited by name only.
  SOURCES = {
    zatca: ZATCA,
    zatca_livestock: "https://www.zatca.gov.sa/ar/eServices/Documents/eServices_Manual_258.pdf",
    egypt_debts: "https://www.dar-alifta.org/ar/fatwa/details/15928",
    egypt_owed: "https://www.dar-alifta.org/ar/fatwa/details/23878",
    egypt_early: "https://www.dar-alifta.org/ar/fatwa/details/13922",
    egypt_fitr: nil,
    dorar_combining: "https://dorar.net/feqhia/2155",
    dorar_jewelry: "https://dorar.net/feqhia/2134",
    dorar_trade: "https://dorar.net/feqhia/2174",
    dorar_early: "https://dorar.net/feqhia/2432",
    dorar_minors: "https://dorar.net/feqhia/2106",
    dorar_fitr: "https://dorar.net/feqhia/2595",
    islamweb_grazing: "https://islamweb.net/en/fatwa/18856",
    islamweb_crops: "https://islamweb.net/en/fatwa/13152",
    iifa_shares: nil,
    iifa_rent: nil,
    iifa_money: nil,
    islamqa_interest: nil,
    islamqa_received: nil,
    nzf_nisab: "https://nzf.org.uk/?p=7530"
  }.freeze

  TOPICS = {
    cash: Topic.new("5.1", :settled, false, %i[zatca iifa_money]),
    trading_stocks: Topic.new("5.8", :settled, false, %i[iifa_shares zatca]),
    long_term_stocks: Topic.new("5.8", :settled, false, %i[iifa_shares]),
    stock_share: Topic.new("5.8", :settled, false, %i[iifa_shares]),
    for_sale: Topic.new("5.5", :settled, false, %i[dorar_trade zatca]),
    rental_income: Topic.new("5.9", :settled, false, %i[iifa_rent zatca]),
    gold_silver: Topic.new("5.2, 5.4", :fewer_sources, true, %i[zatca dorar_combining]),
    worn_jewelry: Topic.new("5.3", :settled, true, %i[dorar_jewelry]),
    below_nisab: Topic.new("5.4", :fewer_sources, true, %i[dorar_combining]),
    crypto: Topic.new("5.8", :differs, false, []),
    interest: Topic.new("5.1", :fewer_sources, false, %i[islamqa_interest]),
    money_owed: Topic.new("5.6", :settled, true, %i[egypt_owed]),
    debts: Topic.new("5.7", :settled, true, %i[egypt_debts]),
    already_paid: Topic.new("7", :settled, true, %i[egypt_early dorar_early]),
    net_wealth: Topic.new("3", :settled, true, %i[nzf_nisab zatca]),
    year: Topic.new("4", :settled, true, %i[zatca islamqa_received]),
    money_due: Topic.new("5.1", :settled, false, %i[zatca]),
    livestock: Topic.new("5.20", :settled, true, %i[zatca_livestock islamweb_grazing]),
    crops: Topic.new("5.21", :fewer_sources, true, %i[islamweb_crops]),
    fitr: Topic.new("13", :settled, true, %i[dorar_fitr egypt_fitr]),
    minor: Topic.new("2", :settled, true, %i[dorar_minors])
  }.freeze

  def initialize(user, key, account_id: nil)
    @user = user
    @key = key.to_sym if TOPICS.key?(key.to_sym)
    @account_id = account_id
  end

  attr_reader :key

  def known? = key.present?

  def topic = TOPICS.fetch(key)

  def calculator = @calculator ||= Zakat::Calculator.new(@user)

  def currency = calculator.currency

  # The rate of the year now open, which keeps the calendar it began on.
  def money_rate = Zakat::Tracker.new(@user, calculator: calculator).money_rate

  # The item itself when the line is about one, otherwise the line's name.
  def title = item&.name || I18n.t("zakat.why.#{key}.title")

  def rule = I18n.t("zakat.why.#{key}.rule")

  # What the chosen school says, when the schools differ on this.
  def school_rule = (I18n.t("zakat.why.#{key}.schools.#{school}") if topic.schools)

  def school = calculator.rules.madhhab || "none"

  def amount = item ? item.amount : line_amount

  # What went into the figure.
  def items = item ? [] : calculator.line_items(key)

  # The Zakat this line adds at the year's rate; nil for what is not counted.
  def zakat_share
    return unless calculator.wealth_lines.any? { |line| line.key == key } && amount&.positive?

    calculator.round_down(amount * money_rate)
  end

  # Money owed to the user: how this one is treated.
  def receivable
    return unless key == :money_owed && @account_id

    @receivable ||= calculator.receivables.find { |r| r.account.id == @account_id }
  end

  def sources = topic.sources.map { |source| [ I18n.t("zakat.why.sources.#{source}"), SOURCES.fetch(source) ] }

  private
    def item
      return unless receivable

      Zakat::Calculator::Item.new(name: receivable.account.name, amount: receivable.amount)
    end

    def line_amount
      case key
      when :debts then -calculator.debts
      when :already_paid then -calculator.excluded_amount
      when :net_wealth then calculator.net_wealth
      when :interest then calculator.interest_excluded
      else calculator.wealth_lines.find { |line| line.key == key }&.amount
      end
    end
end
