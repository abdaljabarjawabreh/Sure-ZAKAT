# Embeds every KB chunk and stores it in vector_store_chunks under STORE_ID, with the
# chunk's metadata, so Zakat::Kb::Retriever can search it by meaning. Safe to run again:
# it replaces the whole store. Run with `bin/rails zakat:index_kb FAMILY_ID=...`: the chunks are
# embedded on that family's `embed` route, which must use the same model as its users' searches.
class Zakat::Kb::Indexer
  def self.call(family:) = new(family).call

  def initialize(family)
    @family = family
  end

  # Chunks are indexed once (see indexed?); the Retriever falls back to keyword search until then.
  def self.indexed?
    return false unless ActiveRecord::Base.connection.table_exists?(VectorStore::Pgvector::TABLE_NAME)

    ActiveRecord::Base.connection.select_value(
      "SELECT COUNT(*) FROM vector_store_chunks WHERE store_id = #{ActiveRecord::Base.connection.quote(Zakat::Kb::STORE_ID)}"
    ).to_i >= Zakat::Kb.chunks.size
  rescue ActiveRecord::ActiveRecordError
    false
  end

  def call
    VectorStore::Pgvector.new.send(:ensure_schema!)
    vectors = Ai::Embeddings.index(Zakat::Kb.chunks.map(&:embedding_text), family: @family)
    check_dimensions!(vectors)

    file_id = "zakat-kb-#{Zakat::Kb.version}"
    now = Time.current
    conn = ActiveRecord::Base.connection

    conn.transaction do
      conn.exec_delete("DELETE FROM vector_store_chunks WHERE store_id = $1", "Zakat::Kb Reset", [ bind("store_id", Zakat::Kb::STORE_ID) ])

      Zakat::Kb.chunks.each_with_index do |chunk, i|
        conn.exec_insert(
          <<~SQL,
            INSERT INTO vector_store_chunks
              (id, store_id, file_id, filename, chunk_index, content, embedding, metadata, created_at, updated_at)
            VALUES ($1, $2, $3, $4, $5, $6, $7, $8::jsonb, $9, $10)
          SQL
          "Zakat::Kb Insert",
          [
            bind("id", SecureRandom.uuid), bind("store_id", Zakat::Kb::STORE_ID), bind("file_id", file_id),
            bind("filename", chunk.id), bind("chunk_index", i), bind("content", chunk.embedding_text),
            bind("embedding", "[#{vectors[i].join(',')}]", ActiveRecord::Type::String.new),
            bind("metadata", { chunk_id: chunk.id, section_id: chunk.section_id }.to_json, ActiveRecord::Type::String.new),
            bind("created_at", now), bind("updated_at", now)
          ]
        )
      end
    end

    Zakat::Kb.chunks.size
  end

  private

    # The table's vector column is fixed at creation, so a model with another size must fail loudly.
    def check_dimensions!(vectors)
      got = vectors.map(&:size).uniq
      raise VectorStore::Error, "Embedding model returned #{got.join('/')} dimensions for different chunks" if got.size != 1

      declared = ActiveRecord::Base.connection.select_value(<<~SQL).to_i
        SELECT atttypmod FROM pg_attribute
        WHERE attrelid = 'vector_store_chunks'::regclass AND attname = 'embedding'
      SQL
      return if declared <= 0 || declared == got.first

      raise VectorStore::Error,
            "Embedding model returns #{got.first} dimensions but vector_store_chunks.embedding is vector(#{declared}). " \
            "Set EMBEDDING_DIMENSIONS=#{got.first} and recreate the table, or pick a model with #{declared} dimensions."
    end

    def bind(name, value, type = ActiveModel::Type::Value.new)
      ActiveRecord::Relation::QueryAttribute.new(name, value, type)
    end
end
