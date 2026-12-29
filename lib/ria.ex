defmodule Ria do
  @moduledoc """
  R.I.A (Realtime Intelligent Assistant), an in-app help assistant. `Ria`
  is its name in code; users see `default_name/0`.

  A host system plugs Ria in by implementing one behaviour
  that hands over the signed-in user's access, the pages they can open, the
  help articles and storage. Ria answers questions about that system only,
  from its reviewed help articles, and never gives steps for an action the
  user's access does not allow.

  Each host describes itself with a `Ria.Profile`. The name users see
  defaults to `default_name/0` and a host may change it.

  A host implements `Ria.Host`, compiles its articles with
  `Ria.Knowledge`, and calls `ask/4` for each question.

  To see it at work, try [its sandbox](https://ria-sandbox.onrender.com): a
  make-believe shop with R.I.A built in, where you can be each kind of person
  who uses it or looks after it.
  """

  @default_name "R.I.A"
  @full_name "Realtime Intelligent Assistant"
  @max_comment 1_000

  @doc """
  Answers `question` for the user behind `scope` (the host's own session
  value, passed to `c:Ria.Host.principal/1`).

  Returns `{:ok, %Ria.Answer{}}`, or an error for a question that can't be
  asked: `:blank`, `:too_long`, or `:conversation_full` (start a new
  conversation). Every answered question is handed to
  `c:Ria.Host.store_turn/2`.

  Options:

    * `:history`: the conversation so far, oldest first: maps (or
      `Ria.Turn`s) with `:question`, `:answer` and `:sources`.
    * `:page`: the route of the page the user is on, as the router writes
      it.
    * `:conversation_id`: the conversation the question belongs to; the
      turn handed to `c:Ria.Host.store_turn/2` carries it.
    * `:on_delta`: called with each piece of the model's answer as it
      arrives. Show the pieces as plain text: the checks (sources, links)
      apply to the final `Ria.Answer`, which should replace them.
    * `:model`: a `{connector, options}` to use instead of the host's.
    * `:min_score`: the topic gate's threshold (see `Ria.Search.on_topic?/4`).
    * `:max_question`, `:max_turns`: limits (see `Ria.Policy`).
  """
  @spec ask(module(), term(), String.t(), keyword()) ::
          {:ok, Ria.Answer.t()} | {:error, Ria.Pipeline.error()}
  defdelegate ask(host, scope, question, opts \\ []), to: Ria.Pipeline

  @doc """
  Questions to offer the user behind `scope` on the page whose route is
  `page` (as the router writes it), before they ask anything: from the
  articles about that page they may act on. None when `page` is `nil`.

  Options:

    * `:count`: how many at most (default 3).
  """
  @spec suggest(module(), term(), String.t() | nil, keyword()) :: [String.t()]
  defdelegate suggest(host, scope, page, opts \\ []), to: Ria.Suggestions

  @doc """
  Keeps the thumbs up (`1`) or down (`-1`) the person behind `scope` gave
  the answer the host kept as `turn_id` (`Ria.Answer`'s `:turn_id`), and
  what was wrong (`comment`: trimmed, blank for none, at most
  #{@max_comment} characters), through `c:Ria.Host.rate_turn/4`.

  Returns `:ok`, or `{:error, :invalid}` for another rating or a longer
  comment, `{:error, :unsupported}` when the host keeps no ratings, or the
  host's own error.
  """
  @spec rate(module(), term(), String.t(), integer(), String.t() | nil) ::
          :ok | {:error, :invalid | :unsupported | term()}
  def rate(host, scope, turn_id, rating, comment \\ nil) do
    with {:ok, comment} <- check_rating(turn_id, rating, comment),
         :ok <- keeps_ratings(host),
         {:ok, _rated} <- host.rate_turn(host.principal(scope), turn_id, rating, comment) do
      :ok
    end
  end

  defp keeps_ratings(host),
    do: if(Ria.Host.implements?(host, :rate_turn, 4), do: :ok, else: {:error, :unsupported})

  # The comment, trimmed, or nil when blank.
  defp check_rating(turn_id, rating, comment)
       when is_binary(turn_id) and rating in [1, -1] and (is_binary(comment) or is_nil(comment)) do
    case comment && String.trim(comment) do
      nil ->
        {:ok, nil}

      "" ->
        {:ok, nil}

      comment ->
        if String.length(comment) > @max_comment, do: {:error, :invalid}, else: {:ok, comment}
    end
  end

  defp check_rating(_turn_id, _rating, _comment), do: {:error, :invalid}

  @doc """
  The name users see when a host's profile sets none.

      iex> Ria.default_name()
      "R.I.A"
  """
  @spec default_name() :: String.t()
  def default_name, do: @default_name

  @doc """
  What `default_name/0` stands for. Not shown on screen: the name stands
  alone.

      iex> Ria.full_name()
      "Realtime Intelligent Assistant"
  """
  @spec full_name() :: String.t()
  def full_name, do: @full_name
end
