# When the Zakat years were last worked out, so the page can say how current its figures are.
class AddEvaluatedAtToZakatProfiles < ActiveRecord::Migration[8.1]
  def change
    add_column :zakat_profiles, :evaluated_at, :datetime
  end
end
