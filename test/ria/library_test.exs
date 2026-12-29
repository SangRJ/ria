defmodule Ria.LibraryTest do
  use ExUnit.Case, async: true

  alias Ria.Article
  alias Ria.Library
  alias Ria.Search
  alias Ria.TestBareHost
  alias Ria.TestHost
  alias Ria.TestPack

  defp written(fields) do
    struct!(
      Article,
      Keyword.merge(
        [kind: :concept, title: "Written", summary: "Written here.", body: "WRITTEN-BODY"],
        fields
      )
    )
  end

  defp top(library, query) do
    case Search.search(Library.index(library), query) do
      [{id, _score} | _rest] -> id
      [] -> nil
    end
  end

  test "with nothing written, the pack as it is, and its own index" do
    library = Library.new(TestPack, [])

    assert Library.articles(library) == TestPack.articles()
    assert Library.index(library) == TestPack.index()
    assert Library.origin(library, "stock.write-off") == :built_in
    assert Library.article(library, "stock.write-off") == TestPack.article("stock.write-off")
    assert Library.article(library, "nope") == nil
    assert Library.origin(library, "nope") == nil
  end

  test "a written article joins the pack, and is searched" do
    article =
      written(
        id: "custom.pallets",
        title: "Return a pallet",
        keywords: ["pallet deposit"],
        questions: ["How do I return a pallet?"]
      )

    library = Library.new(TestPack, [article])

    assert Library.origin(library, "custom.pallets") == :written
    assert Library.article(library, "custom.pallets") == article
    assert top(library, "return a pallet deposit") == "custom.pallets"

    ids = library |> Library.articles() |> Enum.map(& &1.id)
    assert ids == Enum.sort(ids)
    assert length(ids) == length(TestPack.articles()) + 1
  end

  test "a written copy of a built-in article replaces it; the original is unchanged" do
    original = TestPack.article("stock.write-off")
    edited = %{original | body: "EDITED-STEPS", source: nil}
    library = Library.new(TestPack, [edited])

    assert Library.origin(library, "stock.write-off") == :edited
    assert Library.article(library, "stock.write-off").body == "EDITED-STEPS"
    assert Enum.count(Library.articles(library), &(&1.id == "stock.write-off")) == 1
    assert TestPack.article("stock.write-off").body =~ "WRITE-OFF-STEPS"
  end

  test "a draft is listed but never searched or live" do
    draft =
      written(
        id: "custom.pallets",
        title: "Return a pallet",
        keywords: ["pallet deposit"],
        draft: true
      )

    library = Library.new(TestPack, [draft])

    assert draft in Library.articles(library)
    refute draft in Library.live(library)
    assert top(library, "return a pallet deposit") != "custom.pallets"
  end

  test "a draft copy of a built-in article takes it out of answers until published" do
    draft = %{TestPack.article("stock.count") | draft: true, source: nil}
    library = Library.new(TestPack, [draft])

    refute Enum.any?(Library.live(library), &(&1.id == "stock.count"))

    refute library
           |> Library.index()
           |> Search.search("stock count")
           |> Enum.any?(fn {id, _score} -> id == "stock.count" end)
  end

  test "load/2 asks the host for the person's written articles" do
    article = written(id: "custom.mine")
    library = Library.load(TestHost, TestHost.principal(%{test: self(), articles: [article]}))
    assert Library.origin(library, "custom.mine") == :written

    bare = Library.load(TestBareHost, TestHost.principal(%{test: self(), articles: [article]}))
    assert Library.article(bare, "custom.mine") == nil
  end
end
