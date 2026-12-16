require "test_helper"

class Zakat::Kb::RetrieverTest < ActiveSupport::TestCase
  setup { Zakat::Kb::Indexer.stubs(:indexed?).returns(false) }

  test "keyword mode always starts with the mandatory reading rules" do
    result = Zakat::Kb::Retriever.new(madhhab: "hanafi").call("nisab of gold and silver")

    assert_equal :keyword, result.mode
    always = Zakat::Kb.chunks.select(&:always_include?).map(&:id)
    assert_equal always, result.excerpts.first(always.size).map(&:id)
    assert_operator result.excerpts.size, :>, always.size
  end

  test "never returns an excerpt that belongs to another school" do
    Zakat::MADHHABS.each do |school|
      result = Zakat::Kb::Retriever.new(madhhab: school).call("debts reduce zakatable wealth", limit: 10)

      result.excerpts.reject { |e| Zakat::Kb.find(e.id).always_include? }.each { |e| assert Zakat::Kb.find(e.id).for_madhhab?(school), "#{e.id} leaked into #{school}" }
    end
  end

  test "an excerpt with an open question is flagged for a scholar" do
    flagged = Zakat::Kb.chunks.find(&:open_question?)
    result = Zakat::Kb::Retriever.new(madhhab: flagged.madhhabs.first).call(flagged.section_title, limit: 10)

    assert result.excerpts.find { |e| e.id == flagged.id }&.needs_scholar
  end

  test "falls back to keywords when the embedding provider fails" do
    Zakat::Kb::Indexer.stubs(:indexed?).returns(true)
    Zakat::Kb::Searcher.any_instance.stubs(:search).raises(VectorStore::Error, "boom")

    assert_equal :keyword, Zakat::Kb::Retriever.new(madhhab: "maliki", user: users(:family_admin)).call("hawl one year").mode
  end

  test "uses semantic results when the KB is indexed" do
    Zakat::Kb::Indexer.stubs(:indexed?).returns(true)
    target = Zakat::Kb.chunks.reject(&:always_include?).find { |c| c.for_madhhab?("shafii") }
    Zakat::Kb::Searcher.any_instance.stubs(:search).returns([ [ target.id, 0.9 ] ])

    result = Zakat::Kb::Retriever.new(madhhab: "shafii", user: users(:family_admin)).call("anything", limit: 3)

    assert_equal :semantic, result.mode
    assert_includes result.excerpts.map(&:id), target.id
  end

  test "a user who turned AI off is searched by keywords and the question never leaves Sure" do
    use_ai_routes
    user = users(:family_admin)
    user.update!(ai_enabled: false)
    Zakat::Kb::Indexer.stubs(:indexed?).returns(true)
    Ai::Embeddings.expects(:embed).never

    assert_equal :keyword, Zakat::Kb::Retriever.new(madhhab: "hanafi", user: user).call("nisab of gold").mode
  end

  test "without a user it searches by keywords" do
    Zakat::Kb::Indexer.stubs(:indexed?).returns(true)
    Zakat::Kb::Searcher.expects(:new).never

    assert_equal :keyword, Zakat::Kb::Retriever.new(madhhab: "hanafi").call("nisab of gold").mode
  end

  test "an empty query returns only the mandatory chunks" do
    result = Zakat::Kb::Retriever.new(madhhab: "hanbali").call("  ")

    assert_equal Zakat::Kb.chunks.select(&:always_include?).map(&:id), result.excerpts.map(&:id)
  end
end
