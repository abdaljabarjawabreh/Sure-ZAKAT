# One person's Zakat al-Fitr for one Ramadan, marked as given.
class ZakatFitrPayment < ApplicationRecord
  belongs_to :user
  belongs_to :entry, optional: true

  validates :person_key, :name, :staple, :currency, :paid_on, presence: true
  validates :kilos, numericality: { greater_than: 0 }
end
