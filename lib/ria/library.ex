defmodule Ria.Library do
  @moduledoc """
  The help articles Ria answers one person from: the host's compiled pack
  (`c:Ria.Host.knowledge/0`) and the articles written in the drawer, which
  the host keeps (`c:Ria.Host.articles/1`).

  A written article with the id of a compiled one replaces it: that is how
  the people who look after the help correct a built-in article without a
  release, and removing the written copy brings the original back.

  Drafts are listed, for the people who look after the articles, but never
  searched, suggested or shown.

  With nothing written, the pack's own index is used as it is. Otherwise the
  index is built again for each question: a few milliseconds for a few
  hundred articles, small beside a model call.
  """

  alias Ria.Article
  alias Ria.Search

  defstruct articles: [], by_id: %{}, origins: %{}, index: nil

  @typedoc """
  Where an article comes from:

    * `:built_in`: the host's compiled pack;
    * `:written`: written in the drawer;
    * `:edited`: a built-in article replaced by a written copy.
  """
  @type origin :: :built_in | :written | :edited

  @type t :: %__MODULE__{
          articles: [Article.t()],
          by_id: %{String.t() => Article.t()},
          origins: %{String.t() => origin()},
          index: Search.t()
        }

  @doc "The library for the person behind `principal`, on `host`."
  @spec load(module(), Ria.Principal.t()) :: t()
  def load(host, principal), do: new(host.knowledge(), Ria.Host.written_articles(host, principal))

  @doc """
  The library of `pack` (a module that uses `Ria.Knowledge`) and the
  `written` articles.
  """
  @spec new(module(), [Article.t()]) :: t()
  def new(pack, written) when is_atom(pack) and is_list(written) do
    built_in = pack.articles()
    built_in_ids = MapSet.new(built_in, & &1.id)
    written = Enum.uniq_by(written, & &1.id)
    written_ids = MapSet.new(written, & &1.id)

    articles =
      built_in
      |> Enum.reject(&MapSet.member?(written_ids, &1.id))
      |> Enum.concat(written)
      |> Enum.sort_by(& &1.id)

    origins =
      Map.new(articles, fn %Article{id: id} ->
        cond do
          not MapSet.member?(written_ids, id) -> {id, :built_in}
          MapSet.member?(built_in_ids, id) -> {id, :edited}
          true -> {id, :written}
        end
      end)

    index =
      if written == [],
        do: pack.index(),
        else: articles |> Enum.reject(& &1.draft) |> Search.index()

    %__MODULE__{
      articles: articles,
      by_id: Map.new(articles, &{&1.id, &1}),
      origins: origins,
      index: index
    }
  end

  @doc "Every article, drafts included, sorted by id."
  @spec articles(t()) :: [Article.t()]
  def articles(%__MODULE__{articles: articles}), do: articles

  @doc "The articles Ria may search, suggest and show: every one but the drafts."
  @spec live(t()) :: [Article.t()]
  def live(%__MODULE__{articles: articles}), do: Enum.reject(articles, & &1.draft)

  @doc "The article with `id`, drafts included, or `nil`."
  @spec article(t(), String.t()) :: Article.t() | nil
  def article(%__MODULE__{by_id: by_id}, id), do: Map.get(by_id, id)

  @doc "Where the article with `id` comes from, or `nil` when there is none."
  @spec origin(t(), String.t()) :: origin() | nil
  def origin(%__MODULE__{origins: origins}, id), do: Map.get(origins, id)

  @doc "The search index over the articles that aren't drafts."
  @spec index(t()) :: Search.t()
  def index(%__MODULE__{index: index}), do: index
end
