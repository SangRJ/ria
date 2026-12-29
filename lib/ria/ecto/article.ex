if Code.ensure_loaded?(Ecto) do
  defmodule Ria.Ecto.Article do
    @moduledoc """
    Keeping the help articles written in the drawer (`Ria.Article`) in the
    host's database, for `c:Ria.Host.articles/1`, `c:Ria.Host.put_article/2`
    and `c:Ria.Host.delete_article/2`. Compiled only when the host has
    `ecto`.

    The host owns the schema and the table, with its own primary key and
    owner column; Ria's `:article_id` is the article's own id, unique within
    a company:

        defmodule App.Ria.Article do
          use Ecto.Schema
          import Ria.Ecto.Article, only: [article_fields: 0]

          @primary_key {:id, :binary_id, autogenerate: true}

          schema "ria_articles" do
            field :tenant_id, :binary_id
            article_fields()
            timestamps(type: :utc_datetime_usec)
          end
        end

    Then, in the host's context:

        # c:Ria.Host.articles/1
        App.Ria.Article
        |> where(tenant_id: ^tenant_id)
        |> Repo.all()
        |> Enum.map(&Ria.Ecto.Article.to_article/1)

        # c:Ria.Host.put_article/2: new, or replacing the one with its id
        (App.Ria.Article
         |> where(tenant_id: ^tenant_id)
         |> Ria.Ecto.Article.by_id(article.id)
         |> Repo.one() || %App.Ria.Article{tenant_id: tenant_id})
        |> Ria.Ecto.Article.changeset(article)
        |> unique_constraint([:tenant_id, :article_id])
        |> Repo.insert_or_update()

        # c:Ria.Host.delete_article/2
        App.Ria.Article
        |> where(tenant_id: ^tenant_id)
        |> Ria.Ecto.Article.by_id(id)
        |> Repo.delete_all()

    The table comes from `Ria.Ecto.Migration` (`for: :articles`), with a
    unique index the host adds on its owner column and `:article_id`.
    Nothing here touches a Repo.
    """

    import Ecto.Changeset
    import Ecto.Query, only: [where: 3]

    @fields [
      :article_id,
      :kind,
      :title,
      :summary,
      :page,
      :module,
      :body,
      :requires,
      :audience,
      :keywords,
      :questions,
      :related,
      :draft
    ]

    @doc """
    Ria's fields, for inside the host's `schema` block: `:article_id` and
    the rest of `Ria.Article`'s fields but `:source`, which only a compiled
    article has.
    """
    defmacro article_fields do
      kinds = Ria.Article.kinds()
      audiences = Ria.Article.audiences()

      quote do
        field(:article_id, :string)
        field(:kind, Ecto.Enum, values: unquote(kinds))
        field(:title, :string)
        field(:summary, :string)
        field(:page, :string)
        field(:module, :string)
        field(:body, :string)
        field(:requires, {:array, :string}, default: [])
        field(:audience, Ecto.Enum, values: unquote(audiences), default: :tenant)
        field(:keywords, {:array, :string}, default: [])
        field(:questions, {:array, :string}, default: [])
        field(:related, {:array, :string}, default: [])
        field(:draft, :boolean, default: false)
      end
    end

    @doc """
    A changeset keeping `article` in `row`, new or the one with its id.
    `Ria.Admin` checks an article (`Ria.Article.cast/1`) before the host
    gets it; this needs only what a row can't do without.
    """
    @spec changeset(Ecto.Schema.t(), Ria.Article.t()) :: Ecto.Changeset.t()
    def changeset(row, %Ria.Article{} = article) do
      attrs =
        article
        |> Map.from_struct()
        |> Map.put(:article_id, article.id)
        |> Map.take(@fields)

      row
      |> cast(attrs, @fields)
      |> validate_required([:article_id, :kind, :title])
      |> check_constraint(:kind, name: "#{row.__meta__.source}_values_in_range")
    end

    @doc "The article `row` keeps."
    @spec to_article(Ecto.Schema.t()) :: Ria.Article.t()
    def to_article(row) do
      %Ria.Article{
        id: row.article_id,
        kind: row.kind,
        title: row.title,
        summary: row.summary,
        page: row.page,
        module: row.module,
        body: row.body || "",
        requires: row.requires || [],
        audience: row.audience || :tenant,
        keywords: row.keywords || [],
        questions: row.questions || [],
        related: row.related || [],
        draft: row.draft || false
      }
    end

    @doc "The rows in `queryable` keeping the article with `id`."
    @spec by_id(Ecto.Queryable.t(), String.t()) :: Ecto.Query.t()
    def by_id(queryable, id) when is_binary(id), do: where(queryable, [a], a.article_id == ^id)
  end
end
