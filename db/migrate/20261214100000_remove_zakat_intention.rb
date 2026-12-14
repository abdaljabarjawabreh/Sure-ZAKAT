# Nothing asks for the owner's confirmation any more, so there is nothing to record. Keeping the
# column would say "confirmed" about payments that were never asked.
class RemoveZakatIntention < ActiveRecord::Migration[8.1]
  def change
    %i[zakat_payments zakat_kind_payments zakat_fitr_payments].each do |table|
      remove_column table, :intention, :boolean, default: false, null: false
    end
  end
end
