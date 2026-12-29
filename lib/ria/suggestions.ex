defmodule Ria.Suggestions do
  @moduledoc """
  The questions offered when the user opens the help (`Ria.suggest/4`):
  the first question of each article about the page they're on that they
  may act on, tasks before the page's own article. An article they may not
  act on, or only after switching branch, is never offered, and neither is
  a draft. Articles written in the drawer count too (`Ria.Library`).
  """

  alias Ria.Library

  @order %{task: 0, page: 1, concept: 2}

  @doc "See `Ria.suggest/4`."
  @spec suggest(module(), term(), String.t() | nil, keyword()) :: [String.t()]
  def suggest(host, scope, page, opts \\ [])

  def suggest(_host, _scope, nil, _opts), do: []

  def suggest(host, scope, page, opts) when is_binary(page) do
    principal = host.principal(scope)

    host
    |> Library.load(principal)
    |> Library.live()
    |> Enum.filter(
      &(&1.page == page and &1.audience == principal.audience and &1.questions != [])
    )
    |> Enum.sort_by(&Map.fetch!(@order, &1.kind))
    |> Enum.filter(&(host.access(principal, &1) == :ok))
    |> Enum.map(&hd(&1.questions))
    |> Enum.uniq()
    |> Enum.take(Keyword.get(opts, :count, 3))
  end
end
