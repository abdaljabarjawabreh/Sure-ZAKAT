# Nearest-chunk search over the indexed KB: embeds the query for the user (Ai::Embeddings, which
# applies their AI consent) and orders vector_store_chunks by cosine distance.
class Zakat::Kb::Searcher
  def initialize(user:)
    @user = user
  end

  # [[chunk_id, score], ...] best first.
  def search(query, limit)
    vector = Ai::Embeddings.query(query, family: @user.family, user: @user)
    literal = "[#{vector.join(',')}]"
    rows = ActiveRecord::Base.connection.exec_query(
      <<~SQL,
        SELECT filename, 1 - (embedding <=> $1::vector) AS score
        FROM vector_store_chunks
        WHERE store_id = $2
        ORDER BY embedding <=> $1::vector
        LIMIT $3
      SQL
      "Zakat::Kb Search",
      [
        ActiveRecord::Relation::QueryAttribute.new("embedding", literal, ActiveRecord::Type::String.new),
        ActiveRecord::Relation::QueryAttribute.new("store_id", Zakat::Kb::STORE_ID, ActiveModel::Type::Value.new),
        ActiveRecord::Relation::QueryAttribute.new("limit", limit, ActiveModel::Type::Value.new)
      ]
    )
    rows.map { |r| [ r["filename"], r["score"].to_f ] }
  end
end
