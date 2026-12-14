class LinkZakatExpenses < ActiveRecord::Migration[8.1]
  def change
    %i[zakat_payments zakat_fitr_payments].each do |table|
      add_reference table, :entry, type: :uuid, foreign_key: { on_delete: :nullify }, index: { unique: table == :zakat_payments }
      add_column table, :expense_digest, :string
    end
  end
end
