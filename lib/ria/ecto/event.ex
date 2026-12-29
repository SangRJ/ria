if Code.ensure_loaded?(Ecto) do
  defmodule Ria.Ecto.Event do
    @moduledoc """
    Keeping what `Ria.Guard` blocked or flagged, and the changes made to
    Ria (`Ria.Event`), in the host's database, for
    `c:Ria.Host.record_event/2`, `c:Ria.Host.events/1` and
    `c:Ria.Host.flags_today/1`. Compiled only when the host has `ecto`.

    The host owns the schema and the table, with its own primary key, owner
    columns (its company and the person who did it) and `timestamps/1`:

        defmodule App.Ria.Event do
          use Ecto.Schema
          import Ria.Ecto.Event, only: [event_fields: 0]

          @primary_key {:id, :binary_id, autogenerate: true}

          schema "ria_events" do
            field :tenant_id, :binary_id
            belongs_to :user, App.Accounts.User, type: :binary_id
            event_fields()
            timestamps(type: :utc_datetime_usec)
          end
        end

    Then, in the host's context:

        # c:Ria.Host.record_event/2: keep it, then alert who should know
        %App.Ria.Event{tenant_id: tenant_id, user_id: user_id}
        |> Ria.Ecto.Event.changeset(event)
        |> Repo.insert()

        # c:Ria.Host.events/1
        App.Ria.Event
        |> where(tenant_id: ^tenant_id)
        |> Ria.Ecto.Event.newest_first()
        |> limit(100)
        |> preload(:user)
        |> Repo.all()
        |> Enum.map(&Ria.Ecto.Event.to_event(&1, &1.user && &1.user.name))

        # c:Ria.Host.flags_today/1
        App.Ria.Event
        |> where(user_id: ^user_id)
        |> Ria.Ecto.Event.flags_since(DateTime.add(DateTime.utc_now(), -1, :day))
        |> Repo.aggregate(:count)

    The table comes from `Ria.Ecto.Migration` (`for: :events`). Nothing here
    touches a Repo.
    """

    import Ecto.Changeset
    import Ecto.Query, only: [where: 3, order_by: 3]

    @fields [:kind, :action, :rules, :question, :page, :details]

    # The keys Ria puts in an event's details, which come back from a JSON
    # column as strings.
    @detail_keys Map.new([:changes, :title, :id, :draft, :article], &{Atom.to_string(&1), &1})

    @doc """
    Ria's fields, for inside the host's `schema` block: `:kind`, `:action`,
    `:rules`, `:question`, `:page` and `:details`, as in `Ria.Event`. When
    it happened is the host's `:inserted_at`, and who did it its own
    column.
    """
    defmacro event_fields do
      kinds = Ria.Event.kinds()
      actions = Ria.Event.actions()

      quote do
        field(:kind, Ecto.Enum, values: unquote(kinds))
        field(:action, Ecto.Enum, values: unquote(actions))
        field(:rules, {:array, :string}, default: [])
        field(:question, :string)
        field(:page, :string)
        field(:details, :map, default: %{})
      end
    end

    @doc """
    A changeset keeping `event` in `row`, a new row of the host's schema with
    its owner columns already set.
    """
    @spec changeset(Ecto.Schema.t(), Ria.Event.t()) :: Ecto.Changeset.t()
    def changeset(row, %Ria.Event{} = event) do
      row
      |> cast(Map.take(Map.from_struct(event), @fields), @fields)
      |> validate_required([:kind, :action])
    end

    @doc """
    The event `row` keeps, done by `user` as the host names them, or `nil`.
    """
    @spec to_event(Ecto.Schema.t(), String.t() | nil) :: Ria.Event.t()
    def to_event(row, user \\ nil) do
      %Ria.Event{
        id: row.id,
        kind: row.kind,
        action: row.action,
        rules: row.rules || [],
        question: row.question,
        page: row.page,
        details: details(row.details),
        at: Map.get(row, :inserted_at),
        user: user
      }
    end

    @doc """
    The events in `queryable` since `since` that count towards a lockout
    (`Ria.Event.question_kinds/0`). Narrow it to the person before counting.
    """
    @spec flags_since(Ecto.Queryable.t(), DateTime.t()) :: Ecto.Query.t()
    def flags_since(queryable, %DateTime{} = since) do
      kinds = Ria.Event.question_kinds()
      where(queryable, [e], e.kind in ^kinds and e.inserted_at > ^since)
    end

    @doc "The events in `queryable`, newest first."
    @spec newest_first(Ecto.Queryable.t()) :: Ecto.Query.t()
    def newest_first(queryable), do: order_by(queryable, [e], desc: e.inserted_at)

    @doc "The events in `queryable` kept since before `cutoff`, for deleting."
    @spec older_than(Ecto.Queryable.t(), DateTime.t()) :: Ecto.Query.t()
    def older_than(queryable, %DateTime{} = cutoff),
      do: where(queryable, [e], e.inserted_at < ^cutoff)

    defp details(details) when is_map(details),
      do: Map.new(details, fn {key, value} -> {Map.get(@detail_keys, key, key), value} end)

    defp details(_details), do: %{}
  end
end
