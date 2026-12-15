require "test_helper"

class Assistant::Function::SearchZakatRulesTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi")
    Zakat::Kb::Indexer.stubs(:indexed?).returns(false)
    @function = Assistant::Function::SearchZakatRules.new(@user)
    @user.zakat_settings.update_preferences(Zakat::FLAGS.to_h { |flag| [ :"#{flag}_enabled", true ] }.except(:reminders_enabled))
  end

  test "answers for the user's madhhab and returns excerpts" do
    result = @function.call("query" => "nisab silver")

    assert_equal "hanafi", result[:madhhab]
    assert_equal "keyword", result[:search_mode].to_s
    assert result[:excerpts].any?
    assert result[:excerpts].reject { |e| Zakat::Kb.find(e[:id]).always_include? }.all? { |e| Zakat::Kb.find(e[:id]).for_madhhab?("hanafi") }
  end

  test "a school other than the user's can be asked for explicitly" do
    assert_equal "maliki", @function.call("query" => "hawl", "madhhab" => "maliki")[:madhhab]
  end

  test "an unknown school falls back to the user's own" do
    assert_equal "hanafi", @function.call("query" => "hawl", "madhhab" => "nope")[:madhhab]
  end

  test "the schema requires an English query" do
    assert_includes @function.params_schema[:required], "query"
  end
end
