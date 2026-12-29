defmodule Ria.Pipeline do
  @moduledoc """
  The steps from a question to an answer (`Ria.ask/4` calls `ask/4`):

    1. Ask the host who the user is (`c:Ria.Host.principal/1`) and which
       settings are in force (`Ria.Settings`). Check the question's and the
       conversation's length (`Ria.Policy`).
    2. Guard (`Ria.Guard`): someone past the settings' lockout gets no
       answer; a question breaking a rule set to block gets none either;
       either way, and for a flagged question, a `Ria.Event` goes to the
       host. Invisible characters are taken out, and personal data and
       secrets too when the settings say so (`:redact`), from the question
       and the conversation before it, so neither reaches the model or the
       stored turn.
    3. Search the articles (`Ria.Library`: the compiled pack and the ones
       written in the drawer, drafts left out); on a follow-up, with the
       previous question too, keeping the articles already in use. Articles
       for another audience are dropped.
    4. Decline a question with no link to the system, without a model call.
    5. Ask the host whether the user may act on each article
       (`c:Ria.Host.access/2`). The prompt gets up to 2 full articles they
       may act on, and up to 3 stubs: ones they may not, or near misses.
    6. In help-articles mode, without a model, past a limit, or when the
       model fails: answer with the best matching articles instead.
    7. Otherwise make one model call and check its answer: a reply that
       repeats the prompt is never shown; only sources that were in the
       prompt, only links to pages the user can open. In `:ai` mode the
       answer lists no articles under it.
    8. Hand the turn to the host to keep (`c:Ria.Host.store_turn/2`).
  """

  alias Ria.Answer
  alias Ria.Card
  alias Ria.Event
  alias Ria.Guard
  alias Ria.Host
  alias Ria.Library
  alias Ria.Model
  alias Ria.Page
  alias Ria.Policy
  alias Ria.Prompt
  alias Ria.Search
  alias Ria.Settings
  alias Ria.Turn

  @full 2
  @stubs 3
  @candidates 8
  @articles_only 3

  @type error :: :blank | :too_long | :conversation_full

  @doc "See `Ria.ask/4`."
  @spec ask(module(), term(), String.t(), keyword()) :: {:ok, Answer.t()} | {:error, error()}
  def ask(host, scope, question, opts \\ []) do
    history = Keyword.get(opts, :history, [])
    principal = host.principal(scope)
    settings = Settings.for(host, principal)
    limits = Keyword.put_new(opts, :max_question, settings.max_question)

    with {:ok, question} <- Policy.check_question(question, limits),
         :ok <- Policy.check_history(history, opts) do
      started = System.monotonic_time(:millisecond)
      pages = host.pages(principal)

      ctx = %{
        host: host,
        opts: opts,
        principal: principal,
        profile: host.profile(),
        settings: settings,
        library: Library.load(host, principal),
        pages: pages,
        page: Page.find(pages, opts[:page]),
        history: Enum.map(history, &private_out(&1, settings)),
        findings: Guard.scan(question),
        question: question |> Guard.clean() |> redact(settings),
        canary: Guard.canary()
      }

      {answer, reply, flags} = guarded(ctx)
      turn_id = store(ctx, answer, reply, flags, System.monotonic_time(:millisecond) - started)
      {:ok, %{answer | turn_id: turn_id}}
    end
  end

  # -- The guard --

  defp guarded(ctx) do
    if locked_out?(ctx) do
      record(ctx, :locked_out, :blocked, [])
      {declined(ctx, :locked_out), nil, []}
    else
      case Guard.verdict(ctx.findings, ctx.settings) do
        {:block, acted} ->
          record(ctx, kind(acted), :blocked, acted)
          {declined(ctx, :blocked), nil, rules(acted)}

        {:flag, acted} ->
          record(ctx, kind(acted), :flagged, acted)
          {answer, reply} = answer(ctx)
          {answer, reply, rules(acted)}

        {:pass, []} ->
          {answer, reply} = answer(ctx)
          {answer, reply, []}
      end
    end
  end

  defp locked_out?(%{settings: %Settings{lockout_after: nil}}), do: false

  defp locked_out?(%{settings: %Settings{lockout_after: limit}} = ctx) do
    case Host.flags_today(ctx.host, ctx.principal) do
      nil -> false
      count -> count >= limit
    end
  end

  defp record(ctx, kind, action, acted) do
    event = Event.question(kind, action, ctx.question, rules: rules(acted), page: ctx.opts[:page])
    Host.record_event(ctx.host, ctx.principal, event)
  end

  # The most serious kind the question broke: the guard lists it first.
  defp kind([{category, _rule} | _rest]), do: category

  defp rules(acted), do: acted |> Enum.map(fn {_category, rule} -> rule end) |> Enum.uniq()

  defp redact(text, %Settings{redact: true}), do: Guard.redact(text)
  defp redact(text, %Settings{}), do: text

  # Earlier questions go to the model again, so they lose the same data.
  defp private_out(entry, settings) do
    case Map.get(entry, :question) do
      question when is_binary(question) ->
        Map.put(entry, :question, question |> Guard.clean() |> redact(settings))

      _other ->
        entry
    end
  end

  defp answer(ctx) do
    previous = List.last(ctx.history)

    query =
      [earlier(previous, :question), ctx.question]
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")
      |> name_branches(ctx.principal)

    index = Library.index(ctx.library)
    results = Search.search(index, query)

    if Search.on_topic?(index, query, results, gate_options(ctx)) do
      ctx
      |> candidates(results, previous)
      |> Enum.map(&{&1, ctx.host.access(ctx.principal, &1)})
      |> respond(ctx)
    else
      {declined(ctx), nil}
    end
  end

  # Articles say "another branch"; users say "Ndola". The user's own branch
  # is searched for as "branch" too, and their other branches as "another
  # branch". One pass, longest name first, so "Lusaka East" isn't read as
  # "Lusaka".
  defp name_branches(query, principal) do
    words =
      principal.branches
      |> Enum.map(&{&1, "another branch"})
      |> Enum.concat([{principal.branch, "branch"}])
      |> Enum.reject(fn {name, _words} -> name in [nil, ""] end)
      |> Map.new(fn {name, words} -> {String.downcase(name), words} end)

    if words == %{} do
      query
    else
      names =
        words
        |> Map.keys()
        |> Enum.sort_by(&(-String.length(&1)))
        |> Enum.map_join("|", &Regex.escape/1)

      Regex.replace(~r/\b(#{names})\b/iu, query, fn name, _name ->
        "#{name} #{words[String.downcase(name)]}"
      end)
    end
  end

  defp gate_options(ctx) do
    vocabulary =
      [ctx.profile.system_name | ctx.profile.in_scope] ++
        Enum.flat_map(ctx.pages, &[&1.label, &1.section || ""])

    Keyword.merge([vocabulary: vocabulary], Keyword.take(ctx.opts, [:min_score]))
  end

  # The top results, then the articles the previous answer used, then the
  # rest: a follow-up keeps its context without crowding out new matches.
  defp candidates(ctx, results, previous) do
    library = ctx.library
    ranked = Enum.map(results, fn {id, _score} -> Library.article(library, id) end)
    carried = Enum.map(earlier(previous, :sources) || [], &Library.article(library, &1))

    (Enum.take(ranked, @full + 1) ++ carried ++ Enum.drop(ranked, @full + 1))
    |> Enum.reject(&(is_nil(&1) or &1.draft or &1.audience != ctx.principal.audience))
    |> Enum.uniq_by(& &1.id)
    |> Enum.take(@candidates)
  end

  defp respond(graded, ctx) do
    model =
      if Settings.ai?(ctx.settings) do
        Keyword.get_lazy(ctx.opts, :model, fn ->
          Settings.model(ctx.settings, ctx.host, ctx.principal)
        end)
      end

    cond do
      is_nil(model) ->
        {articles_only(graded, ctx, :off), nil}

      not within_limits?(ctx) ->
        {articles_only(graded, ctx, :daily_limit), nil}

      true ->
        model_answer(graded, ctx, model)
    end
  end

  defp within_limits?(%{host: host, principal: principal, settings: settings}) do
    Host.within_limits?(host, principal) and
      (is_nil(settings.daily_limit) or not Host.implements?(host, :ai_answers_today, 1) or
         host.ai_answers_today(principal) < settings.daily_limit)
  end

  defp model_answer(graded, ctx, model) do
    full = graded |> Enum.reject(&denied?/1) |> Enum.take(@full)
    stubs = graded |> Enum.reject(&(&1 in full)) |> Enum.take(@stubs)

    messages =
      Prompt.build(%{
        profile: ctx.profile,
        principal: ctx.principal,
        question: ctx.question,
        articles:
          Enum.map(full, fn {article, access} -> {article, access, :full} end) ++
            Enum.map(stubs, fn {article, access} -> {article, access, :stub} end),
        history: ctx.history,
        pages: ctx.pages,
        page: ctx.page,
        canary: ctx.canary
      })

    on_delta = Keyword.get(ctx.opts, :on_delta, fn _piece -> :ok end)

    with {:ok, reply} <- Model.stream_chat(model, messages, on_delta),
         {:ok, answer} <- checked(reply, full, stubs, ctx) do
      {answer, reply}
    else
      {:error, error} -> {articles_only(graded, ctx, reason(error)), nil}
    end
  end

  defp checked(reply, full, stubs, ctx) do
    {body, cited} = Policy.split_sources(reply.text)
    text = body |> Policy.filter_links(ctx.pages) |> String.trim()
    entries = full ++ stubs
    in_prompt = Enum.map(entries, fn {article, _access} -> article.id end)

    sources =
      case cited do
        # No Sources line: credit the best full article, if there was one.
        nil -> full |> Enum.take(1) |> Enum.map(fn {article, _access} -> article.id end)
        ids -> Enum.filter(ids, &(&1 in in_prompt))
      end

    cond do
      Guard.leak?(reply.text, ctx.canary) ->
        record(ctx, :leak, :blocked, [])
        {:ok, declined(ctx, :blocked)}

      text == "" ->
        {:error, :empty_reply}

      text == ctx.profile.decline ->
        {:ok, declined(ctx)}

      true ->
        cards =
          for id <- sources,
              {article, access} <- entries,
              article.id == id,
              do: Card.new(article, access, ctx.pages)

        # In :ai mode the answer stands alone, without the articles under it.
        cards = if ctx.settings.mode == :both, do: cards, else: []

        {:ok, %Answer{mode: :ai, text: text, sources: sources, cards: cards}}
    end
  end

  defp declined(ctx), do: %Answer{mode: :declined, text: ctx.profile.decline}

  defp declined(ctx, :blocked),
    do: %Answer{mode: :declined, reason: :blocked, text: ctx.profile.blocked}

  defp declined(ctx, :locked_out),
    do: %Answer{mode: :declined, reason: :locked_out, text: ctx.profile.paused}

  defp articles_only(graded, ctx, reason) do
    cards =
      graded
      |> Enum.take(@articles_only)
      |> Enum.map(fn {article, access} -> Card.new(article, access, ctx.pages) end)

    %Answer{mode: :articles_only, reason: reason, sources: Enum.map(cards, & &1.id), cards: cards}
  end

  defp denied?({_article, access}), do: match?({:denied, _}, access)

  # History entries are maps or `Ria.Turn` structs.
  defp earlier(nil, _key), do: nil
  defp earlier(entry, key), do: Map.get(entry, key)

  defp reason(error) when error in [:quota, :timeout, :unavailable], do: error
  defp reason(_error), do: :error

  defp store(ctx, %Answer{} = answer, reply, flags, latency_ms) do
    turn = %Turn{
      question: ctx.question,
      page: ctx.page && ctx.page.path,
      conversation_id: Keyword.get(ctx.opts, :conversation_id),
      mode: answer.mode,
      reason: answer.reason,
      answer: answer.text,
      sources: answer.sources,
      gap: gap?(answer),
      model: reply && reply.model,
      usage: reply && reply.usage,
      latency_ms: latency_ms,
      flags: flags
    }

    case ctx.host.store_turn(ctx.principal, turn) do
      {:ok, id} -> id
      :ok -> nil
    end
  end

  # Nothing in the help fitted a question about the system.
  defp gap?(%Answer{mode: :ai, sources: []}), do: true
  defp gap?(%Answer{mode: :articles_only, cards: []}), do: true
  defp gap?(_answer), do: false
end
