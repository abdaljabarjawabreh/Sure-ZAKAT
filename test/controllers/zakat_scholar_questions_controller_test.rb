require "test_helper"

class ZakatScholarQuestionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "hanafi")
  end

  test "the Zakat page shows the button" do
    get zakat_path
    assert_response :success
    assert_select "[data-testid=zakat-ask-scholar]"
  end

  test "the form lists the three bodies and a starting text" do
    get new_zakat_scholar_question_path
    assert_response :success
    Zakat::Scholars.all.each { |s| assert_includes response.body, s.name }
    assert_includes response.body, "Hanafi"
  end

  test "ask, answer and remove a question" do
    post zakat_scholar_questions_path, params: { scholar_id: "palestinian-dar-al-ifta", body: "My question" }
    assert_redirected_to zakat_scholar_questions_path
    id = Zakat::ScholarQuestions.new(@user.reload).all.first.id

    get zakat_scholar_questions_path
    assert_response :success
    assert_includes response.body, "My question"

    get edit_zakat_scholar_question_path(id)
    assert_response :success

    patch zakat_scholar_question_path(id), params: { answer: "Yes", answered_by: "Sheikh" }
    assert_redirected_to zakat_scholar_questions_path
    assert Zakat::ScholarQuestions.new(@user.reload).find(id).answered?

    delete zakat_scholar_question_path(id)
    assert_empty Zakat::ScholarQuestions.new(@user.reload).all
  end

  test "an empty question is refused" do
    post zakat_scholar_questions_path, params: { scholar_id: "palestinian-dar-al-ifta", body: "" }
    assert_redirected_to new_zakat_scholar_question_path
  end

  test "off until Zakat is turned on" do
    @user.zakat_settings.update_preferences(enabled: false)
    get new_zakat_scholar_question_path
    assert_redirected_to settings_preferences_path
  end
end
