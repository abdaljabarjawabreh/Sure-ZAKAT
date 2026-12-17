require "test_helper"

# The Zakat fields on asset and trade forms sit in one group headed "Zakat",
# so they never read as the account's own fields.
class ZakatAssetFieldsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "each asset form groups its Zakat fields under one heading" do
    @user.zakat_settings.update_preferences(enabled: true)

    {
      edit_other_asset_path(accounts(:other_asset)) => I18n.t("zakat.category_label"),
      edit_vehicle_path(accounts(:vehicle)) => I18n.t("zakat.purpose_label"),
      edit_property_path(accounts(:property)) => I18n.t("zakat.purpose_label"),
      edit_investment_path(accounts(:investment)) => I18n.t("zakat.investment_purpose_label")
    }.each do |path, label|
      get path
      assert_response :success
      assert_select "fieldset", 1, path do
        assert_select "legend", text: I18n.t("zakat.fields.title")
        assert_select "p", text: I18n.t("zakat.fields.intro")
        assert_select "label", text: label
      end
    end
  end

  test "the forms show no Zakat group while Zakat is off" do
    @user.zakat_settings.update_preferences(enabled: false)

    [ edit_other_asset_path(accounts(:other_asset)), edit_vehicle_path(accounts(:vehicle)) ].each do |path|
      get path
      assert_response :success
      assert_no_match I18n.t("zakat.fields.intro"), response.body, path
    end
  end
end
