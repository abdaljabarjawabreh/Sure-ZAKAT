# The ways a Hawl year may change status. A running year can fall due, break,
# lapse or be paid early; a due year can be paid; a paid year never changes.
# Rebuilding the past is the one other path: an unpaid year found again is
# restarted as running.
module Zakat::Hawl::Transitions
  extend ActiveSupport::Concern

  ALLOWED = { "active" => %w[due broken lapsed paid], "due" => %w[paid] }.freeze

  included do
    validate :status_change_allowed, on: :update, if: :will_save_change_to_status?
  end

  def mature!(date:, net:) = update!(status: "due", matured_on: date, matured_net: net)

  def break!(**attributes) = update!(status: "broken", **attributes)

  def lapse! = update!(status: "lapsed")

  def settle!(paid_on:, amount:, net:, currency:, snapshot:)
    update!(status: "paid", paid_on: paid_on, paid_amount: amount, paid_net: net, currency: currency, snapshot: snapshot)
  end

  # For Zakat::Hawl::Replay only: an unpaid year worked out again.
  def restart!(attributes)
    @restarting = true
    update!(attributes)
  ensure
    @restarting = false
  end

  private
    def status_change_allowed
      from = status_in_database
      return if @restarting && from != "paid"
      return if ALLOWED.fetch(from, []).include?(status)

      errors.add(:status, :invalid_transition, message: "cannot change from #{from} to #{status}")
    end
end
