# Animals owed in kind: one herd per kind of animal, judged on all the owner has,
# however many accounts the animals are entered in. The herd's year is kept by
# Zakat::HerdTracker.
class Zakat::Calculator::Livestock < Zakat::Calculator::Part
  # What the herd would owe today. `reached_on` is the day it first had enough
  # animals, nil below the nisab.
  Herd = Data.define(:name, :category, :count, :due, :options, :reached_on, :unknown)
  HeadCountRow = Data.define(:counted_on, :count, :grazing_status)

  def herds
    return [] unless settings.livestock_enabled?

    @herds ||= herd_accounts.group_by { |a| a.accountable.zakat_category }.map do |category, list|
      count = count_on(category, Date.current)
      Herd.new(name: list.map(&:name).sort.to_sentence, category: category, count: count,
               due: rules.livestock_due(category, count), options: rules.livestock_options(category, count),
               reached_on: reached_on(category), unknown: list.select { |a| a.accountable.zakat_grazing_status.blank? }.map(&:name).sort)
    end
  end

  # The animals of one kind that owe Zakat as animals, held on `date`.
  def count_on(category, date)
    head_counts(category).sum do |_, rows|
      row = rows.reverse_each.find { |r| r.counted_on <= date }
      row && rules.livestock_counts?(row.grazing_status) ? row.count : 0
    end
  end

  # The fewest such animals held on any day from `from` to `to`.
  def lowest_count(category, from, to)
    days = head_counts(category).values.flatten.map(&:counted_on).select { |d| d > from && d <= to }
    ([ from ] + days).uniq.map { |date| count_on(category, date) }.min
  end

  private
    def herd_accounts = other_assets.select { |a| Zakat::LIVESTOCK_CATEGORIES.include?(a.accountable.zakat_category) }

    # The first day the animals held since then make up the nisab. Animals with
    # no date count from the day they were entered.
    def reached_on(category)
      days = head_counts(category).values.flatten.map(&:counted_on).uniq.sort
      days.find { |date| count_on(category, date) >= rules.livestock_threshold(category) }
    end

    # { entry id => [rows by date] } for one kind of animal: the rows on record,
    # and for an entry with none, its own fields from the day it was held since.
    def head_counts(category)
      @head_counts ||= begin
        stored = ZakatHeadCount.where(user_id: user.id).order(:counted_on).to_a.group_by(&:category)
        Zakat::LIVESTOCK_CATEGORIES.index_with { |kind| rows_for(kind, stored.fetch(kind, [])) }
      end
      @head_counts.fetch(category)
    end

    def rows_for(kind, stored)
      rows = stored.group_by(&:other_asset_id).transform_values { |list| list.map { |r| HeadCountRow.new(r.counted_on, r.count, r.grazing_status) } }
      other_assets.select { |a| a.accountable.zakat_category == kind && !rows.key?(a.accountable_id) }.each do |a|
        owned = a.accountable
        rows[a.accountable_id] = [ HeadCountRow.new(owned.zakat_held_since || a.created_at.to_date, owned.zakat_quantity.to_i, owned.zakat_grazing_status) ]
      end
      rows
    end
end
