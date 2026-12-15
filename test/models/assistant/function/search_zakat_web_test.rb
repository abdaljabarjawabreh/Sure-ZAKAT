require "test_helper"

class Assistant::Function::SearchZakatWebTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi")
    @function = Assistant::Function::SearchZakatWeb.new(@user)
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  test "labels the result as web and tells the user to verify" do
    Zakat::WebSearch.stubs(:configured?).returns(true)
    Zakat::WebSearch.any_instance.stubs(:call).returns(Zakat::WebSearch::Result.new(answer: "text", sources: [ { title: "A", url: "https://a.example" } ]))

    result = @function.call("query" => "zakat on shares")

    assert_equal "web", result[:source]
    assert_match(/verify/i, result[:verify_notice])
    assert_equal 1, result[:sources].size
  end

  test "without a key it sends the user to a scholar" do
    Zakat::WebSearch.stubs(:configured?).returns(false)

    assert_equal "web_search_not_configured", @function.call("query" => "q")[:error]
  end

  test "a failed search is reported, not raised" do
    Zakat::WebSearch.stubs(:configured?).returns(true)
    Zakat::WebSearch.any_instance.stubs(:call).raises(Zakat::WebSearch::Error, "boom")

    assert_equal "web_search_failed", @function.call("query" => "q")[:error]
  end

  test "a failed search is written to the debug log for support" do
    Zakat::WebSearch.stubs(:configured?).returns(true)
    Zakat::WebSearch.any_instance.stubs(:call).raises(Zakat::WebSearch::Error, "Web search failed (HTTP 503)")

    assert_difference -> { DebugLogEntry.where(category: "zakat").count }, 1 do
      @function.call("query" => "q")
    end

    entry = DebugLogEntry.where(category: "zakat").last
    assert_equal "warn", entry.level
    assert_equal "gemini", entry.provider_key
    assert_equal @user, entry.user
    assert_equal @user.family, entry.family
    assert_match(/HTTP 503/, entry.message)
  end
end
