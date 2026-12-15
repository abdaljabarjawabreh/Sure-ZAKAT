# Zakat settings and tracking state move from the users.preferences JSON into a table of their own,
# with a column, a type and a default for each. Existing values are copied over and removed from
# preferences; `down` puts them back.
class CreateZakatProfiles < ActiveRecord::Migration[8.1]
  FLAGS = %w[family livestock crops planning assistant reminders].freeze

  PREFERENCE_KEYS = (%w[
    zakat_enabled zakat_madhhab zakat_calendar zakat_nisab_basis zakat_gold_nisab_grams zakat_debt_mode
    zakat_include_interest zakat_crypto_status zakat_gold_price_override zakat_silver_price_override
    zakat_shared_with_family zakat_fitr_staple zakat_fitr_price_per_kg zakat_animals_by_value
    zakat_animal_prices zakat_tour_seen zakat_evaluated_on zakat_tracked_from zakat_history_fingerprint
    zakat_removed_years zakat_scholar_questions zakat_reminders
  ] + FLAGS.map { |flag| "zakat_#{flag}_enabled" }).freeze

  def up
    create_table :zakat_profiles, id: :uuid do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, type: :uuid, index: { unique: true }
      t.boolean :enabled, null: false, default: false
      t.string :madhhab
      t.string :calendar, null: false, default: "hijri"
      t.string :nisab_basis, null: false, default: "lowest"
      t.integer :gold_nisab_grams, null: false, default: 85
      t.string :debt_mode, null: false, default: "due_within_hawl_only"
      t.boolean :include_interest, null: false, default: false
      t.string :crypto_status, null: false, default: "needs_scholar"
      t.decimal :gold_price_override, precision: 19, scale: 4
      t.decimal :silver_price_override, precision: 19, scale: 4
      FLAGS.each { |flag| t.boolean :"#{flag}_enabled", null: false, default: false }
      t.boolean :shared_with_family, null: false, default: false
      t.string :fitr_staple
      t.decimal :fitr_price_per_kg, precision: 19, scale: 4
      t.boolean :animals_by_value, null: false, default: false
      t.jsonb :animal_prices, null: false, default: {}
      t.boolean :tour_seen, null: false, default: false
      t.date :evaluated_on
      t.date :tracked_from
      t.string :history_fingerprint
      t.date :removed_years, array: true, null: false, default: []
      t.jsonb :scholar_questions, null: false, default: []
      t.timestamps
    end

    execute <<~SQL
      INSERT INTO zakat_profiles (
        user_id, enabled, madhhab, calendar, nisab_basis, gold_nisab_grams, debt_mode, include_interest, crypto_status,
        gold_price_override, silver_price_override, #{FLAGS.map { |flag| "#{flag}_enabled" }.join(", ")},
        shared_with_family, fitr_staple, fitr_price_per_kg, animals_by_value, animal_prices, tour_seen,
        evaluated_on, tracked_from, history_fingerprint, removed_years, scholar_questions, created_at, updated_at
      )
      SELECT
        id,
        #{flag_sql("zakat_enabled")},
        p->>'zakat_madhhab',
        COALESCE(p->>'zakat_calendar', 'hijri'),
        COALESCE(p->>'zakat_nisab_basis', 'lowest'),
        COALESCE(NULLIF(p->>'zakat_gold_nisab_grams', '')::integer, 85),
        COALESCE(p->>'zakat_debt_mode', 'due_within_hawl_only'),
        #{flag_sql("zakat_include_interest")},
        COALESCE(p->>'zakat_crypto_status', 'needs_scholar'),
        NULLIF(p->>'zakat_gold_price_override', '')::numeric,
        NULLIF(p->>'zakat_silver_price_override', '')::numeric,
        #{FLAGS.map { |flag| flag_sql("zakat_#{flag}_enabled") }.join(", ")},
        #{flag_sql("zakat_shared_with_family")},
        p->>'zakat_fitr_staple',
        NULLIF(p->>'zakat_fitr_price_per_kg', '')::numeric,
        #{flag_sql("zakat_animals_by_value")},
        COALESCE(p->'zakat_animal_prices', '{}'::jsonb),
        #{flag_sql("zakat_tour_seen")},
        NULLIF(p->>'zakat_evaluated_on', '')::date,
        NULLIF(p->>'zakat_tracked_from', '')::date,
        p->>'zakat_history_fingerprint',
        ARRAY(SELECT jsonb_array_elements_text(COALESCE(p->'zakat_removed_years', '[]'::jsonb))::date),
        COALESCE(p->'zakat_scholar_questions', '[]'::jsonb),
        NOW(), NOW()
      FROM (SELECT id, COALESCE(preferences, '{}'::jsonb) AS p FROM users) u
      WHERE p ?| ARRAY[#{PREFERENCE_KEYS.map { |key| connection.quote(key) }.join(", ")}]
    SQL

    execute "UPDATE users SET preferences = preferences - #{key_array} WHERE preferences ?| #{key_array}"
  end

  def down
    execute <<~SQL
      UPDATE users SET preferences = COALESCE(users.preferences, '{}'::jsonb) || jsonb_strip_nulls(jsonb_build_object(
        'zakat_enabled', z.enabled,
        'zakat_madhhab', z.madhhab,
        'zakat_calendar', z.calendar,
        'zakat_nisab_basis', z.nisab_basis,
        'zakat_gold_nisab_grams', z.gold_nisab_grams,
        'zakat_debt_mode', z.debt_mode,
        'zakat_include_interest', z.include_interest,
        'zakat_crypto_status', z.crypto_status,
        'zakat_gold_price_override', z.gold_price_override::text,
        'zakat_silver_price_override', z.silver_price_override::text,
        #{FLAGS.map { |flag| "'zakat_#{flag}_enabled', z.#{flag}_enabled" }.join(",\n        ")},
        'zakat_shared_with_family', z.shared_with_family,
        'zakat_fitr_staple', z.fitr_staple,
        'zakat_fitr_price_per_kg', z.fitr_price_per_kg::text,
        'zakat_animals_by_value', z.animals_by_value,
        'zakat_animal_prices', z.animal_prices,
        'zakat_tour_seen', z.tour_seen,
        'zakat_evaluated_on', z.evaluated_on::text,
        'zakat_tracked_from', z.tracked_from::text,
        'zakat_history_fingerprint', z.history_fingerprint,
        'zakat_removed_years', CASE WHEN cardinality(z.removed_years) > 0 THEN to_jsonb(z.removed_years::text[]) END,
        'zakat_scholar_questions', CASE WHEN jsonb_array_length(z.scholar_questions) > 0 THEN z.scholar_questions END
      ))
      FROM zakat_profiles z
      WHERE z.user_id = users.id
    SQL

    drop_table :zakat_profiles
  end

  private
    def flag_sql(key)
      "COALESCE((p->>'#{key}')::boolean, false)"
    end

    def key_array
      "ARRAY[#{PREFERENCE_KEYS.map { |key| connection.quote(key) }.join(", ")}]"
    end
end
