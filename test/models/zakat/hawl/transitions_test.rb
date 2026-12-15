require "test_helper"

class Zakat::Hawl::TransitionsTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @user.zakat_cycles.destroy_all
  end

  test "a running year can fall due and then be paid" do
    year = cycle("active")
    year.mature!(date: Date.current, net: 5000)
    assert_equal "due", year.reload.status

    year.settle!(paid_on: Date.current, amount: 125, net: 5000, currency: "USD", snapshot: {})
    assert_equal "paid", year.reload.status
  end

  test "a running year can break or lapse" do
    assert_equal "broken", cycle("active").tap(&:break!).reload.status
    assert_equal "lapsed", cycle("active").tap(&:lapse!).reload.status
  end

  test "a paid year never changes status" do
    paid = cycle("paid")

    assert_raises(ActiveRecord::RecordInvalid) { paid.update!(status: "active") }
    assert_raises(ActiveRecord::RecordInvalid) { paid.restart!(status: "active") }
    assert_equal "paid", paid.reload.status
  end

  test "a closed year cannot become due again or be paid" do
    assert_raises(ActiveRecord::RecordInvalid) { cycle("broken").settle!(paid_on: Date.current, amount: 1, net: 1, currency: "USD", snapshot: {}) }
    assert_raises(ActiveRecord::RecordInvalid) { cycle("lapsed").mature!(date: Date.current, net: 1) }
    assert_raises(ActiveRecord::RecordInvalid) { cycle("due").update!(status: "active") }
  end

  test "rebuilding the past may restart an unpaid year" do
    year = cycle("broken")
    year.restart!(status: "active")

    assert_equal "active", year.reload.status
  end

  private
    def cycle(status)
      @user.zakat_cycles.create!(started_on: Date.current - 30, ends_on: Date.current + 300, calendar: "hijri", status: status)
    end
end
