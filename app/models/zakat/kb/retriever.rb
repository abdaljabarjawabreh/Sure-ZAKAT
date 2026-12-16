# Finds the KB excerpts that answer a Zakat question, for one madhhab, following the KB's
# retrieval_policy. Searches by meaning when the KB is indexed and the user's embedding route
# answers. Searching by meaning sends the question to an embedding model, so it runs through
# Ai::Embeddings, which applies the user's AI consent; without a user, or when the route is
# unavailable or fails, it searches by keywords, which never leave Sure.
class Zakat::Kb::Retriever
  Result = Data.define(:mode, :madhhab, :excerpts)
  Excerpt = Data.define(:id, :section, :text, :needs_scholar, :score)

  POOL = 40
  STOPWORDS = %w[a an and are as at be by do does for from how i if in is it my of on or the to what when which with
                 would should can zakat].freeze

  def initialize(madhhab:, user: nil)
    @madhhab = madhhab.presence&.to_s
    @user = user
  end

  def call(query, limit: 6)
    ranked, mode = rank(query.to_s)
    allowed = ranked.select { |chunk, _| chunk.doc_type == "rule" && chunk.for_madhhab?(@madhhab) }
    top = allowed.first(limit)
    always = Zakat::Kb.chunks.select(&:always_include?).reject { |c| top.any? { |t, _| t.id == c.id } }

    excerpts = always.map { |c| excerpt(c, nil) } + top.map { |c, score| excerpt(c, score) }
    Result.new(mode:, madhhab: @madhhab, excerpts:)
  end

  private

    def rank(query)
      return [ [], :keyword ] if query.blank?

      semantic(query).then { |r| r ? [ r, :semantic ] : [ keyword(query), :keyword ] }
    end

    # nil without a user, when the KB is not indexed, or when the embedding call is refused or fails.
    def semantic(query)
      return nil unless @user && Zakat::Kb::Indexer.indexed?

      searcher = Zakat::Kb::Searcher.new(user: @user)
      searcher.search(query, POOL).filter_map { |id, score| (c = Zakat::Kb.find(id)) && [ c, score ] }
    rescue Ai::Error::Base, VectorStore::Error, Faraday::Error => e
      Rails.logger.warn("[Zakat::Kb] semantic search failed, using keywords: #{e.class}: #{e.message.to_s.truncate(200)}")
      nil
    end

    def keyword(query)
      terms = tokens(query)
      return [] if terms.empty?

      Zakat::Kb.chunks.filter_map do |chunk|
        body = token_counts(chunk.text)
        title = token_counts(chunk.section_title)
        score = terms.sum { |t| ((body[t] || 0).clamp(0, 3) + (title[t] || 0) * 6) * idf(t) }
        [ chunk, score ] if score.positive?
      end.sort_by { |_, s| -s }
    end

    def excerpt(chunk, score)
      Excerpt.new(id: chunk.id, section: chunk.section_title, text: chunk.text,
                  needs_scholar: chunk.open_question?, score: score&.round(4))
    end

    def tokens(text)
      text.downcase.scan(/[[:alnum:]]+/).map { |t| stem(t) }.reject { |t| t.length < 2 || STOPWORDS.include?(t) }.uniq
    end

    def stem(token)
      token.length > 4 ? token.sub(/(ing|ed|es|s)\z/, "") : token
    end

    def token_counts(text)
      text.downcase.scan(/[[:alnum:]]+/).map { |t| stem(t) }.tally
    end

    def idf(term)
      self.class.document_frequency[term].then { |df| Math.log((Zakat::Kb.chunks.size + 1.0) / ((df || 0) + 1)) + 1 }
    end

    def self.document_frequency
      @document_frequency ||= Zakat::Kb.chunks.each_with_object(Hash.new(0)) do |chunk, df|
        chunk.text.downcase.scan(/[[:alnum:]]+/).map { |t| new(madhhab: nil).send(:stem, t) }.uniq.each { |t| df[t] += 1 }
      end
    end
end
