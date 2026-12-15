require "test_helper"

class Zakat::ScholarQuestionsTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @user.zakat_settings.update_preferences(enabled: true, madhhab: "shafii")
    @store = Zakat::ScholarQuestions.new(@user)
    @scholar = Zakat::Scholars.all.first
  end

  test "only official bodies are listed, and none has a contact link until it is confirmed" do
    assert_equal %w[palestinian-dar-al-ifta awqaf-zakat-committees an-najah-sharia-faculty], Zakat::Scholars.all.map(&:id)
    assert_empty Zakat::Scholars.all.select(&:contactable?)
  end

  test "a question is kept with the user's madhhab" do
    question = @store.ask(scholar_id: @scholar.id, body: "  Is my crypto zakatable?  ")

    assert_equal "Is my crypto zakatable?", question.body
    assert_equal "shafii", @user.reload.zakat_settings.scholar_questions.first["madhhab"]
    assert_not Zakat::ScholarQuestions.new(@user).find(question.id).answered?
  end

  test "an empty question or an unknown body is refused" do
    assert_nil @store.ask(scholar_id: @scholar.id, body: " ")
    assert_nil @store.ask(scholar_id: "nope", body: "q")
    assert_empty Zakat::ScholarQuestions.new(@user.reload).all
  end

  test "an answer is a note and does not change the Zakat figures" do
    before = Zakat::Calculator.new(@user).money_due
    question = @store.ask(scholar_id: @scholar.id, body: "q")

    assert @store.answer(question.id, answer: "It is zakatable.", answered_by: "Sheikh A")
    found = Zakat::ScholarQuestions.new(@user.reload).find(question.id)
    assert found.answered?
    assert_equal "Sheikh A", found.answered_by
    assert_equal before, Zakat::Calculator.new(@user).money_due
  end

  test "answering an unknown question or with no text fails" do
    question = @store.ask(scholar_id: @scholar.id, body: "q")

    assert_not @store.answer("nope", answer: "x")
    assert_not @store.answer(question.id, answer: "")
  end

  test "other preferences are kept and a question can be removed" do
    question = @store.ask(scholar_id: @scholar.id, body: "q")
    @store.remove(question.id)

    assert_empty Zakat::ScholarQuestions.new(@user.reload).all
    assert_equal "shafii", @user.zakat_settings.madhhab
    assert @user.zakat_settings.enabled?
  end
end
