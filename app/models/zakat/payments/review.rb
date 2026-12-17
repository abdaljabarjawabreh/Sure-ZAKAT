# What recording a payment would settle, as the user saw it in the payment dialog.
#
# Built from Zakat::Tracker#payment_parts, so it describes the calculation that `pay!` records and
# adds none of its own. Its digest covers only what the payment is made of: the currency, the
# years being paid (completed or early) with their amounts, and the credit already recorded.
# Anything else that changes (a profile picture, a balance that leaves these unchanged) does not
# affect it.
#
# The dialog carries a signed token holding the digest. On submit the server builds the review
# again under lock and records the payment only if the digest still matches; the browser never
# supplies an amount.
class Zakat::Payments::Review
  Changed = Class.new(StandardError)
  PURPOSE = "zakat/payment_review".freeze
  TOKEN_LIFETIME = 1.hour

  # What a token says was reviewed. The amounts are the same figures the dialog showed, kept so a
  # changed payment can be shown beside the old one. The token is signed, not encrypted.
  Reviewed = Data.define(:digest, :amount, :early, :currency)

  attr_reader :currency, :parts, :credit

  def self.verifier = Rails.application.message_verifier(:zakat_payment_review)

  # The user's token, or nil when it is missing, altered, expired or minted for someone else.
  def self.reviewed(token, user)
    payload = verifier.verified(token.to_s, purpose: purpose(user))
    return unless payload.is_a?(Hash)

    Reviewed.new(digest: payload["digest"].to_s, amount: payload["amount"].to_s.to_d, early: payload["early"].to_s.to_d, currency: payload["currency"].to_s)
  end

  def self.purpose(user) = "#{PURPOSE}/#{user.id}"

  # The review behind every "Record payment", for the user's own Zakat and for a family member's.
  # It settles completed years only, unless the person chose to include the early part; when only
  # early payment is possible, that is what it covers. Sharing it keeps both flows the same.
  def self.for_payment(holder, tracker, include_early: false)
    new(holder, tracker, due_only: !include_early && tracker.remaining_due.positive?)
  end

  def initialize(user, tracker, due_only: false)
    @user = user
    @currency = tracker.calculator.currency
    @parts = tracker.payment_parts
    @parts = @parts.select { |cycle, _, _| cycle.due? } if due_only
    @credit = tracker.credit
    @early_is_credit = tracker.strategy.early_payment_is_credit?
    @held = tracker.held?
  end

  # While an account's currency has no exchange rate the years are held, so nothing can be recorded.
  def held? = @held

  # Whether paying early leaves the year open, as credit towards it (Hanafi), rather than closing it.
  def early_is_credit? = @early_is_credit

  # Everything the years payable now come to, early payment included.
  def total = parts.sum(0.to_d) { |_, _, amount| amount }

  # The part on completed years; the rest is early payment.
  def completed = parts.select { |cycle, _, _| cycle.due? }.sum(0.to_d) { |_, _, amount| amount }

  def early = total - completed

  # What is left to record once the credit is counted.
  def remaining = [ total - credit, 0.to_d ].max

  # The same for completed years only.
  def due_remaining = [ completed - credit, 0.to_d ].max

  def payable? = !held? && remaining.positive?

  def digest = Digest::SHA256.hexdigest(canonical.to_json)

  def token
    self.class.verifier.generate(
      { "digest" => digest, "amount" => decimal(remaining), "early" => decimal(early), "currency" => currency },
      purpose: self.class.purpose(@user), expires_in: TOKEN_LIFETIME
    )
  end

  def matches?(reviewed) = reviewed.present? && ActiveSupport::SecurityUtils.secure_compare(digest, reviewed.digest)

  # Why a payment differs from the one reviewed: :currency, :amount, or :breakdown when the total
  # is the same but its split between completed and early years is not.
  def change_from(reviewed)
    return :currency if reviewed.currency != currency
    return :amount if reviewed.amount != remaining

    :breakdown
  end

  private
    # Ordered, so the same assessment gives the same digest however the records come back.
    def canonical
      {
        user: @user.id, currency: currency, credit: decimal(credit), total: decimal(total),
        cycles: parts.sort_by { |cycle, _, _| [ cycle.started_on, cycle.id.to_s ] }.map do |cycle, _, amount|
          [ cycle.id, cycle.started_on.iso8601, cycle.ends_on.iso8601, cycle.due?, decimal(amount) ]
        end
      }
    end

    # The same number always gives the same text: 250, 250.0 and 250.00 are alike.
    def decimal(value) = value.to_d.round(8).to_s("F")
end
