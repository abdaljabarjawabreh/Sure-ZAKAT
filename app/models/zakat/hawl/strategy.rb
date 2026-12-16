# How a school keeps the Hawl. Zakat::Hawl::SingleCycle keeps one year for all
# the wealth (Hanafi); Zakat::Hawl::SeparateReceipts gives every receipt a year
# of its own (Maliki, Shafi'i, Hanbali). Zakat::Hawl::Replay walks the days and
# asks the strategy to move the years on; Zakat::Tracker asks it what a year
# is paid on.
class Zakat::Hawl::Strategy
  def self.for(tracker)
    (tracker.rules.separate_receipts? ? Zakat::Hawl::SeparateReceipts : Zakat::Hawl::SingleCycle).new(tracker)
  end

  def initialize(tracker)
    @tracker = tracker
  end

  # Called once before a replay, with the cash held on its first day.
  def begin_replay(_cash) = nil

  # Moves the open years on by one day. Returns the years still open.
  # `returning` is money paid on early whose year ended today, so it counts
  # again from today.
  def advance(cycles, date, wealth:, cash:, trade:, nisab:, replay:, returning:)
    raise NotImplementedError
  end

  # Whether paying ahead of the year end is credit towards it, leaving the
  # year open, rather than closing it.
  def early_payment_is_credit? = false

  # The wealth a year's Zakat is worked out on.
  def payable_net(cycle)
    raise NotImplementedError
  end

  # What a running year would come to if nothing changed, at the rate of the
  # calendar it began on. `unpaid` is still owed for earlier years of it.
  def expected_on(cycle, unpaid)
    raise NotImplementedError
  end

  # Extra detail kept with a payment, or nil.
  def payment_detail(_parts) = nil

  private
    attr_reader :tracker

    delegate :calculator, :rules, to: :tracker
end
