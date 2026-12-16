class Assistant::Function::SearchZakatRules < Assistant::Function
  class << self
    def name
      "search_zakat_rules"
    end

    def description
      <<~INSTRUCTIONS
        Search the Zakat rulebook for the user's madhhab. Use it for any "how does Zakat work" question:
        nisab, hawl, debts, jewelry, salary, livestock, crops, recipients, Zakat al-Fitr and so on.
        For the user's own numbers use get_zakat_summary instead.

        Write the query in English. The rulebook is in English.

        Rules for the answer:
        - Take numbers, thresholds and formulas only from the excerpts. Never from memory.
        - Answer for the user's madhhab only. Do not mix schools.
        - If an excerpt has needs_scholar true, say a qualified scholar must decide, and do not give one firm number.
        - If nothing relevant comes back, say the rulebook does not cover it, then call search_zakat_web.
        - This is not a fatwa.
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
        madhhab: {
          type: "string",
          enum: Zakat::MADHHABS,
          description: "Only when the user asks about a school other than their own"
        },
        max_results: { type: "integer", description: "Excerpts to return (default 6, max 10)" }
      }
    )
  end

  def call(params = {})
    madhhab = params["madhhab"].presence_in(Zakat::MADHHABS) || user.zakat_settings.madhhab
    limit = (params["max_results"] || 6).to_i.clamp(1, 10)
    result = Zakat::Kb::Retriever.new(madhhab: madhhab, user: user).call(params["query"], limit: limit)

    {
      madhhab: madhhab,
      note: madhhab ? nil : "The user has not chosen a madhhab. Give each school separately and do not blend them.",
      search_mode: result.mode,
      excerpts: result.excerpts.map { |e| { id: e.id, section: e.section, needs_scholar: e.needs_scholar, text: e.text } },
      disclaimer: "Not a fatwa and not reviewed by a scholar."
    }.compact
  end
end
