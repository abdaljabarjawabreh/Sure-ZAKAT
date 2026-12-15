require "test_helper"

class Zakat::MetalPriceTest < ActiveSupport::TestCase
  test "an unreachable price service gives no price and is logged for support" do
    Faraday.stubs(:get).raises(Faraday::ConnectionFailed, "down")

    assert_difference -> { DebugLogEntry.where(category: "zakat", source: "Zakat::MetalPrice").count }, 1 do
      assert_nil Zakat::MetalPrice.per_gram("gold", "USD")
    end
    entry = DebugLogEntry.where(source: "Zakat::MetalPrice").last
    assert_equal "gold", entry.metadata["metal"]
    assert_equal "Faraday::ConnectionFailed", entry.metadata["error_class"]
  end

  test "a refused request is logged with its status" do
    Faraday.stubs(:get).returns(stub(success?: false, status: 503))

    assert_nil Zakat::MetalPrice.per_gram("silver", "USD")
    assert_includes DebugLogEntry.where(source: "Zakat::MetalPrice").last.message, "503"
  end

  test "a lasting failure is logged once in each period" do
    Faraday.stubs(:get).raises(Faraday::TimeoutError)
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)

    assert_difference -> { DebugLogEntry.where(source: "Zakat::MetalPrice").count }, 1 do
      3.times { Zakat::MetalPrice.per_gram("gold", "USD") }
    end
  end
end
