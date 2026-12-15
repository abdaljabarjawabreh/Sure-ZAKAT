class Assistant::Function::SearchZakatWeb < Assistant::Function
  class << self
    def name
      "search_zakat_web"
    end

    def description
      <<~INSTRUCTIONS
        Search the web for a Zakat question the rulebook could not answer. Call search_zakat_rules FIRST.
        Use this only when that returned nothing relevant, or only excerpts marked needs_scholar that do not settle the question.

        When you use its result you MUST:
        - say clearly that this came from the web and is NOT from the app's rulebook;
        - tell the user to verify it with a qualified scholar or an official source before acting;
        - name the sources it returns;
        - not turn it into a Zakat amount or a deduction in the user's own figures.
        Write the query in English.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: [ "query" ],
      properties: {
        query: { type: "string", description: "The Zakat question, in English" },
        madhhab: { type: "string", enum: Zakat::MADHHABS, description: "Only when the user asks about a school other than their own" }
      }
    )
  end

  def call(params = {})
    return { error: "web_search_not_configured", message: "Web search is not set up. Tell the user to ask a scholar." } unless Zakat::WebSearch.configured?

    madhhab = params["madhhab"].presence_in(Zakat::MADHHABS) || user.zakat_settings.madhhab
    result = Zakat::WebSearch.new(madhhab: madhhab).call(params["query"].to_s)

    {
      source: "web",
      madhhab: madhhab,
      answer: result.answer,
      sources: result.sources,
      verify_notice: "From the web, not from the rulebook. Not a fatwa. The user must verify with a qualified scholar or an official source."
    }.compact
  rescue Zakat::WebSearch::Error => e
    DebugLogEntry.capture(
      category: "zakat",
      level: "warn",
      message: "Zakat web search failed: #{e.message}",
      source: self.class.name,
      provider_key: "gemini",
      user: user,
      metadata: { model: Zakat::WebSearch.model }
    )
    { error: "web_search_failed", message: "#{e.message}. Tell the user to ask a scholar." }
  end
end
