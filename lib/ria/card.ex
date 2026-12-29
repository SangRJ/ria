defmodule Ria.Card do
  @moduledoc """
  An article shown under an answer, so the user reads the reviewed steps
  word for word rather than only the model's summary of them.

    * `:id`, `:kind`, `:title`, `:summary`: from the article.
    * `:body`: the article's text, or `nil` when the user may not do what
      it describes: a card never carries steps the user's access doesn't
      allow.
    * `:href`: the page to open, when the user can open it and its route
      has no parameters; otherwise `nil`.
    * `:page_label`: that page's name in the menu (`Ria.Page`'s `:label`),
      for a link such as "Open Adjustments"; `nil` without `:href`.
    * `:access`: `:ok`, `{:switch_branch, branches}` (the user may do it
      after switching to one of them) or `:denied`. Never why it is denied:
      a screen sends the user to their administrator, and says no more.
  """

  alias Ria.Article
  alias Ria.Page

  @enforce_keys [:id, :kind, :title, :summary, :access]
  defstruct [:id, :kind, :title, :summary, :body, :href, :page_label, :access]

  @type t :: %__MODULE__{
          id: String.t(),
          kind: Article.kind(),
          title: String.t(),
          summary: String.t(),
          body: String.t() | nil,
          href: String.t() | nil,
          page_label: String.t() | nil,
          access: access()
        }

  @type access :: :ok | {:switch_branch, [String.t()]} | :denied

  @doc "The card for `article`, given the user's `access` and `pages`."
  @spec new(Article.t(), Ria.Host.access(), [Page.t()]) :: t()
  def new(%Article{} = article, access, pages) do
    page = linked_page(article.page, pages)

    %__MODULE__{
      id: article.id,
      kind: article.kind,
      title: article.title,
      summary: article.summary,
      body: if(match?({:denied, _}, access), do: nil, else: article.body),
      href: page && page.path,
      page_label: page && page.label,
      access: shown(access)
    }
  end

  defp shown({:denied, _reason}), do: :denied
  defp shown(access), do: access

  defp linked_page(nil, _pages), do: nil

  defp linked_page(path, pages) do
    if String.contains?(path, "/:"), do: nil, else: Page.find(pages, path)
  end
end
