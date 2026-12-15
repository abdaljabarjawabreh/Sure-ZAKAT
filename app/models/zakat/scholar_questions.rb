# A user's questions to a scholar and the answers they wrote down, kept in the
# scholar_questions column of their ZakatProfile.
#
# An answer is a note for the user. It never changes a Zakat figure: nothing in Zakat::Calculator reads it.
class Zakat::ScholarQuestions
  LIMIT = 100
  MAX_TEXT = 4000

  Question = Data.define(:id, :scholar_id, :madhhab, :body, :asked_on, :answer, :answered_by, :answered_on) do
    def answered? = answer.present?
    def scholar = Zakat::Scholars.find(scholar_id)
  end

  def initialize(user)
    @user = user
  end

  # Newest first.
  def all
    raw.map { |h| build(h) }.sort_by { |q| [ q.asked_on.to_s, q.id ] }.reverse
  end

  def find(id) = all.find { |q| q.id == id.to_s }

  # Returns the new question, or nil when the scholar is unknown or the text is empty.
  def ask(scholar_id:, body:)
    body = body.to_s.strip.first(MAX_TEXT)
    return nil if body.blank? || Zakat::Scholars.find(scholar_id).nil?

    entry = { "id" => SecureRandom.uuid, "scholar_id" => scholar_id.to_s, "madhhab" => @user.zakat_settings.madhhab,
              "body" => body, "asked_on" => Date.current.iso8601 }
    write { |list| (list << entry).last(LIMIT) }
    build(entry)
  end

  # Writes down the scholar's answer. Returns false when the question is not found or the answer is empty.
  def answer(id, answer:, answered_by: nil)
    answer = answer.to_s.strip.first(MAX_TEXT)
    return false if answer.blank?

    found = false
    write do |list|
      list.map do |h|
        next h unless h["id"] == id.to_s

        found = true
        h.merge("answer" => answer, "answered_by" => answered_by.to_s.strip.first(200).presence,
                "answered_on" => Date.current.iso8601)
      end
    end
    found
  end

  def remove(id)
    write { |list| list.reject { |h| h["id"] == id.to_s } }
  end

  private

    def raw
      Array(@user.zakat_settings.scholar_questions).select { |h| h.is_a?(Hash) && h["id"].present? }
    end

    # Re-reads the list under the profile's lock, so two requests do not overwrite each other.
    def write
      @user.zakat_settings.persist do |profile|
        list = Array(profile.scholar_questions).select { |h| h.is_a?(Hash) }
        profile.scholar_questions = yield(list)
      end
    end

    def build(h)
      Question.new(id: h["id"], scholar_id: h["scholar_id"], madhhab: h["madhhab"], body: h["body"].to_s,
                   asked_on: h["asked_on"], answer: h["answer"], answered_by: h["answered_by"], answered_on: h["answered_on"])
    end
end
