defmodule Ria.Host do
  @moduledoc """
  The behaviour a host system implements to plug Ria in.

  Ria asks the host, on every question, who the user is and what they may
  do. It never keeps its own idea of a user's access, so a role change takes
  effect on the next question.

      defmodule App.Ria.Host do
        @behaviour Ria.Host

        @impl true
        def profile, do: ...           # a Ria.Profile

        @impl true
        def knowledge, do: App.Ria.Knowledge

        @impl true
        def principal(scope), do: ... # a Ria.Principal from the live scope
        ...
      end

  Six callbacks are required: `c:profile/0`, `c:knowledge/0`,
  `c:principal/1`, `c:access/2`, `c:pages/1` and `c:store_turn/2`. The rest
  are optional, and Ria does without what a host leaves out:

    * `c:model/1`, `c:within_limits?/1`: the host's own model and limit
      (default: no model, so articles answer; and no limit).
    * `c:settings/1`, `c:put_settings/2`: keep Ria's settings
      (`Ria.Settings`), so the people who look after Ria can choose how it
      answers (help articles, an AI or both) and bring their own AI
      provider and key, from the drawer. Without them the settings can't be
      changed and `%Ria.Settings{}` applies.
    * `c:articles/1`, `c:put_article/2`, `c:delete_article/2`: keep the
      help articles written in the drawer (`Ria.Library`). Without them only
      the compiled pack answers.
    * `c:ai_answers_today/1`: the person's AI answers in the last 24 hours,
      so the settings' daily limit applies.
    * `c:unanswered/1`, `c:disliked/1`: what people asked that the help
      couldn't answer, and the answers they found unhelpful, for the people
      who look after the help.
    * `c:rate_turn/4`: keeps a thumbs up or down (the HTTP API's ratings;
      the drawer's too, unless it has its own).
    * `c:record_event/2`, `c:events/1`, `c:flags_today/1`: keep what
      `Ria.Guard` blocked or flagged and the changes made to Ria
      (`Ria.Event`), alert whoever should know, and count a person's
      flagged questions for the settings' lockout.
    * `c:allow_private_addresses?/1`: let the settings use an AI on the
      host's own network. Default: no.
    * `c:open_chat/2`, `c:chats/2`, `c:chat/2`, `c:post_chat/3`,
      `c:close_chat/2`: keep conversations with a person (`Ria.Chat`).
      All five, or the chat isn't offered.

  ## Who looks after Ria

  `Ria.Principal`'s `:manages` says which parts of Ria a person may look
  after: `:settings`, `:articles`, `:insights`, `:security` and `:support`
  (answering conversations). Everyone else only asks. Ria checks it on
  every action (`Ria.Admin`, `Ria.Chat`), whatever a screen sends, and a
  part is offered only when the host keeps what it needs (above).

  Stored settings, articles and turns are the host's, in its own tenancy:
  `c:settings/1` and `c:articles/1` get the principal, so a host serving
  many companies keeps each company's apart. `Ria.Ecto` has the columns,
  changesets and queries for a host with Ecto.

  ## Access

  `c:access/2` answers whether the user may do what an article describes:

    * `:ok`: they may; Ria can give the steps.
    * `{:switch_branch, branches}`: they may, but only in these other
      branches; Ria gives the steps and says to switch branch first.
    * `{:denied, {:missing, needed, roles}}`: they may not, for want of
      `needed`, which `roles` have.
    * `{:denied, {:module_disabled, module}}`: the company doesn't have the
      module.

  For a denial Ria gives no steps, and tells the user only to ask their
  administrator: the reason (what is missing, which roles have it) is for
  the host's own use, and never reaches the model or the screen.
  """

  require Logger

  @type denial :: {:missing, [String.t()], [String.t()]} | {:module_disabled, String.t()}
  @type access :: :ok | {:switch_branch, [String.t()]} | {:denied, denial()}

  @typedoc """
  A question people asked that no help article answered (`Ria.Turn`'s
  `:gap`): its text, the page it was asked on, how often and when last.
  """
  @type unanswered :: %{
          required(:question) => String.t(),
          optional(:page) => String.t() | nil,
          optional(:count) => pos_integer(),
          optional(:last_asked) => DateTime.t() | NaiveDateTime.t() | nil
        }

  @typedoc "An answer someone rated thumbs down, with what they said was wrong."
  @type disliked :: %{
          required(:question) => String.t(),
          optional(:answer) => String.t() | nil,
          optional(:comment) => String.t() | nil,
          optional(:page) => String.t() | nil,
          optional(:rated_at) => DateTime.t() | NaiveDateTime.t() | nil
        }

  @type result :: :ok | {:ok, term()} | {:error, term()}

  @doc "How the host describes itself, and where Ria's scope ends."
  @callback profile() :: Ria.Profile.t()

  @doc "The module holding the host's help articles (`use Ria.Knowledge`)."
  @callback knowledge() :: module()

  @doc "The user behind `scope`, the host's own session value."
  @callback principal(scope :: term()) :: Ria.Principal.t()

  @doc "Whether the user may do what `article` describes (see Access)."
  @callback access(Ria.Principal.t(), Ria.Article.t()) :: access()

  @doc "The pages the user can open."
  @callback pages(Ria.Principal.t()) :: [Ria.Page.t()]

  @doc """
  Keeps a question and its outcome. Return `{:ok, id}` to have the answer
  carry the id (`Ria.Answer`'s `:turn_id`), so the screen can, say, rate the
  answer later.
  """
  @callback store_turn(Ria.Principal.t(), Ria.Turn.t()) :: :ok | {:ok, term()}

  @doc """
  The host's own model, as `{connector, options}` (see `Ria.Model`), or
  `nil`. Used when the settings name no provider (`Ria.Settings`). Default:
  `nil`, so the articles answer until a provider is chosen.

  Add `local: true` to the options when the model runs on the host's own
  servers: the drawer then doesn't warn that questions leave them.
  """
  @callback model(Ria.Principal.t()) :: Ria.Model.spec() | nil

  @doc """
  Whether the user may have another AI answer now. When not, Ria shows
  articles instead. Default: `true`.
  """
  @callback within_limits?(Ria.Principal.t()) :: boolean()

  @doc """
  Ria's saved settings for the person's company (or the whole system), or
  `nil` when none were saved. The key comes back as it was saved, ready to
  use: keep it encrypted at rest.
  """
  @callback settings(Ria.Principal.t()) :: Ria.Settings.t() | nil

  @doc "Saves `settings` for the person's company (or the whole system)."
  @callback put_settings(Ria.Principal.t(), Ria.Settings.t()) :: result()

  @doc """
  The help articles written in the drawer for the person's company, drafts
  included. One with a compiled article's id replaces it.
  """
  @callback articles(Ria.Principal.t()) :: [Ria.Article.t()]

  @doc "Saves `article`, new or replacing the one with its id."
  @callback put_article(Ria.Principal.t(), Ria.Article.t()) :: result()

  @doc "Removes the written article with `id`; a built-in one it replaced comes back."
  @callback delete_article(Ria.Principal.t(), id :: String.t()) :: result()

  @doc """
  How many AI answers the person had in the last 24 hours, failed ones
  included (`Ria.Ecto.Turn.model_answers_since/2` counts them).
  """
  @callback ai_answers_today(Ria.Principal.t()) :: non_neg_integer()

  @doc "Recent questions no help article answered, most asked first."
  @callback unanswered(Ria.Principal.t()) :: [unanswered()]

  @doc "Recent answers people rated thumbs down, newest first."
  @callback disliked(Ria.Principal.t()) :: [disliked()]

  @doc """
  Keeps the person's thumbs up (`1`) or down (`-1`) on the turn stored as
  `turn_id` (a string), with what was wrong (`comment`, or `nil`). The
  host checks the turn is the person's own.
  """
  @callback rate_turn(Ria.Principal.t(), turn_id :: String.t(), 1 | -1, String.t() | nil) ::
              result()

  @doc """
  Keeps `event` (`Ria.Event`): a question the guard blocked or flagged, or
  a change to Ria, by the person behind `principal`. This is where to alert
  the people who should know: the company's administrators, a security
  channel. Ria logs an error and carries on.
  """
  @callback record_event(Ria.Principal.t(), Ria.Event.t()) :: result()

  @doc """
  Recent events for the people who look after Ria's security, newest
  first, with `:user` set to who did it, as the host names them.
  """
  @callback events(Ria.Principal.t()) :: [Ria.Event.t()]

  @doc """
  How many of the person's questions the guard blocked or flagged in the
  last 24 hours (`Ria.Event.question_kinds/0`), for the settings' lockout.
  """
  @callback flags_today(Ria.Principal.t()) :: non_neg_integer()

  @doc """
  Whether the settings may name an AI at an address on a private network
  (`Ria.Guard.private_address?/1`), such as a model server in the host's
  own data centre. Default: `false`, so nobody can make the server call its
  own network through the settings. A host serving many companies should
  allow it, if at all, for its own staff only.
  """
  @callback allow_private_addresses?(Ria.Principal.t()) :: boolean()

  @doc """
  Keeps a new conversation with a person (`Ria.Chat`), holding its first
  message, and gives it to whoever answers for support. Returns it with
  its id.
  """
  @callback open_chat(Ria.Principal.t(), Ria.Chat.Conversation.t()) ::
              {:ok, Ria.Chat.Conversation.t()} | {:error, term()}

  @doc """
  The person's conversations: `:own`, the ones they started, newest first;
  `:inbox`, the ones they answer for support, waiting ones first. Messages
  may be left out.
  """
  @callback chats(Ria.Principal.t(), :own | :inbox) :: [Ria.Chat.Conversation.t()]

  @doc """
  The conversation with `id`, with its messages, oldest first, if the
  person may see it: their own, or one they answer for support.
  """
  @callback chat(Ria.Principal.t(), id :: term()) ::
              {:ok, Ria.Chat.Conversation.t()} | {:error, term()}

  @doc "Adds `message` to the conversation with `id`, and tells the other side."
  @callback post_chat(Ria.Principal.t(), id :: term(), Ria.Chat.Message.t()) ::
              {:ok, Ria.Chat.Message.t()} | {:error, term()}

  @doc "Ends the conversation with `id`."
  @callback close_chat(Ria.Principal.t(), id :: term()) :: result()

  @optional_callbacks model: 1,
                      within_limits?: 1,
                      settings: 1,
                      put_settings: 2,
                      articles: 1,
                      put_article: 2,
                      delete_article: 2,
                      ai_answers_today: 1,
                      unanswered: 1,
                      disliked: 1,
                      rate_turn: 4,
                      record_event: 2,
                      events: 1,
                      flags_today: 1,
                      allow_private_addresses?: 1,
                      open_chat: 2,
                      chats: 2,
                      chat: 2,
                      post_chat: 3,
                      close_chat: 2

  @doc "Whether `host` implements the callback `name/arity`."
  @spec implements?(module(), atom(), arity()) :: boolean()
  def implements?(host, name, arity) when is_atom(host) and is_atom(name) do
    Code.ensure_loaded?(host) and function_exported?(host, name, arity)
  end

  @doc false
  @spec own_model(module(), Ria.Principal.t()) :: Ria.Model.spec() | nil
  def own_model(host, principal),
    do: if(implements?(host, :model, 1), do: host.model(principal))

  @doc false
  @spec within_limits?(module(), Ria.Principal.t()) :: boolean()
  def within_limits?(host, principal),
    do: if(implements?(host, :within_limits?, 1), do: host.within_limits?(principal), else: true)

  @doc false
  @spec saved_settings(module(), Ria.Principal.t()) :: Ria.Settings.t() | nil
  def saved_settings(host, principal),
    do: if(implements?(host, :settings, 1), do: host.settings(principal))

  @doc false
  @spec written_articles(module(), Ria.Principal.t()) :: [Ria.Article.t()]
  def written_articles(host, principal),
    do: if(implements?(host, :articles, 1), do: host.articles(principal), else: [])

  @doc false
  @spec allow_private_addresses?(module(), Ria.Principal.t()) :: boolean()
  def allow_private_addresses?(host, principal) do
    implements?(host, :allow_private_addresses?, 1) and
      host.allow_private_addresses?(principal) == true
  end

  @doc false
  @spec flags_today(module(), Ria.Principal.t()) :: non_neg_integer() | nil
  def flags_today(host, principal),
    do: if(implements?(host, :flags_today, 1), do: host.flags_today(principal))

  @doc false
  # Never fails the question or the change it records: a host that can't
  # keep an event logs it, and Ria carries on.
  @spec record_event(module(), Ria.Principal.t(), Ria.Event.t()) :: :ok
  def record_event(host, principal, %Ria.Event{} = event) do
    if implements?(host, :record_event, 2) do
      case host.record_event(principal, event) do
        :ok ->
          :ok

        {:ok, _kept} ->
          :ok

        other ->
          Logger.error("Ria: the host didn't keep a #{event.kind} event: #{inspect(other)}")
      end
    else
      Logger.warning("Ria: #{event.kind} event (#{event.action}), and the host keeps no events")
    end

    :ok
  end
end
