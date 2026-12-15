require "test_helper"

# Rules v5, 5.20: grazing per school, and a herd judged by what it held
# during its year.
class Zakat::LivestockGrazingTest < ActiveSupport::TestCase
  setup { reset }

  def reset
    @user = users(:family_admin)
    @family = @user.family
    @family.accounts.destroy_all
    ZakatHeadCount.delete_all
    @user.zakat_herd_years.delete_all
    @user.update!(preferences: {})
    @user.zakat_settings.update_preferences(enabled: true, livestock_enabled: true, nisab_basis: "silver", silver_price_override: "33")
  end

  test "grazing, fed and working animals per school" do
    { "grazing" => %w[hanafi maliki shafii hanbali], "fed" => %w[maliki], "working" => [] }.each do |status, owing|
      %w[hanafi maliki shafii hanbali].each do |school|
        assert_equal owing.include?(school), Zakat::Rules.for(school).livestock_counts?(status), "#{status} #{school}"
      end
    end
    assert_not Zakat::Rules.for("maliki").livestock_counts?(nil), "unknown is for a scholar"
  end

  test "fed sheep owe in the Maliki school only" do
    flock(50, "fed")
    { "maliki" => 50, "hanafi" => 0, "shafii" => 0, "hanbali" => 0 }.each do |school, count|
      @user.zakat_settings.update_preferences(madhhab: school)
      assert_equal count, Zakat::Calculator.new(@user.reload).herds.sole.count, school
    end
  end

  test "an entry with no grazing answer is not counted and is named" do
    @user.zakat_settings.update_preferences(madhhab: "maliki")
    account = flock(50, "grazing")
    account.accountable.update_column(:zakat_grazing_status, nil)
    ZakatHeadCount.delete_all

    herd = Zakat::Calculator.new(@user.reload).herds.sole
    assert_equal 0, herd.count
    assert_equal [ account.name ], herd.unknown
    account.accountable.zakat_grazing_status = "fed"
    account.accountable.zakat_grazing_status = nil
    account.accountable.zakat_quantity = 51
    assert_not account.accountable.valid?, "a livestock entry needs the answer"
  end

  test "a herd sold after its year ended still owes that year, in every school" do
    %w[hanafi maliki shafii hanbali].each do |school|
      reset
      @user.zakat_settings.update_preferences(madhhab: school)
      account = flock(50, "grazing", held_since: Date.current - 400)
      travel_to(Date.current - 1) { account.accountable.update!(zakat_quantity: 0) }

      Zakat::HerdTracker.new(@user.reload).refresh!
      assert_equal [ { "sheep" => 1 } ], @user.zakat_herd_years.where(status: "due").map(&:due), school
    end
  end

  test "a dip below the nisab during the year breaks it except in the Hanafi school" do
    %w[hanafi maliki shafii hanbali].each do |school|
      reset
      @user.zakat_settings.update_preferences(madhhab: school)
      account = flock(50, "grazing", held_since: Date.current - 400)
      travel_to(Date.current - 200) { account.accountable.update!(zakat_quantity: 30) }
      travel_to(Date.current - 150) { account.accountable.update!(zakat_quantity: 50) }

      Zakat::HerdTracker.new(@user.reload).refresh!
      assert_equal school == "hanafi" ? 1 : 0, @user.zakat_herd_years.where(status: "due").count, school
    end
  end

  test "the count at the year end sets what is due, not today's" do
    @user.zakat_settings.update_preferences(madhhab: "shafii")
    account = flock(130, "grazing", held_since: Date.current - 400)
    travel_to(Date.current - 10) { account.accountable.update!(zakat_quantity: 300) }

    Zakat::HerdTracker.new(@user.reload).refresh!
    assert_equal({ "sheep" => 2 }, @user.zakat_herd_years.find_by!(status: "due").due)
  end

  test "removing a herd keeps its history and ends it today" do
    account = flock(50, "grazing", held_since: Date.current - 400)
    account.accountable.update!(zakat_quantity: 45)
    account.destroy

    assert_equal [ [ Date.current - 400, 50 ], [ Date.current, 0 ] ], ZakatHeadCount.order(:counted_on).pluck(:counted_on, :count)
  end

  private
    def flock(count, status, held_since: Date.current - 30)
      account = @family.accounts.create!(name: "Flock #{SecureRandom.hex(3)}", balance: 0, currency: @family.currency, owner: @user,
                                         accountable: OtherAsset.new(zakat_category: "sheep", zakat_quantity: count,
                                                                     zakat_grazing_status: status, zakat_held_since: held_since))
      account.reload
    end
end
