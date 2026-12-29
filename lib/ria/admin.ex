defmodule Ria.Admin do
  @moduledoc """
  What the people who look after Ria do, for the drawer's settings and the
  HTTP API alike: choose how it answers and the AI connection, write and
  correct help articles, and see what the help is missing.

  Every function takes the host and the person's scope, asks the host who
  they are (`c:Ria.Host.principal/1`) and checks the area against their
  `Ria.Principal`'s `:manages` before anything else, so no screen can do
  what the person may not. Errors:

    * `:forbidden`: the person doesn't look after that area;
    * `:unsupported`: the host doesn't keep what the area needs
      (see `Ria.Host`);
    * `{:invalid, errors}`: the input has problems, as `{field, message}`
      pairs, for a form to show beside its fields;
    * `{:not_found, id}`, `:built_in` (a built-in article can be corrected,
      not removed);
    * whatever the host's own callback returned.

  New articles get ids such as `custom.write-off-stock`, so they never
  collide with a built-in one the host adds later.

  Every change is recorded as a `Ria.Event` (`c:Ria.Host.record_event/2`):
  what changed and, from the principal, who changed it. A key is recorded
  as replaced, never shown.

  An article's text goes into the AI's prompt for everyone who asks, so it
  is checked like a question (`Ria.Guard`): one that reads as instructions
  to the AI is refused, or saved and recorded, as the security settings say
  for injection.
  """

  alias Ria.Article
  alias Ria.Event
  alias Ria.Guard
  alias Ria.Host
  alias Ria.Library
  alias Ria.Principal
  alias Ria.Settings

  @type area :: Principal.area()
  @type error ::
          :forbidden
          | :unsupported
          | :built_in
          | {:invalid, [{atom(), String.t()}]}
          | {:not_found, String.t()}
          | term()

  @typedoc "An article as the people who look after them see it: where it comes from too."
  @type entry :: %{article: Article.t(), origin: Library.origin()}

  @needs %{
    settings: [settings: 1, put_settings: 2],
    security: [settings: 1, put_settings: 2],
    articles: [articles: 1, put_article: 2, delete_article: 2]
  }

  @doc """
  The areas the person behind `scope` may look after on `host`: the ones
  their principal manages that the host keeps what is needed for, in
  `Ria.Principal.areas/0`'s order. Empty for everyone who only asks.
  """
  @spec areas(module(), term()) :: [area()]
  def areas(host, scope), do: areas_of(host, principal(host, scope))

  @doc "As `areas/2`, for a principal already at hand."
  @spec areas_of(module(), Principal.t()) :: [area()]
  def areas_of(host, %Principal{} = principal) do
    Enum.filter(Principal.areas(), &(Principal.manages?(principal, &1) and supports?(host, &1)))
  end

  @doc "Whether `host` keeps what `area` needs."
  @spec supports?(module(), area()) :: boolean()
  def supports?(host, :insights),
    do: Host.implements?(host, :unanswered, 1) or Host.implements?(host, :disliked, 1)

  def supports?(host, :support), do: Ria.Chat.supported?(host)

  def supports?(host, area) do
    @needs
    |> Map.fetch!(area)
    |> Enum.all?(fn {name, arity} -> Host.implements?(host, name, arity) end)
  end

  # -- Settings --

  @doc "The settings in force, for the person to change."
  @spec settings(module(), term()) :: {:ok, Settings.t()} | {:error, error()}
  def settings(host, scope) do
    with {:ok, principal} <- allowed(host, scope, :settings) do
      {:ok, Settings.for(host, principal)}
    end
  end

  @doc """
  Changes how Ria answers, its AI connection, the chat with a person and
  where the drawer's button floats, with `params`
  (`Ria.Settings.fields(:answers)` and `Ria.Settings.fields(:appearance)`;
  see `Ria.Settings.change/2`), and saves them. They apply from the next
  question. Security fields in `params` are ignored: they are
  `save_security/3`'s.
  """
  @spec save_settings(module(), term(), map()) :: {:ok, Settings.t()} | {:error, error()}
  def save_settings(host, scope, params) when is_map(params) do
    with {:ok, principal} <- allowed(host, scope, :settings) do
      save_group(host, principal, params, [:answers, :appearance], :settings_changed)
    end
  end

  @doc "Removes the saved AI key."
  @spec remove_key(module(), term()) :: {:ok, Settings.t()} | {:error, error()}
  def remove_key(host, scope) do
    with {:ok, principal} <- allowed(host, scope, :settings) do
      settings = host |> Settings.for(principal) |> Settings.remove_key()

      with :ok <- saved(host.put_settings(principal, settings)) do
        Host.record_event(host, principal, Event.change(:key_removed, %{}))
        {:ok, settings}
      end
    end
  end

  # -- Security --

  @doc "The settings in force, for the person to change their security fields."
  @spec security(module(), term()) :: {:ok, Settings.t()} | {:error, error()}
  def security(host, scope) do
    with {:ok, principal} <- allowed(host, scope, :security) do
      {:ok, Settings.for(host, principal)}
    end
  end

  @doc """
  Changes what the guard does about misuse, the lockout, the longest
  question and redaction, with `params` (`Ria.Settings.fields(:security)`),
  and saves them. Other fields in `params` are ignored.
  """
  @spec save_security(module(), term(), map()) :: {:ok, Settings.t()} | {:error, error()}
  def save_security(host, scope, params) when is_map(params) do
    with {:ok, principal} <- allowed(host, scope, :security) do
      save_group(host, principal, params, [:security], :security_changed)
    end
  end

  @doc """
  Recent events: blocked and flagged questions and changes to Ria, newest
  first (`c:Ria.Host.events/1`); none when the host doesn't list them.
  """
  @spec events(module(), term()) :: {:ok, [Event.t()]} | {:error, error()}
  def events(host, scope) do
    with {:ok, principal} <- allowed(host, scope, :security) do
      {:ok, if(Host.implements?(host, :events, 1), do: host.events(principal), else: [])}
    end
  end

  defp save_group(host, principal, params, groups, kind) do
    fields = Enum.flat_map(groups, &Settings.fields/1)

    params =
      params
      |> Map.new(fn {key, value} -> {to_string(key), value} end)
      |> Map.take(fields)

    saved = Settings.for(host, principal)

    with {:ok, settings} <- changed(saved, params),
         :ok <- check_address(host, principal, settings),
         :ok <- saved(host.put_settings(principal, settings)) do
      changes = changes(saved, settings, fields)

      if changes != %{},
        do: Host.record_event(host, principal, Event.change(kind, %{changes: changes}))

      {:ok, settings}
    end
  end

  # What a change did, for the audit trail: each field's new value, but a
  # key only as "replaced" or "removed".
  defp changes(before, after_change, fields) do
    old = Settings.to_params(before)
    new = Settings.to_params(after_change)

    Enum.flat_map(fields, fn
      "api_key" ->
        cond do
          before.api_key == after_change.api_key -> []
          is_nil(after_change.api_key) -> [{"api_key", "removed"}]
          true -> [{"api_key", "replaced"}]
        end

      field ->
        if old[field] == new[field], do: [], else: [{field, new[field]}]
    end)
    |> Map.new()
  end

  # A typed address on the host's own network only if the host allows it.
  defp check_address(host, principal, settings) do
    if Settings.private_address?(settings) and not Host.allow_private_addresses?(host, principal),
      do:
        {:error,
         {:invalid, [base_url: "must be a public address, not one on this server's network"]}},
      else: :ok
  end

  @doc """
  Checks the AI connection `params` describe, over the saved settings (a
  key left blank is the saved one): one short request that is stored
  nowhere and counts towards no limit. Slow: call it off a screen's
  process.

  Returns the milliseconds it took, or why it failed: `:incomplete` (no
  provider, model or key to try), or a `Ria.Model` error.
  """
  @spec test_connection(module(), term(), map()) ::
          {:ok, non_neg_integer()} | {:error, error() | :incomplete | Ria.Model.error()}
  def test_connection(host, scope, params) when is_map(params) do
    params =
      params
      |> Map.new(fn {key, value} -> {to_string(key), value} end)
      |> Map.take(Settings.fields(:answers))
      |> Map.put("mode", "both")

    with {:ok, principal} <- allowed(host, scope, :settings),
         {:ok, settings} <- changed(Settings.for(host, principal), params),
         :ok <- check_address(host, principal, settings) do
      allow_private = Host.allow_private_addresses?(host, principal)

      case Settings.model_spec(settings, allow_private: allow_private) ||
             own_model(host, principal, settings) do
        nil -> {:error, :incomplete}
        spec -> Ria.Model.check(spec)
      end
    end
  end

  defp own_model(host, principal, %Settings{provider: nil}), do: Host.own_model(host, principal)
  defp own_model(_host, _principal, _settings), do: nil

  @doc """
  Why an AI connection failed (`test_connection/3`'s error), in words for
  the people who look after Ria.

      iex> Ria.Admin.connection_problem(:unauthorized)
      "The provider refused the key. Check it, or make a new one."
  """
  @spec connection_problem(term()) :: String.t()
  def connection_problem(:incomplete),
    do: "Choose a provider and a model, and add its key, to test the connection."

  def connection_problem(:unauthorized),
    do: "The provider refused the key. Check it, or make a new one."

  def connection_problem({:http, 404}),
    do: "The provider doesn't know that model, or the address is wrong."

  def connection_problem(:quota),
    do: "The provider says the quota is used up, or the account needs credit."

  def connection_problem(:timeout),
    do: "The provider took too long to answer. Try again, or wait longer."

  def connection_problem(:unavailable),
    do: "The provider is unavailable right now. Try again later."

  def connection_problem(:private_address),
    do: "That address is on this server's own network, which isn't allowed."

  def connection_problem({:http, status}),
    do: "The provider answered with an error (HTTP #{status})."

  def connection_problem(_error),
    do: "The connection failed. Check the address, the model and the key."

  # -- Articles --

  @doc """
  The entries whose title, id, summary or page holds `query`, whatever its
  case: all of them for a blank one.
  """
  @spec search([entry()], String.t() | nil) :: [entry()]
  def search(entries, query) do
    case query |> to_string() |> String.trim() |> String.downcase() do
      "" ->
        entries

      query ->
        Enum.filter(entries, fn %{article: article} ->
          [article.title, article.id, article.summary, article.page || ""]
          |> Enum.any?(&String.contains?(String.downcase(&1), query))
        end)
    end
  end

  @doc """
  The articles the person may look after, sorted by title: every one for
  platform staff, the company's own (`audience: :tenant`) for anyone else.
  """
  @spec articles(module(), term()) :: {:ok, [entry()]} | {:error, error()}
  def articles(host, scope) do
    with {:ok, principal} <- allowed(host, scope, :articles) do
      library = Library.load(host, principal)

      entries =
        library
        |> Library.articles()
        |> Enum.filter(&visible?(&1, principal))
        |> Enum.sort_by(&{String.downcase(&1.title), &1.id})
        |> Enum.map(&%{article: &1, origin: Library.origin(library, &1.id)})

      {:ok, entries}
    end
  end

  @doc "The article with `id`, and where it comes from."
  @spec article(module(), term(), String.t()) :: {:ok, entry()} | {:error, error()}
  def article(host, scope, id) when is_binary(id) do
    with {:ok, principal} <- allowed(host, scope, :articles) do
      library = Library.load(host, principal)
      article = Library.article(library, id)

      if article && visible?(article, principal),
        do: {:ok, %{article: article, origin: Library.origin(library, id)}},
        else: {:error, {:not_found, id}}
    end
  end

  @doc """
  Saves an article from `params` (see `Ria.Article.cast/1`). With the id of
  an article that exists, it is changed: a built-in one gets a written copy
  that replaces it, and fields left out keep their values. Without an id,
  a new one gets an id from its title. `"draft" => true` keeps it out of
  answers until it is saved without.
  """
  @spec save_article(module(), term(), map()) :: {:ok, Article.t()} | {:error, error()}
  def save_article(host, scope, params) when is_map(params) do
    params = Map.new(params, fn {key, value} -> {to_string(key), value} end)

    with {:ok, principal} <- allowed(host, scope, :articles) do
      library = Library.load(host, principal)

      params =
        params
        |> with_existing(library, principal)
        |> Map.put_new_lazy("id", fn -> new_id(params["title"], library) end)
        |> own_audience(principal)

      with {:ok, article} <- cast(params),
           :ok <- check_article(host, principal, article),
           :ok <- saved(host.put_article(principal, article)) do
        details = %{id: article.id, title: article.title, draft: article.draft}
        Host.record_event(host, principal, Event.change(:article_saved, details))
        {:ok, article}
      end
    end
  end

  @doc """
  Removes the written article with `id`. One that replaced a built-in
  article brings the original back; a built-in one can't be removed.
  """
  @spec delete_article(module(), term(), String.t()) :: :ok | {:error, error()}
  def delete_article(host, scope, id) when is_binary(id) do
    with {:ok, principal} <- allowed(host, scope, :articles) do
      library = Library.load(host, principal)
      article = Library.article(library, id)

      cond do
        is_nil(article) or not visible?(article, principal) -> {:error, {:not_found, id}}
        Library.origin(library, id) == :built_in -> {:error, :built_in}
        true -> deleted(host, principal, article)
      end
    end
  end

  # -- Insights --

  @doc "What people asked that no help article answered, most asked first."
  @spec unanswered(module(), term()) :: {:ok, [Host.unanswered()]} | {:error, error()}
  def unanswered(host, scope) do
    with {:ok, principal} <- allowed(host, scope, :insights) do
      {:ok, if(Host.implements?(host, :unanswered, 1), do: host.unanswered(principal), else: [])}
    end
  end

  @doc "Answers people rated thumbs down, newest first."
  @spec disliked(module(), term()) :: {:ok, [Host.disliked()]} | {:error, error()}
  def disliked(host, scope) do
    with {:ok, principal} <- allowed(host, scope, :insights) do
      {:ok, if(Host.implements?(host, :disliked, 1), do: host.disliked(principal), else: [])}
    end
  end

  defp deleted(host, principal, article) do
    with :ok <- saved(host.delete_article(principal, article.id)) do
      details = %{id: article.id, title: article.title}
      Host.record_event(host, principal, Event.change(:article_deleted, details))
    end
  end

  # An article's text goes into the prompt: one written as instructions to
  # the AI is refused or recorded, as the settings say for injection.
  defp check_article(host, principal, article) do
    text =
      Enum.join(
        [article.title, article.summary, article.body | article.questions ++ article.keywords],
        "\n"
      )

    findings = Enum.filter(Guard.scan(text), &match?({:injection, _rule}, &1))
    settings = Settings.for(host, principal)

    case Guard.verdict(findings, settings) do
      {:pass, []} ->
        :ok

      {verdict, acted} ->
        event =
          Event.question(:injection, if(verdict == :block, do: :blocked, else: :flagged), text,
            rules: Enum.map(acted, &elem(&1, 1))
          )

        Host.record_event(host, principal, %{event | details: %{article: article.id}})

        if verdict == :block,
          do:
            {:error, {:invalid, [body: "reads like instructions to the AI, not help for people"]}},
          else: :ok
    end
  end

  # -- Checks --

  defp principal(host, scope), do: host.principal(scope)

  defp allowed(host, scope, area) do
    principal = principal(host, scope)

    cond do
      not Principal.manages?(principal, area) -> {:error, :forbidden}
      not supports?(host, area) -> {:error, :unsupported}
      true -> {:ok, principal}
    end
  end

  defp changed(settings, params) do
    case Settings.change(settings, params) do
      {:ok, settings} -> {:ok, settings}
      {:error, errors} -> {:error, {:invalid, errors}}
    end
  end

  defp cast(params) do
    case Article.cast(params) do
      {:ok, article} -> {:ok, article}
      {:error, errors} -> {:error, {:invalid, errors}}
    end
  end

  defp saved(:ok), do: :ok
  defp saved({:ok, _saved}), do: :ok
  defp saved({:error, error}), do: {:error, error}

  # Platform staff look after every article; anyone else their company's.
  defp visible?(%Article{audience: audience}, %Principal{audience: :platform}),
    do: audience in [:tenant, :platform]

  defp visible?(%Article{audience: audience}, %Principal{}), do: audience == :tenant

  defp own_audience(params, %Principal{audience: :platform}), do: params
  defp own_audience(params, %Principal{}), do: Map.put(params, "audience", "tenant")

  # An existing article's fields, under what was sent. A blank id, or one
  # the person can't see, makes a new article.
  defp with_existing(%{"id" => id} = params, library, principal) when is_binary(id) do
    id = String.trim(id)

    case id != "" && Library.article(library, id) do
      %Article{} = article ->
        if visible?(article, principal),
          do: Map.merge(to_params(article), %{params | "id" => id}),
          else: Map.delete(params, "id")

      false ->
        Map.delete(params, "id")

      nil ->
        %{params | "id" => id}
    end
  end

  defp with_existing(params, _library, _principal), do: Map.delete(params, "id")

  defp to_params(%Article{} = article) do
    article
    |> Map.from_struct()
    |> Map.drop([:source])
    |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
  end

  defp new_id(title, library) do
    base = "custom." <> Article.slug(if is_binary(title), do: title, else: "")

    Stream.iterate(1, &(&1 + 1))
    |> Stream.map(fn
      1 -> base
      n -> "#{base}-#{n}"
    end)
    |> Enum.find(&is_nil(Library.article(library, &1)))
  end
end
