defmodule Ria.SuggestionsTest do
  use ExUnit.Case, async: true

  alias Ria.TestHost

  defp scope(fields), do: Map.merge(%{test: self()}, Map.new(fields))

  test "offers the first question of each article about the page the user may act on" do
    assert Ria.suggest(TestHost, scope(permissions: ["stock.create"]), "/stock/adjustments") == [
             "How do I send stock to another branch?",
             "How do I write off damaged stock?"
           ]

    assert Ria.suggest(
             TestHost,
             scope(permissions: ["stock.create", "stock.approve"]),
             "/stock/adjustments",
             count: 2
           ) == ["How do I approve an adjustment?", "How do I send stock to another branch?"]
  end

  test "offers nothing the user may not do, or may do only in another branch" do
    assert Ria.suggest(TestHost, scope(permissions: []), "/stock/adjustments") == []

    elsewhere = scope(elsewhere: %{"stock.create" => ["Ndola"]})
    assert Ria.suggest(TestHost, elsewhere, "/stock/adjustments") == []

    no_ledger = scope(permissions: ["ledger.create"], modules: ["stock"])
    assert Ria.suggest(TestHost, no_ledger, "/ledger/journals") == []

    assert Ria.suggest(TestHost, scope(permissions: ["ledger.create"]), "/ledger/journals") ==
             ["How do I post a journal?"]
  end

  test "offers only articles for the user's audience" do
    assert Ria.suggest(TestHost, scope([]), "/platform/tenants") == []

    assert Ria.suggest(TestHost, scope(audience: :platform), "/platform/tenants") ==
             ["How do I write off damaged stock?"]
  end

  test "offers nothing on a page without articles, or when the page isn't known" do
    assert Ria.suggest(TestHost, scope(permissions: ["stock.create"]), "/nowhere") == []
    assert Ria.suggest(TestHost, scope(permissions: ["stock.create"]), nil) == []
  end

  test "offers articles written in the drawer, but never a draft" do
    written = %Ria.Article{
      id: "custom.pallets",
      kind: :task,
      title: "Return a pallet",
      summary: "S",
      page: "/stock/adjustments",
      questions: ["How do I return a pallet?"],
      body: "B"
    }

    assert "How do I return a pallet?" in Ria.suggest(
             TestHost,
             scope(articles: [written]),
             "/stock/adjustments",
             count: 5
           )

    refute "How do I return a pallet?" in Ria.suggest(
             TestHost,
             scope(articles: [%{written | draft: true}]),
             "/stock/adjustments",
             count: 5
           )
  end
end
