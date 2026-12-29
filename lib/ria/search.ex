defmodule Ria.Search do
  @moduledoc """
  Keyword search over help articles, and the topic gate.

  Ranking is BM25 scored field by field and then weighted: a match in an
  article's questions or keywords counts most, then its title, summary and
  body. Words are lower-cased, common words are dropped and endings are
  trimmed (`counts`, `counting` and `counted` all match `count`). Pairs of
  neighbouring words are indexed too, so "opening stock" finds the article
  about opening stock rather than every article that says "Open" and
  "stock".

  A host's pack builds its index when it compiles (`index/0` on a module that
  uses `Ria.Knowledge`), so a search costs no more than scoring the words of
  one question.

  The topic gate (`on_topic?/4`) lets Ria decline a question that has nothing
  to do with the system without asking a model.
  """

  alias Ria.Article

  defstruct docs: %{},
            kinds: %{},
            df: %{},
            count: 0,
            avg_len: %{},
            vocabulary: MapSet.new()

  @type field :: :questions | :keywords | :title | :summary | :body
  @type stats :: %{tf: %{String.t() => pos_integer()}, len: non_neg_integer()}

  @type t :: %__MODULE__{
          docs: %{String.t() => %{field() => stats()}},
          kinds: %{String.t() => Article.kind()},
          df: %{String.t() => pos_integer()},
          count: non_neg_integer(),
          avg_len: %{field() => float()},
          vocabulary: MapSet.t(String.t())
        }

  @type result :: {id :: String.t(), score :: float()}

  @weights [questions: 3.0, keywords: 3.0, title: 2.5, summary: 1.5, body: 1.0]

  # Where the topic gate takes its words from: what an article is about, not
  # the incidental words of its body.
  @vocabulary_fields [:title, :keywords, :questions]

  @k1 1.2
  @b 0.75

  # "What is NRV?" wants the article explaining NRV, not the five tasks that
  # mention it.
  @concept_boost 1.5

  @default_min_score 8.0

  @stopwords ~w(
    a about after again all also am an and any are as at be been before being
    both but by can cannot could did do does doing done for from get got had has
    have having he her here hers him his how i if in into is it its itself just
    let me might more most must my no nor not of on once only or other our ours
    out please really shall she should so some such than that the their theirs
    them then there these they this those through to too under until up us very
    want was we were what when where which while who whom why will with would
    you your yours
  )

  @doc """
  Builds the index for `articles`.
  """
  @spec index([Article.t()]) :: t()
  def index(articles) do
    docs = Map.new(articles, &{&1.id, document(&1)})
    count = map_size(docs)

    avg_len =
      Map.new(@weights, fn {field, _weight} ->
        total = docs |> Map.values() |> Enum.map(& &1[field].len) |> Enum.sum()
        {field, if(count == 0, do: 0.0, else: total / count)}
      end)

    df =
      docs
      |> Map.values()
      |> Enum.flat_map(fn doc ->
        doc |> Map.values() |> Enum.flat_map(&Map.keys(&1.tf)) |> Enum.uniq()
      end)
      |> Enum.frequencies()

    vocabulary =
      articles
      |> Enum.flat_map(fn article ->
        Enum.flat_map(
          @vocabulary_fields,
          &(article |> field_items(&1) |> Enum.flat_map(fn item -> tokens(item) end))
        )
      end)
      |> MapSet.new()

    %__MODULE__{
      docs: docs,
      kinds: Map.new(articles, &{&1.id, &1.kind}),
      df: df,
      count: count,
      avg_len: avg_len,
      vocabulary: vocabulary
    }
  end

  @doc """
  The articles matching `query`, best first, as `{id, score}`. Articles that
  share no word with the query are left out; equal scores are ordered by id.
  When the query asks what something is or means, concept articles score
  higher.

  Options:

    * `:limit`: at most this many results (default: all).
  """
  @spec search(t(), String.t(), keyword()) :: [result()]
  def search(%__MODULE__{} = index, query, opts \\ []) when is_binary(query) do
    terms = query |> terms() |> Enum.uniq()
    concept_boost = if definition?(query), do: @concept_boost, else: 1.0

    results =
      index.docs
      |> Enum.map(fn {id, doc} ->
        boost = if index.kinds[id] == :concept, do: concept_boost, else: 1.0
        {id, boost * score(index, doc, terms)}
      end)
      |> Enum.filter(fn {_id, score} -> score > 0 end)
      |> Enum.sort_by(fn {id, score} -> {-score, id} end)

    case opts[:limit] do
      nil -> results
      limit -> Enum.take(results, limit)
    end
  end

  @doc """
  Whether `query` is about the system, judged from its search `results`.

  It is when the best result scores at least `:min_score`, or when the query
  shares a word with the articles' titles, keywords and questions or with
  the `:vocabulary` given (such as the page names). The gate only declines
  questions with no link to the system at all; telling an odd question from
  an off-topic one is left to the model.

  Options:

    * `:min_score`: default `#{@default_min_score}`.
    * `:vocabulary`: more text whose words count as the system's.
  """
  @spec on_topic?(t(), String.t(), [result()], keyword()) :: boolean()
  def on_topic?(%__MODULE__{} = index, query, results, opts \\ []) do
    min_score = Keyword.get(opts, :min_score, @default_min_score)

    extra =
      opts
      |> Keyword.get(:vocabulary, [])
      |> Enum.flat_map(&tokens/1)
      |> MapSet.new()

    best_score(results) >= min_score or
      query
      |> tokens()
      |> Enum.any?(&(MapSet.member?(index.vocabulary, &1) or MapSet.member?(extra, &1)))
  end

  @doc """
  Splits text into the words search compares: lower case, contractions
  expanded, initials with dots and names such as "C#" read as one word,
  common words dropped, endings trimmed.

      iex> Ria.Search.tokens("How do I write off damaged stock?")
      ["writ", "off", "damag", "stock"]

      iex> Ria.Search.tokens("Why won't it count? It's the item's bin")
      ["count", "item", "bin"]

      iex> Ria.Search.tokens("What is R.I.A?")
      ["ria"]

      iex> Ria.Search.tokens("Use it from C# or C++")
      ["use", "csharp", "cplusplus"]
  """
  @spec tokens(String.t()) :: [String.t()]
  def tokens(text) when is_binary(text) do
    text
    |> String.downcase()
    |> expand_contractions()
    |> join_initials()
    |> name_signs()
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
    |> Enum.reject(&(&1 in @stopwords or single_letter?(&1)))
    |> Enum.map(&stem/1)
  end

  @doc """
  The terms search matches on: the words of `text` (see `tokens/1`) and each
  pair of neighbouring words.

      iex> Ria.Search.terms("opening stock balance")
      ["open", "stock", "balanc", "open stock", "stock balanc"]
  """
  @spec terms(String.t()) :: [String.t()]
  def terms(text) when is_binary(text) do
    words = tokens(text)
    pairs = words |> Enum.chunk_every(2, 1, :discard) |> Enum.map(&Enum.join(&1, " "))
    words ++ pairs
  end

  @doc """
  Trims common English endings so forms of one word match:

      iex> Enum.map(~w(counts counting counted count), &Ria.Search.stem/1)
      ["count", "count", "count", "count"]

      iex> Enum.map(~w(categories approve approved boxes shipping), &Ria.Search.stem/1)
      ["category", "approv", "approv", "box", "ship"]
  """
  @spec stem(String.t()) :: String.t()
  def stem(word) when byte_size(word) <= 3, do: word

  def stem(word) do
    word
    |> plural()
    |> suffix()
    |> final_e()
  end

  # "What is NRV?" asks what something is; "What's in bin A1?" asks what a
  # place holds, so "what is in/on/at" is not a definition.
  defp definition?(query) do
    query
    |> String.downcase()
    |> String.trim()
    |> String.match?(
      ~r/\A(what(\s+(is|are|does)|['’]s|s)\b(?!\s+(in|on|at|inside)\b)|define\b|explain\b)|\b(meaning|definition)\b|\bmean\??\z/u
    )
  end

  # "R.I.A" and "U.S.A." are one word each, as "RIA" and "USA", not three
  # letters to drop: the assistant's own name is written this way.
  defp join_initials(text) do
    String.replace(
      text,
      ~r/(?<![\p{L}\p{N}])(?:\p{L}\.){2,}(?:\p{L}(?![\p{L}\p{N}]))?/u,
      &String.replace(&1, ".", "")
    )
  end

  # "C#", "F#" and "C++" are names, not a letter to drop with its signs.
  @signs %{"c#" => "csharp", "f#" => "fsharp", "c++" => "cplusplus"}

  defp name_signs(text) do
    String.replace(
      text,
      ~r/(?<![\p{L}\p{N}])(?:c#|f#|c\+\+)(?![\p{L}\p{N}#+])/u,
      &Map.fetch!(@signs, &1)
    )
  end

  defp expand_contractions(text) do
    text
    |> String.replace(~r/\bwon['’]t\b/u, "will not")
    |> String.replace(~r/\bcan['’]t\b/u, "can not")
    |> String.replace(~r/\bshan['’]t\b/u, "shall not")
    |> String.replace(~r/n['’]t\b/u, " not")
    |> String.replace(~r/['’](s|re|ll|ve|d|m)\b/u, "")
  end

  # What's left of a word like "o'clock", or a stray initial; a lone digit is
  # kept.
  defp single_letter?(word), do: String.length(word) == 1 and not (word =~ ~r/\A\p{N}\z/u)

  defp plural(word) do
    cond do
      String.ends_with?(word, "ies") and byte_size(word) > 4 ->
        String.replace_suffix(word, "ies", "y")

      String.ends_with?(word, "sses") ->
        String.replace_suffix(word, "sses", "ss")

      String.ends_with?(word, ["ss", "us", "is"]) ->
        word

      String.ends_with?(word, "s") ->
        String.replace_suffix(word, "s", "")

      true ->
        word
    end
  end

  defp suffix(word) do
    cond do
      String.ends_with?(word, "ing") and byte_size(word) >= 6 ->
        word |> String.replace_suffix("ing", "") |> undouble()

      String.ends_with?(word, "ed") and byte_size(word) >= 5 ->
        word |> String.replace_suffix("ed", "") |> undouble()

      true ->
        word
    end
  end

  # "shipp" -> "ship", "transferr" -> "transfer"; but "call", "miss", "buzz"
  # keep their double letter.
  defp undouble(word) do
    case Regex.run(~r/([b-df-hj-km-np-rtv-y])\1\z/, word) do
      [_, _] -> String.slice(word, 0..-2//1)
      nil -> word
    end
  end

  defp final_e(word) do
    if String.ends_with?(word, "e") and byte_size(word) >= 4,
      do: String.replace_suffix(word, "e", ""),
      else: word
  end

  # Word pairs are taken within one keyword or question, never across two.
  defp document(article) do
    Map.new(@weights, fn {field, _weight} ->
      terms = article |> field_items(field) |> Enum.flat_map(&terms/1)
      {field, %{tf: Enum.frequencies(terms), len: length(terms)}}
    end)
  end

  defp field_items(article, field) do
    case Map.fetch!(article, field) do
      list when is_list(list) -> list
      nil -> []
      text -> [text]
    end
  end

  defp score(index, doc, terms) do
    Enum.reduce(@weights, 0.0, fn {field, weight}, total ->
      total + weight * field_score(index, doc[field], index.avg_len[field], terms)
    end)
  end

  defp field_score(_index, %{len: 0}, _avg_len, _terms), do: 0.0

  defp field_score(index, %{tf: tf, len: len}, avg_len, terms) do
    norm = @k1 * (1 - @b + @b * len / max(avg_len, 1.0))

    Enum.reduce(terms, 0.0, fn term, score ->
      case tf do
        %{^term => count} -> score + idf(index, term) * count * (@k1 + 1) / (count + norm)
        _ -> score
      end
    end)
  end

  defp idf(index, term) do
    df = Map.get(index.df, term, 0)
    :math.log(1 + (index.count - df + 0.5) / (df + 0.5))
  end

  defp best_score([{_id, score} | _rest]), do: score
  defp best_score([]), do: 0.0
end
