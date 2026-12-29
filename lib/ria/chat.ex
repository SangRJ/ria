defmodule Ria.Chat do
  @moduledoc """
  Conversations with a person: when Ria can't help, or someone would rather
  ask a person, they write to the system's support team without leaving
  the help. The people who answer for support (`Ria.Principal`'s
  `:support`) see the conversations waiting and reply, in the drawer or in
  the host's own support tool. So a system that has a chat widget can let
  Ria do both jobs.

  The host keeps the conversations and decides who answers them
  (`c:Ria.Host.open_chat/2`, `c:Ria.Host.chats/2`, `c:Ria.Host.chat/2`,
  `c:Ria.Host.post_chat/3`, `c:Ria.Host.close_chat/2`): it may route them
  to its help desk, e-mail its agents, and must keep each company's apart.
  Ria checks access too: a person reaches only their own conversations,
  unless they answer for support.

  The people who look after Ria can turn the chat off (`Ria.Settings`'s
  `:human_chat`) and add a line shown above it (`:chat_note`), such as
  when someone answers.

  A new conversation carries the person's recent questions to Ria and its
  answers (`Ria.Chat.Conversation`'s `:transcript`), so they needn't repeat
  themselves. Messages are plain text: screens show them escaped, line
  breaks kept.
  """

  alias Ria.Chat.Conversation
  alias Ria.Chat.Message
  alias Ria.Host
  alias Ria.Principal
  alias Ria.Settings

  @max_body 4_000
  @max_subject 120
  @max_transcript 10
  @max_answer 2_000

  @callbacks [open_chat: 2, chats: 2, chat: 2, post_chat: 3, close_chat: 2]

  @type error ::
          :unavailable
          | :forbidden
          | :blank
          | :too_long
          | :closed
          | {:not_found, term()}
          | term()

  @doc "The longest message, in characters."
  @spec max_body() :: pos_integer()
  def max_body, do: @max_body

  @doc "Whether `host` keeps conversations: it implements every chat callback."
  @spec supported?(module()) :: boolean()
  def supported?(host),
    do: Enum.all?(@callbacks, fn {name, arity} -> Host.implements?(host, name, arity) end)

  @doc """
  Whether the person behind `principal` may write to a person: the host
  keeps conversations and the settings haven't turned them off.
  """
  @spec available?(module(), Principal.t()) :: boolean()
  def available?(host, %Principal{} = principal),
    do: supported?(host) and Settings.for(host, principal).human_chat

  @doc "Whether the person answers conversations for support."
  @spec agent?(module(), Principal.t()) :: boolean()
  def agent?(host, %Principal{} = principal),
    do: supported?(host) and Principal.manages?(principal, :support)

  @doc """
  Starts a conversation with `body`, the person's first message.

  Options:

    * `:history`: the person's conversation with Ria, as `Ria.ask/4` takes
      it; its last #{@max_transcript} turns go with the conversation.
    * `:page`: the route of the page they are on.
  """
  @spec open(module(), term(), String.t(), keyword()) ::
          {:ok, Conversation.t()} | {:error, error()}
  def open(host, scope, body, opts \\ []) do
    principal = host.principal(scope)

    with :ok <- check_available(host, principal),
         {:ok, body} <- check_body(body) do
      conversation = %Conversation{
        status: :open,
        subject: subject(body),
        page: opts[:page],
        transcript: transcript(Keyword.get(opts, :history, [])),
        messages: [%Message{from: :user, body: body, at: DateTime.utc_now()}]
      }

      host.open_chat(principal, conversation)
    end
  end

  @doc "The person's own conversations, newest first."
  @spec own(module(), term()) :: {:ok, [Conversation.t()]} | {:error, error()}
  def own(host, scope) do
    principal = host.principal(scope)

    with :ok <- check_available(host, principal) do
      {:ok, host.chats(principal, :own)}
    end
  end

  @doc "The conversations the person answers for support: waiting ones first."
  @spec inbox(module(), term()) :: {:ok, [Conversation.t()]} | {:error, error()}
  def inbox(host, scope) do
    principal = host.principal(scope)

    if agent?(host, principal),
      do: {:ok, host.chats(principal, :inbox)},
      else: {:error, :forbidden}
  end

  @doc "The conversation with `id`, its messages oldest first."
  @spec get(module(), term(), term()) :: {:ok, Conversation.t()} | {:error, error()}
  def get(host, scope, id) do
    principal = host.principal(scope)

    with {:ok, _role} <- role(host, principal, id) do
      host.chat(principal, id)
    end
  end

  @doc """
  Adds `body` to the conversation with `id`, from the person if it is
  their own, or from support if they answer for it.
  """
  @spec post(module(), term(), term(), String.t()) :: {:ok, Message.t()} | {:error, error()}
  def post(host, scope, id, body) do
    principal = host.principal(scope)

    with {:ok, role} <- role(host, principal, id),
         {:ok, body} <- check_body(body),
         {:ok, %Conversation{status: :open}} <- open_conversation(host, principal, id) do
      message = %Message{conversation_id: id, from: role, body: body, at: DateTime.utc_now()}
      host.post_chat(principal, id, message)
    end
  end

  @doc "Ends the conversation with `id`: the person's own, or one they answer."
  @spec close(module(), term(), term()) :: :ok | {:error, error()}
  def close(host, scope, id) do
    principal = host.principal(scope)

    with {:ok, _role} <- role(host, principal, id) do
      case host.close_chat(principal, id) do
        :ok -> :ok
        {:ok, _closed} -> :ok
        {:error, error} -> {:error, error}
      end
    end
  end

  # -- Checks --

  defp check_available(host, principal) do
    if available?(host, principal), do: :ok, else: {:error, :unavailable}
  end

  # The person writes as themselves in their own conversation, and as
  # support in any other they may answer.
  defp role(host, principal, id) do
    cond do
      not supported?(host) ->
        {:error, :unavailable}

      Enum.any?(host.chats(principal, :own), &(&1.id == id)) ->
        {:ok, :user}

      Principal.manages?(principal, :support) ->
        {:ok, :agent}

      true ->
        {:error, {:not_found, id}}
    end
  end

  defp open_conversation(host, principal, id) do
    case host.chat(principal, id) do
      {:ok, %Conversation{status: :open}} = open -> open
      {:ok, %Conversation{}} -> {:error, :closed}
      {:error, error} -> {:error, error}
    end
  end

  defp check_body(body) when is_binary(body) do
    body = body |> String.replace("\r\n", "\n") |> String.trim()

    cond do
      body == "" -> {:error, :blank}
      String.length(body) > @max_body -> {:error, :too_long}
      true -> {:ok, body}
    end
  end

  defp check_body(_body), do: {:error, :blank}

  defp subject(body) do
    line = body |> String.split("\n", parts: 2) |> hd() |> String.trim()

    if String.length(line) > @max_subject,
      do: String.slice(line, 0, @max_subject - 3) <> "...",
      else: line
  end

  # What the person asked Ria and what it said; articles only, when there
  # was no written answer.
  defp transcript(history) do
    history
    |> Enum.take(-@max_transcript)
    |> Enum.map(fn turn ->
      %{
        question: Map.get(turn, :question),
        answer: turn |> Map.get(:answer) |> clip()
      }
    end)
    |> Enum.filter(&is_binary(&1.question))
  end

  defp clip(nil), do: nil

  defp clip(text) when is_binary(text) do
    if String.length(text) > @max_answer,
      do: String.slice(text, 0, @max_answer) <> "...",
      else: text
  end

  defp clip(_other), do: nil
end
