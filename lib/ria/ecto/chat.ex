if Code.ensure_loaded?(Ecto) do
  defmodule Ria.Ecto.Chat do
    @moduledoc """
    Keeping conversations with a person (`Ria.Chat`) in the host's database,
    for `c:Ria.Host.open_chat/2`, `c:Ria.Host.chats/2`, `c:Ria.Host.chat/2`,
    `c:Ria.Host.post_chat/3` and `c:Ria.Host.close_chat/2`. Compiled only
    when the host has `ecto`.

    Two tables, both the host's, with its own primary keys, owner columns
    and `timestamps/1`: one for conversations, one for their messages.

        defmodule App.Ria.Conversation do
          use Ecto.Schema
          import Ria.Ecto.Chat, only: [conversation_fields: 0]

          @primary_key {:id, :binary_id, autogenerate: true}
          @foreign_key_type :binary_id

          schema "ria_conversations" do
            field :tenant_id, :binary_id
            belongs_to :user, App.Accounts.User
            belongs_to :agent, App.Accounts.User
            has_many :messages, App.Ria.Message
            conversation_fields()
            timestamps(type: :utc_datetime_usec)
          end
        end

        defmodule App.Ria.Message do
          use Ecto.Schema
          import Ria.Ecto.Chat, only: [message_fields: 0]

          @primary_key {:id, :binary_id, autogenerate: true}
          @foreign_key_type :binary_id

          schema "ria_messages" do
            belongs_to :conversation, App.Ria.Conversation
            belongs_to :user, App.Accounts.User
            message_fields()
            timestamps(type: :utc_datetime_usec)
          end
        end

    Then, in the host's context:

        # c:Ria.Host.open_chat/2
        Repo.transaction(fn ->
          row =
            %App.Ria.Conversation{tenant_id: tenant_id, user_id: user_id}
            |> Ria.Ecto.Chat.conversation_changeset(conversation)
            |> Repo.insert!()

          for message <- conversation.messages do
            %App.Ria.Message{conversation_id: row.id, user_id: user_id}
            |> Ria.Ecto.Chat.message_changeset(message)
            |> Repo.insert!()
          end

          Ria.Ecto.Chat.to_conversation(row)
        end)

        # c:Ria.Host.chats/2, the inbox: the company's, waiting ones first
        App.Ria.Conversation
        |> where(tenant_id: ^tenant_id)
        |> Ria.Ecto.Chat.waiting_first()
        |> preload([:user, :agent])
        |> Repo.all()
        |> Enum.map(&Ria.Ecto.Chat.to_conversation(&1, user: &1.user.name))

        # c:Ria.Host.post_chat/3: the message, and who owes a reply
        Repo.transaction(fn ->
          conversation = Repo.get_by!(App.Ria.Conversation, id: id, tenant_id: tenant_id)

          row =
            %App.Ria.Message{conversation_id: id, user_id: user_id}
            |> Ria.Ecto.Chat.message_changeset(message)
            |> Repo.insert!()

          conversation |> Ria.Ecto.Chat.posted_changeset(message) |> Repo.update!()
          Ria.Ecto.Chat.to_message(row)
        end)

        # c:Ria.Host.close_chat/2
        conversation |> Ria.Ecto.Chat.close_changeset() |> Repo.update()

    The person sees only their own conversations, and only the people who
    answer for support see the rest: the host's queries narrow them, as
    `Ria.Chat` checks. The tables come from `Ria.Ecto.Migration`
    (`for: :conversations` and `for: :messages`). Nothing here touches a
    Repo.
    """

    import Ecto.Changeset
    import Ecto.Query, only: [order_by: 3]

    alias Ria.Chat.Conversation
    alias Ria.Chat.Message

    @doc """
    Ria's fields for the conversations' schema: `:status`, `:subject`,
    `:page`, `:transcript` (what the person asked Ria first), `:waiting`
    (whether support owes a reply) and `:last_message_at`.
    """
    defmacro conversation_fields do
      quote do
        field(:status, Ecto.Enum, values: [:open, :closed], default: :open)
        field(:subject, :string)
        field(:page, :string)
        field(:transcript, {:array, :map}, default: [])
        field(:waiting, :boolean, default: true)
        field(:last_message_at, :utc_datetime_usec)
      end
    end

    @doc """
    Ria's fields for the messages' schema: `:from` (`:user`, `:agent` or
    `:system`, in a `sender` column, as SQL keeps `from` for itself),
    `:author`, as the host names them when it posts (or `nil`, to name them
    from its own column when it reads), and `:body`.
    """
    defmacro message_fields do
      quote do
        field(:from, Ecto.Enum, values: [:user, :agent, :system], source: :sender)
        field(:author, :string)
        field(:body, :string)
      end
    end

    @doc """
    A changeset keeping a new `conversation` (`c:Ria.Host.open_chat/2`) in
    `row`: open, waiting for support. Its messages go in with
    `message_changeset/2`.
    """
    @spec conversation_changeset(Ecto.Schema.t(), Conversation.t()) :: Ecto.Changeset.t()
    def conversation_changeset(row, %Conversation{} = conversation) do
      transcript =
        Enum.map(conversation.transcript, fn turn ->
          %{"question" => turn[:question], "answer" => turn[:answer]}
        end)

      row
      |> change(
        status: :open,
        subject: conversation.subject,
        page: conversation.page,
        transcript: transcript,
        waiting: true,
        last_message_at: last_at(conversation.messages)
      )
      |> validate_required([:subject])
    end

    @doc """
    A changeset keeping `message` in `row`, a new row of the host's messages
    with its conversation and writer already set.
    """
    @spec message_changeset(Ecto.Schema.t(), Message.t()) :: Ecto.Changeset.t()
    def message_changeset(row, %Message{} = message) do
      row
      |> cast(Map.take(Map.from_struct(message), [:from, :author, :body]), [:from, :author, :body])
      |> validate_required([:from, :body])
      |> validate_length(:body, max: Ria.Chat.max_body())
    end

    @doc """
    A changeset marking the conversation in `row` after `message`: support
    owes a reply when the person wrote last.
    """
    @spec posted_changeset(Ecto.Schema.t(), Message.t()) :: Ecto.Changeset.t()
    def posted_changeset(row, %Message{} = message) do
      change(row, waiting: message.from == :user, last_message_at: last_at([message]))
    end

    @doc "A changeset ending the conversation in `row`."
    @spec close_changeset(Ecto.Schema.t()) :: Ecto.Changeset.t()
    def close_changeset(row), do: change(row, status: :closed, waiting: false)

    @doc """
    The conversation `row` keeps. Options:

      * `:messages`: its messages, as `to_message/2` gives them, oldest
        first; default none.
      * `:user`, `:agent`: who started it and who answers it, as the host
        names them.
    """
    @spec to_conversation(Ecto.Schema.t(), keyword()) :: Conversation.t()
    def to_conversation(row, opts \\ []) do
      %Conversation{
        id: row.id,
        status: row.status,
        subject: row.subject,
        page: row.page,
        transcript: Enum.map(row.transcript || [], &turn/1),
        messages: Keyword.get(opts, :messages, []),
        user: opts[:user],
        agent: opts[:agent],
        waiting: row.status == :open and row.waiting == true,
        updated_at: row.last_message_at || Map.get(row, :updated_at)
      }
    end

    @doc """
    The message `row` keeps, written by `author` as the host names them,
    or by the author kept with it.
    """
    @spec to_message(Ecto.Schema.t(), String.t() | nil) :: Message.t()
    def to_message(row, author \\ nil) do
      %Message{
        id: row.id,
        conversation_id: Map.get(row, :conversation_id),
        from: row.from,
        author: author || row.author,
        body: row.body,
        at: Map.get(row, :inserted_at)
      }
    end

    @doc "The conversations in `queryable`, the latest message first."
    @spec newest_first(Ecto.Queryable.t()) :: Ecto.Query.t()
    def newest_first(queryable), do: order_by(queryable, [c], desc: c.last_message_at)

    @doc """
    The conversations in `queryable` that wait for support first, then the
    rest, the latest message first in each.
    """
    @spec waiting_first(Ecto.Queryable.t()) :: Ecto.Query.t()
    def waiting_first(queryable),
      do: order_by(queryable, [c], desc: c.waiting, desc: c.last_message_at)

    defp turn(turn) when is_map(turn) do
      %{
        question: turn["question"] || turn[:question],
        answer: turn["answer"] || turn[:answer]
      }
    end

    # The time of the last message, as a :utc_datetime_usec field keeps it.
    defp last_at(messages) do
      at =
        case Enum.find_value(Enum.reverse(messages), & &1.at) do
          %DateTime{} = at -> DateTime.shift_zone!(at, "Etc/UTC")
          %NaiveDateTime{} = at -> DateTime.from_naive!(at, "Etc/UTC")
          nil -> DateTime.utc_now()
        end

      {microsecond, _precision} = at.microsecond
      %{at | microsecond: {microsecond, 6}}
    end
  end
end
