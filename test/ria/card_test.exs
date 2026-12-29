defmodule Ria.CardTest do
  use ExUnit.Case, async: true

  alias Ria.Article
  alias Ria.Card
  alias Ria.Page

  @article %Article{
    id: "stock.write-off",
    kind: :task,
    title: "Write off stock",
    summary: "Remove damaged stock.",
    page: "/stock/adjustments",
    body: "Steps."
  }

  @pages [
    %Page{path: "/stock/adjustments", label: "Adjustments"},
    %Page{path: "/counts/:id", label: "Count"}
  ]

  test "carries the steps and a link when the user may act" do
    assert Card.new(@article, :ok, @pages) == %Card{
             id: "stock.write-off",
             kind: :task,
             title: "Write off stock",
             summary: "Remove damaged stock.",
             body: "Steps.",
             href: "/stock/adjustments",
             page_label: "Adjustments",
             access: :ok
           }
  end

  test "keeps the steps when the user may act in another branch" do
    assert %Card{body: "Steps.", access: {:switch_branch, ["Ndola"]}} =
             Card.new(@article, {:switch_branch, ["Ndola"]}, @pages)
  end

  test "drops the steps when the user may not act, but still links a page they can open" do
    denied = {:denied, {:missing, ["Stock: approve"], ["Manager"]}}

    assert %Card{body: nil, href: "/stock/adjustments", access: :denied} =
             Card.new(@article, denied, @pages)

    assert %Card{access: :denied} =
             Card.new(@article, {:denied, {:module_disabled, "Stock"}}, @pages)
  end

  test "has no link to a page the user can't open, a route with parameters, or no page" do
    assert %Card{href: nil, page_label: nil} = Card.new(@article, :ok, [])

    assert %Card{href: nil, page_label: nil} =
             Card.new(%{@article | page: "/counts/:id"}, :ok, @pages)

    assert %Card{href: nil, page_label: nil} =
             Card.new(%{@article | kind: :concept, page: nil}, :ok, @pages)
  end
end
