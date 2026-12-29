if Code.ensure_loaded?(Ecto) do
  defmodule Ria.Ecto.Turn do
    @moduledoc """
    Keeping the questions asked of R.I.A (`Ria.Turn`) in the host's database:
    the columns, changesets and queries. Compiled only when the host has
    `ecto`.

    The host owns the schema and the table, with its own primary key, owner
    columns (its company and user, say) and `timestamps/1`; Ria adds its
    fields with `turn_fields/0`. The host's Repo runs every query, inside its
    own tenancy: nothing here touches a Repo.

        defmodule App.Ria.ChatTurn do
          use Ecto.Schema
          import Ria.Ecto.Turn, only: [turn_fields: 0]

          @primary_key {:id, :binary_id, autogenerate: true}
          @foreign_key_type :binary_id

          schema "ria_chat_turns" do
            field :tenant_id, :binary_id
            belongs_to :user, App.Accounts.User
            turn_fields()
            timestamps(type: :utc_datetime_usec)
          end
        end

    Then, in the host's context:

        # c:Ria.Host.store_turn/2
        %ChatTurn{tenant_id: scope.tenant_id, user_id: scope.user.id}
        |> Ria.Ecto.Turn.changeset(turn)
        |> Repo.insert()

        # c:Ria.Host.ai_answers_today/1 (or c:Ria.Host.within_limits?/1)
        ChatTurn
        |> Ria.Ecto.Turn.model_answers_since(DateTime.add(DateTime.utc_now(), -1, :day))
        |> where(user_id: ^user_id)
        |> Repo.aggregate(:count)

        # c:Ria.Host.unanswered/1 and c:Ria.Host.disliked/1
        month_ago = DateTime.add(DateTime.utc_now(), -30, :day)
        ChatTurn |> where(tenant_id: ^tenant_id) |> Ria.Ecto.Turn.unanswered(month_ago) |> Repo.all()
        ChatTurn |> where(tenant_id: ^tenant_id) |> Ria.Ecto.Turn.disliked(month_ago) |> Repo.all()

        # c:Ria.Host.rate_turn/4: the person's own turn only
        with %ChatTurn{} = row <- Repo.get_by(ChatTurn, id: turn_id, user_id: user_id) do
          row |> Ria.Ecto.Turn.rating_changeset(rating, comment) |> Repo.update()
        end

    The table comes from `Ria.Ecto.Migration`.
    """

    import Ecto.Changeset
    import Ecto.Query, only: [where: 3, from: 2]

    @max_comment 1_000

    @record_fields [
      :conversation_id,
      :question,
      :page,
      :mode,
      :reason,
      :answer,
      :sources,
      :gap,
      :model,
      :input_tokens,
      :output_tokens,
      :latency_ms
    ]

    @doc """
    Ria's fields, for inside the host's `schema` block:

      * `:conversation_id`, `:question`, `:page`;
      * `:mode`, `:reason`, `:answer`, `:sources`, `:gap`, as in `Ria.Turn`;
      * `:model`, `:input_tokens`, `:output_tokens`, `:latency_ms`;
      * `:rating` (`1` or `-1`), `:comment` and `:rated_at`, from the
        person's thumbs up or down.
    """
    defmacro turn_fields do
      modes = Ria.Answer.modes()
      reasons = Ria.Answer.reasons()

      quote do
        field(:conversation_id, Ecto.UUID)
        field(:question, :string)
        field(:page, :string)
        field(:mode, Ecto.Enum, values: unquote(modes))
        field(:reason, Ecto.Enum, values: unquote(reasons))
        field(:answer, :string)
        field(:sources, {:array, :string}, default: [])
        field(:gap, :boolean, default: false)
        field(:model, :string)
        field(:input_tokens, :integer)
        field(:output_tokens, :integer)
        field(:latency_ms, :integer, default: 0)
        field(:rating, :integer)
        field(:comment, :string)
        field(:rated_at, :utc_datetime_usec)
      end
    end

    @doc """
    A changeset keeping `turn` in `row`, a new row of the host's schema with
    its owner columns already set (never cast: they come from the scope).
    """
    @spec changeset(Ecto.Schema.t(), Ria.Turn.t()) :: Ecto.Changeset.t()
    def changeset(row, %Ria.Turn{} = turn) do
      usage = turn.usage || %{}

      attrs = %{
        conversation_id: turn.conversation_id,
        question: turn.question,
        page: turn.page,
        mode: turn.mode,
        reason: turn.reason,
        answer: turn.answer,
        sources: turn.sources,
        gap: turn.gap,
        model: turn.model,
        input_tokens: Map.get(usage, :input),
        output_tokens: Map.get(usage, :output),
        latency_ms: turn.latency_ms
      }

      row
      |> cast(attrs, @record_fields)
      |> validate_required([:question, :mode, :latency_ms])
      |> validate_number(:latency_ms, greater_than_or_equal_to: 0)
      |> check_constraint(:mode, name: constraint(row))
    end

    @doc """
    A changeset keeping the person's thumbs up (`1`) or down (`-1`) on `row`,
    and what was wrong (`comment`, at most #{@max_comment} characters).
    """
    @spec rating_changeset(Ecto.Schema.t(), integer(), String.t() | nil) :: Ecto.Changeset.t()
    def rating_changeset(row, rating, comment \\ nil) do
      row
      |> cast(%{rating: rating, comment: comment}, [:rating, :comment])
      |> validate_required([:rating])
      |> validate_inclusion(:rating, [-1, 1])
      |> update_change(:comment, &String.trim/1)
      |> validate_length(:comment, max: @max_comment)
      |> put_change(:rated_at, DateTime.utc_now())
      |> check_constraint(:rating, name: constraint(row))
    end

    @doc """
    The turns in `queryable` since `since` that reached the model, failed or
    not (`Ria.Answer.failed_reasons/0`): what counts towards a daily limit.
    Narrow it to the person before counting.
    """
    @spec model_answers_since(Ecto.Queryable.t(), DateTime.t()) :: Ecto.Query.t()
    def model_answers_since(queryable, %DateTime{} = since) do
      failed = Ria.Answer.failed_reasons()

      where(
        queryable,
        [t],
        t.inserted_at > ^since and (not is_nil(t.model) or t.reason in ^failed)
      )
    end

    @doc """
    The questions in `queryable` since `since` that no help article
    answered, most asked first, as `c:Ria.Host.unanswered/1` gives them:
    the same question (whatever its case) on the same page counts once,
    with how often and when last. Narrow it to the company first.
    """
    @spec unanswered(Ecto.Queryable.t(), DateTime.t(), pos_integer()) :: Ecto.Query.t()
    def unanswered(queryable, %DateTime{} = since, limit \\ 50) do
      from(t in queryable,
        where: t.gap == true and t.inserted_at > ^since,
        group_by: [fragment("lower(?)", t.question), t.page],
        select: %{
          question: min(t.question),
          page: t.page,
          count: count(),
          last_asked: max(t.inserted_at)
        },
        order_by: [desc: count(), desc: max(t.inserted_at)],
        limit: ^limit
      )
    end

    @doc """
    The answers in `queryable` rated thumbs down since `since`, newest
    first, as `c:Ria.Host.disliked/1` gives them. Narrow it to the company
    first.
    """
    @spec disliked(Ecto.Queryable.t(), DateTime.t(), pos_integer()) :: Ecto.Query.t()
    def disliked(queryable, %DateTime{} = since, limit \\ 50) do
      from(t in queryable,
        where: t.rating == -1 and t.rated_at > ^since,
        select: %{
          question: t.question,
          answer: t.answer,
          comment: t.comment,
          page: t.page,
          rated_at: t.rated_at
        },
        order_by: [desc: t.rated_at],
        limit: ^limit
      )
    end

    @doc "The turns in `queryable` kept since before `cutoff`, for deleting."
    @spec older_than(Ecto.Queryable.t(), DateTime.t()) :: Ecto.Query.t()
    def older_than(queryable, %DateTime{} = cutoff),
      do: where(queryable, [t], t.inserted_at < ^cutoff)

    @doc """
    The name of the check constraint `Ria.Ecto.Migration` gives `table`.

        iex> Ria.Ecto.Turn.constraint_name("ria_chat_turns")
        "ria_chat_turns_values_in_range"
    """
    @spec constraint_name(String.t() | atom()) :: String.t()
    def constraint_name(table), do: "#{table}_values_in_range"

    defp constraint(%{__meta__: %{source: source}}), do: constraint_name(source)
  end
end
