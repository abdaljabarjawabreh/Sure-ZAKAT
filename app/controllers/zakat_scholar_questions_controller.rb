# "Ask a scholar": prepares a question on what the app could not settle, lists who to send it to,
# and keeps the answer as a note. Answers never change a Zakat figure.
class ZakatScholarQuestionsController < ApplicationController
  include ZakatEnabled

  def index
    @questions = store.all
  end

  def new
    @scholars = Zakat::Scholars.all
    @body = params[:body].presence || draft
  end

  def create
    question = store.ask(scholar_id: params[:scholar_id], body: params[:body])

    if question
      redirect_to zakat_scholar_questions_path, notice: t(".saved")
    else
      redirect_to new_zakat_scholar_question_path, alert: t(".invalid")
    end
  end

  def edit
    @question = store.find(params[:id]) or return redirect_to(zakat_scholar_questions_path, alert: t(".not_found"))
  end

  def update
    if store.answer(params[:id], answer: params[:answer], answered_by: params[:answered_by])
      redirect_to zakat_scholar_questions_path, notice: t(".saved")
    else
      redirect_to edit_zakat_scholar_question_path(params[:id]), alert: t(".invalid")
    end
  end

  def destroy
    store.remove(params[:id])
    redirect_to zakat_scholar_questions_path, notice: t(".removed")
  end

  private

    def store
      @store ||= Zakat::ScholarQuestions.new(Current.user)
    end

    # A starting text from what the app left out for a scholar. Names and reasons only, no amounts.
    def draft
      madhhab = Current.user.zakat_settings.madhhab
      lines = [ t(".draft.intro"), "", t(".draft.madhhab", madhhab: madhhab ? t("zakat.madhhabs.#{madhhab}", default: madhhab.humanize) : t(".draft.no_madhhab")) ]

      items = Zakat::Calculator.new(Current.user).needs_scholar
      if items.any?
        lines << "" << t(".draft.items")
        items.each { |item| lines << "- #{item.name}: #{t("zakat.notices.#{item.reason}", default: item.reason.to_s.humanize)}" }
      end

      lines << "" << t(".draft.question")
      lines.join("\n")
    rescue StandardError => e
      Zakat.capture_failure("Scholar question draft could not list what needs a scholar", error: e,
                            source: "ZakatScholarQuestionsController#draft", user: Current.user, family: Current.family)
      t(".draft.intro")
    end
end
