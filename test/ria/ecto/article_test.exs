defmodule Ria.Ecto.ArticleTest do
  use ExUnit.Case, async: true

  alias Ria.Article
  alias Ria.Ecto.Article, as: Stored
  alias Ria.TestArticleRow

  @article %Article{
    id: "stock.returns",
    kind: :task,
    title: "Return stock to a supplier",
    summary: "Send damaged stock back and get a credit note.",
    page: "/stock/returns",
    module: "stock",
    body: "1. Open **Stock > Returns**.\n2. Click **New return**.",
    requires: ["stock.return"],
    keywords: ["return", "credit note"],
    questions: ["How do I return stock?"],
    related: ["stock.write-off"],
    draft: true
  }

  test "article_fields/0 gives the host's schema Ria's fields, beside its own" do
    fields = TestArticleRow.__schema__(:fields)

    for field <- [:article_id, :kind, :title, :body, :questions, :audience, :draft] do
      assert field in fields
    end

    assert :tenant_id in fields
    refute :source in fields
    assert Ecto.Enum.values(TestArticleRow, :kind) == Article.kinds()
    assert Ecto.Enum.values(TestArticleRow, :audience) == Article.audiences()
  end

  describe "changeset/2 and to_article/1" do
    test "keep an article, with its own id beside the host's" do
      changeset = Stored.changeset(%TestArticleRow{tenant_id: "t-1"}, @article)

      assert changeset.valid?
      row = Ecto.Changeset.apply_changes(changeset)

      assert %TestArticleRow{tenant_id: "t-1", article_id: "stock.returns", draft: true} = row
      assert Stored.to_article(row) == @article
    end

    test "replace a saved one, changing only what changed" do
      saved = %TestArticleRow{} |> Stored.changeset(@article) |> Ecto.Changeset.apply_changes()

      changeset = Stored.changeset(saved, %{@article | draft: false, title: "Return stock"})

      assert changeset.changes == %{draft: false, title: "Return stock"}
    end

    test "keep a platform article, and an empty body" do
      article = %{@article | audience: :platform, body: ""}
      row = %TestArticleRow{} |> Stored.changeset(article) |> Ecto.Changeset.apply_changes()

      assert %Article{audience: :platform, body: ""} = Stored.to_article(row)
    end

    test "need an id, a kind and a title, and name the table's check" do
      refute Stored.changeset(%TestArticleRow{}, %{@article | id: nil}).valid?
      refute Stored.changeset(%TestArticleRow{}, %{@article | kind: nil}).valid?
      refute Stored.changeset(%TestArticleRow{}, %{@article | title: ""}).valid?

      assert [%{constraint: "ria_articles_values_in_range"}] =
               Stored.changeset(%TestArticleRow{}, @article).constraints
    end
  end

  test "by_id/2 finds the rows keeping an article" do
    query = Stored.by_id(TestArticleRow, "stock.returns")
    assert inspect(query) =~ ~s(t0.article_id == ^"stock.returns")
  end
end
