defmodule Ria.SearchTest do
  use ExUnit.Case, async: true

  alias Ria.Article
  alias Ria.Search

  doctest Ria.Search

  defp article(id, fields) do
    struct!(
      Article,
      Keyword.merge(
        [id: id, kind: :concept, title: "Title", summary: "Summary", body: "Body"],
        fields
      )
    )
  end

  defp ids(results), do: Enum.map(results, &elem(&1, 0))

  setup do
    articles = [
      article("write-off",
        title: "Write off stock",
        summary: "Remove damaged or lost stock.",
        keywords: ["write off", "damaged stock", "shrinkage"],
        questions: ["How do I write off damaged stock?"],
        body: "Open Adjustments and choose Stock Write-Off."
      ),
      article("transfer",
        title: "Send stock to another warehouse",
        summary: "Move stock between warehouses with a transfer.",
        keywords: ["transfer", "move stock"],
        questions: ["How do I move stock to another branch?"],
        body: "Damaged items can't be transferred."
      ),
      article("counts",
        title: "Count stock",
        summary: "Start a stock count and enter what you counted.",
        keywords: ["stock take", "cycle count"],
        questions: ["How do I do a stock take?"],
        body: "Counting a warehouse takes a while."
      )
    ]

    %{index: Search.index(articles)}
  end

  describe "search/3" do
    test "finds an article by its keywords and questions", %{index: index} do
      assert ["write-off" | _] = index |> Search.search("write off damaged cement") |> ids()
      assert ["transfer" | _] = index |> Search.search("move goods to the Ndola branch") |> ids()
      assert ["counts" | _] = index |> Search.search("when is the next stock take?") |> ids()
    end

    test "matches other forms of a word", %{index: index} do
      assert ["counts" | _] = index |> Search.search("counted items") |> ids()
      assert ["transfer" | _] = index |> Search.search("transferring") |> ids()
    end

    test "a word in the questions or keywords outranks the same word in a body", %{index: index} do
      # "damaged" is in write-off's keywords and question, but only in
      # transfer's body.
      assert ["write-off", "transfer"] = index |> Search.search("damaged") |> ids()
    end

    test "leaves out articles that share no word with the query", %{index: index} do
      assert Search.search(index, "payroll tax") == []
      assert Search.search(index, "how do I") == []
    end

    test "orders equal scores by id and honours :limit" do
      index = Search.index([article("b", title: "Bins"), article("a", title: "Bins")])

      assert ["a", "b"] = index |> Search.search("bins") |> ids()
      assert ["a"] = index |> Search.search("bins", limit: 1) |> ids()
    end

    test "a question asking what something is lifts concept articles by half" do
      index =
        Search.index([
          article("nrv.review", kind: :task, title: "Start an NRV review", keywords: ["NRV"]),
          article("nrv", kind: :concept, title: "Net realisable value", keywords: ["NRV"])
        ])

      plain = index |> Search.search("NRV") |> Map.new()

      for query <- [
            "What is NRV?",
            "what's NRV",
            "Explain NRV",
            "NRV meaning",
            "What does NRV mean?"
          ] do
        asked = index |> Search.search(query) |> Map.new()

        assert asked["nrv"] == plain["nrv"] * 1.5, query
        assert asked["nrv.review"] == plain["nrv.review"], query
      end

      assert index |> Search.search("How do I start an NRV review?") |> Map.new() ==
               index |> Search.search("start NRV review") |> Map.new()

      # Asking what a place holds is not asking what something is.
      for query <- ["What is in NRV?", "what is on NRV", "What are at NRV", "What's in NRV?"] do
        assert index |> Search.search(query) |> Map.new() == plain, query
      end
    end

    test "works on an empty index" do
      assert Search.search(Search.index([]), "anything") == []
    end
  end

  describe "on_topic?/4" do
    test "a question sharing words with the articles is on topic", %{index: index} do
      query = "Can I write off cement?"
      assert Search.on_topic?(index, query, Search.search(index, query))
    end

    test "a question with no link to the system is not", %{index: index} do
      for query <- ["What's the weather in Lusaka?", "Tell me a joke", "Who won the cup final?"] do
        refute Search.on_topic?(index, query, Search.search(index, query)), query
      end
    end

    test "a word only in a body doesn't count as the system's, unless it scores enough",
         %{index: index} do
      # "Adjustments" is only in write-off's body.
      query = "adjustments"
      results = Search.search(index, query)
      assert ["write-off"] = ids(results)

      refute Search.on_topic?(index, query, results, min_score: 100.0)
      assert Search.on_topic?(index, query, results, min_score: 0.1)
    end

    test "extra vocabulary, such as page names, counts", %{index: index} do
      refute Search.on_topic?(index, "trial balance", [])
      assert Search.on_topic?(index, "trial balance", [], vocabulary: ["Trial Balance"])
    end
  end

  describe "tokens/1" do
    test "drops punctuation and common words, keeps numbers and accents" do
      assert Search.tokens("What is account 1205? (NRV allowance)") ==
               ["account", "1205", "nrv", "allowance"] |> Enum.map(&Search.stem/1)

      assert Search.tokens("Café") == ["café"]
    end

    test "drops the single letters contractions leave, but not digits" do
      assert Search.tokens("What's on line 2? I can't see it") ==
               Enum.map(~w(line 2 see), &Search.stem/1)
    end

    test "reads initials with dots as one word, as the assistant's own name is written" do
      assert Search.tokens("What is R.I.A?") == ["ria"]
      assert Search.tokens("Ask R.I.A's settings") == Search.tokens("Ask RIA settings")

      assert Search.tokens("Shipped to the U.S.A. last week") ==
               Search.tokens("Shipped to the USA last week")
    end

    test "leaves dots between longer words, numbers and versions alone" do
      assert Search.tokens("example.com") == Enum.map(~w(example com), &Search.stem/1)
      assert Search.tokens("version 1.2.3") == ["version", "1", "2", "3"]
      assert Search.tokens("a.b") == []
    end

    test "reads C#, F# and C++ as names, not a letter to drop" do
      assert Search.tokens("Can I use R.I.A from C#?") == ["use", "ria", "csharp"]
      assert Search.tokens("F#, C++") == ["fsharp", "cplusplus"]
      assert Search.tokens("c# C#") == ["csharp", "csharp"]
    end

    test "leaves the signs alone inside other words" do
      assert Search.tokens("abc# c#d c+ c+++") == ["abc"]
    end
  end

  describe "stem/1" do
    test "keeps short words and words that only look plural" do
      assert Enum.map(~w(bin use status process analysis), &Search.stem/1) ==
               ~w(bin use status process analysis)
    end

    test "keeps a double letter that belongs to the word" do
      assert Enum.map(~w(called missed), &Search.stem/1) == ~w(call miss)
    end
  end
end
