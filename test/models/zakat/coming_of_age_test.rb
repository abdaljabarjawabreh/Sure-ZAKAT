require "test_helper"

# A child marked as under age who comes of age (rules v5, section 2: only the
# Hanafi school asks no Zakat on a child's wealth).
class Zakat::ComingOfAgeTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    @user.update!(preferences: {})
    @user.zakat_settings.update_preferences(enabled: true, family_enabled: true, nisab_basis: "silver", silver_price_override: "33", gold_price_override: "100000")
  end

  test "two years held, one of them while under age, owe one year in the Hanafi school" do
    assert_equal 1, due_years("hanafi")
    assert_equal 2, due_years("shafii"), "the other schools charge a child's wealth"
  end

  test "unticking under age stores the date, and ticking it again clears it" do
    child = @user.zakat_dependants.create!(name: "Sara", relation: "child", minor: true)
    assert_nil child.adult_since

    child.update!(minor: false)
    assert_equal Date.current, child.adult_since

    child.update!(minor: true)
    assert_nil child.adult_since
  end

  private
    # 30,000 held for 800 days by a child who came of age 400 days ago, with
    # the years tracked since the money arrived.
    def due_years(school)
      @user.zakat_settings.update_preferences(madhhab: school)
      child = @user.zakat_dependants.create!(name: "Child #{school}", relation: "child", minor: false, adult_since: Date.current - 400,
                                             tracking: { "evaluated_on" => (Date.current - 800).iso8601, "tracked_from" => (Date.current - 800).iso8601 })
      savings = @family.accounts.create!(name: "Savings #{school}", balance: 30_000, cash_balance: 30_000, currency: @family.currency,
                                         owner: @user, zakat_dependant_id: child.id, accountable: Depository.new)
      (-800..-1).each do |offset|
        savings.balances.create!(date: Date.current + offset, balance: 30_000, cash_balance: 30_000, currency: savings.currency,
                                 start_cash_balance: 30_000, start_non_cash_balance: 0)
      end
      Zakat::Tracker.new(child.reload).refresh!
      child.zakat_cycles.where(status: "due").count
    end
end
