defmodule Ria.Policy do
  @moduledoc """
  The checks around the model: what a question may be, and what an answer
  may keep.

  The model is told to end its answer with a `Sources:` line naming the
  articles it used, and to link only to pages from the articles. Neither is
  trusted: `split_sources/1` reads the line and the caller keeps only ids
  that were in the prompt, and `filter_links/2` keeps a link only when the
  user can open its page.
  """

  alias Ria.Page

  @max_question 2_000
  @max_turns 20

  @doc """
  Trims `question` and checks it isn't blank or longer than `:max_question`
  characters (default #{@max_question}).
  """
  @spec check_question(term(), keyword()) :: {:ok, String.t()} | {:error, :blank | :too_long}
  def check_question(question, opts \\ [])

  def check_question(question, opts) when is_binary(question) do
    question = String.trim(question)

    cond do
      question == "" ->
        {:error, :blank}

      String.length(question) > Keyword.get(opts, :max_question, @max_question) ->
        {:error, :too_long}

      true ->
        {:ok, question}
    end
  end

  def check_question(_question, _opts), do: {:error, :blank}

  @doc """
  Checks the conversation has room for another question: at most
  `:max_turns` (default #{@max_turns}), after which the user starts a new
  one. Long conversations cost more and drift.
  """
  @spec check_history(list(), keyword()) :: :ok | {:error, :conversation_full}
  def check_history(history, opts \\ []) when is_list(history) do
    if length(history) >= Keyword.get(opts, :max_turns, @max_turns),
      do: {:error, :conversation_full},
      else: :ok
  end

  @doc """
  Takes the model's `Sources:` line off `text`. Returns the rest, trimmed,
  and the ids the line names: `[]` for `Sources: none`, `nil` when there is
  no such line.

      iex> Ria.Policy.split_sources("Open Adjustments.\\n\\n**Sources:** `inventory.adjustments`, concepts.bins")
      {"Open Adjustments.", ["inventory.adjustments", "concepts.bins"]}

      iex> Ria.Policy.split_sources("I can only help with Acme ERP.\\nSources: none")
      {"I can only help with Acme ERP.", []}

      iex> Ria.Policy.split_sources("No line here.")
      {"No line here.", nil}
  """
  @spec split_sources(String.t()) :: {String.t(), [String.t()] | nil}
  def split_sources(text) when is_binary(text) do
    lines = String.split(text, ~r/\r?\n/)

    last =
      lines
      |> Enum.with_index()
      |> Enum.filter(fn {line, _index} -> sources_line?(line) end)
      |> List.last()

    case last do
      nil ->
        {String.trim(text), nil}

      {line, index} ->
        rest = lines |> List.delete_at(index) |> Enum.join("\n") |> String.trim()
        {rest, ids(line)}
    end
  end

  @doc """
  Keeps a Markdown link only when it opens one of `pages`; any other link,
  and every image, becomes its text. Autolinks (`<https://...>`) and link
  definitions (`[1]: https://...`) are removed.

      iex> pages = [%Ria.Page{path: "/inventory/stock", label: "Stock"}]
      iex> Ria.Policy.filter_links("See [Stock](/inventory/stock) or [Journals](/accounting/journals).", pages)
      "See [Stock](/inventory/stock) or Journals."
  """
  @spec filter_links(String.t(), [Page.t()]) :: String.t()
  def filter_links(text, pages) when is_binary(text) do
    # A target may hold one level of brackets: "javascript:alert(1)".
    link =
      ~r/(!?)\[([^\]\n]*)\]\(\s*<?((?:[^()\s<>]|\([^()\s]*\))*)>?(?:\s+["'][^"'\n]*["'])?\s*\)/u

    text
    |> then(
      &Regex.replace(link, &1, fn
        _whole, "!", label, _target -> label
        whole, "", label, target -> if Page.opens?(pages, target), do: whole, else: label
      end)
    )
    |> String.replace(~r/<[a-z][a-z0-9+.-]*:[^>\s]*>/i, "")
    |> String.replace(~r/^[ \t]*\[[^\]\n]+\]:[ \t]*\S+.*$/m, "")
  end

  defp sources_line?(line), do: Regex.match?(~r/\A[\s>*_`#-]*sources?[\s*_`]*:/i, line)

  defp ids(line) do
    [_label, rest] = String.split(line, ":", parts: 2)

    ~r/[a-z0-9]+(?:[._-][a-z0-9]+)*/
    |> Regex.scan(String.downcase(rest))
    |> List.flatten()
    |> Enum.reject(&(&1 == "none"))
    |> Enum.uniq()
  end
end
