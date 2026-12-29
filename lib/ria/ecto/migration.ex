if Code.ensure_loaded?(Ecto.Migration) do
  defmodule Ria.Ecto.Migration do
    @moduledoc """
    Ria's columns for the host's tables, for its migrations. Compiled only
    when the host has `ecto_sql`.

    The host creates each table with its own primary key, owner columns and
    timestamps, indexes and protects it as its other tables, then adds
    Ria's columns. For the questions asked of R.I.A (`Ria.Ecto.Turn`):

        def change do
          create table(:ria_chat_turns, primary_key: false) do
            add :id, :binary_id, primary_key: true
            add :tenant_id, references(:tenants, type: :binary_id, on_delete: :delete_all), null: false
            add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
            timestamps(type: :utc_datetime_usec)
          end

          create index(:ria_chat_turns, [:tenant_id, :user_id, :inserted_at])
          Ria.Ecto.Migration.change(:ria_chat_turns, version: 1)
        end

    The other tables go the same way, each with `:for` naming what it
    keeps (`kinds/0`):

      * `:turns` (the default): the questions asked, `Ria.Ecto.Turn`.
      * `:settings`: Ria's settings, `Ria.Ecto.Settings`; one row per
        company, so give its owner column a unique index.
      * `:articles`: the articles written in the drawer,
        `Ria.Ecto.Article`; add a unique index on the owner column and
        `:article_id`.
      * `:events`: what the guard stopped and the changes made to Ria,
        `Ria.Ecto.Event`.
      * `:conversations` and `:messages`: conversations with a person,
        `Ria.Ecto.Chat`; the messages' table references the
        conversations'.

    For example:

        create table(:ria_settings, primary_key: false) do
          add :id, :binary_id, primary_key: true
          add :tenant_id, references(:tenants, type: :binary_id, on_delete: :delete_all), null: false
          timestamps(type: :utc_datetime_usec)
        end

        create unique_index(:ria_settings, [:tenant_id])
        Ria.Ecto.Migration.change(:ria_settings, for: :settings, version: 1)

    ## Versions

    A version, once released, never changes, so a migration that ran keeps
    meaning the same thing. When Ria's columns change, a new version adds
    only what changed since the one before, and the host writes a new
    migration for it: `Ria.Ecto.Migration.change(:ria_chat_turns, version: 2)`.
    Each kind of table counts its own versions (`versions/1`).

      * `:turns`, version 1: Ria's columns (`Ria.Ecto.Turn.turn_fields/0`),
        an index on `inserted_at` for deleting old questions, and a check
        constraint (`Ria.Ecto.Turn.constraint_name/1`) on `mode`, `rating`
        and `latency_ms`.
      * `:settings`, version 1: `settings`, a map, and `api_key`, binary,
        for the type that encrypts it.
      * `:articles`, version 1: `Ria.Ecto.Article.article_fields/0`'s
        columns, and a check constraint on `kind` and `audience`.
      * `:events`, version 1: `Ria.Ecto.Event.event_fields/0`'s columns,
        and an index on `inserted_at`.
      * `:conversations`, version 1:
        `Ria.Ecto.Chat.conversation_fields/0`'s columns, an index on
        `last_message_at` and a check constraint on `status`.
      * `:messages`, version 1: `Ria.Ecto.Chat.message_fields/0`'s columns
        (`:from` in a `sender` column: SQL keeps `from` for itself), and a
        check constraint on it.

    Everything here is reversible inside `change/0`.
    """

    use Ecto.Migration

    alias Ria.Ecto.Turn

    @versions %{
      turns: [1],
      settings: [1],
      articles: [1],
      events: [1],
      conversations: [1],
      messages: [1]
    }
    @kinds [:turns, :settings, :articles, :events, :conversations, :messages]

    @doc """
    Adds version `:version` of Ria's columns to `table`, which the host has
    created, for what `:for` names (default `:turns`).
    """
    @spec change(atom(), keyword()) :: :ok
    def change(table, opts) when is_atom(table) do
      kind = Keyword.get(opts, :for, :turns)
      version = Keyword.fetch!(opts, :version)

      unless kind in @kinds do
        raise ArgumentError,
              "Ria.Ecto.Migration keeps no #{inspect(kind)}; it keeps #{inspect(@kinds)}"
      end

      unless version in versions(kind) do
        raise ArgumentError,
              "Ria.Ecto.Migration has no version #{inspect(version)} for #{inspect(kind)}; " <>
                "it has #{inspect(versions(kind))}"
      end

      columns(kind, version, table)
      :ok
    end

    @doc """
    What Ria's tables keep, for `change/2`'s `:for`.

        iex> Ria.Ecto.Migration.kinds()
        [:turns, :settings, :articles, :events, :conversations, :messages]
    """
    @spec kinds() :: [atom()]
    def kinds, do: @kinds

    @doc """
    The versions this release of Ria has for a kind of table, oldest first.

        iex> Ria.Ecto.Migration.versions(:settings)
        [1]
    """
    @spec versions(atom()) :: [pos_integer()]
    def versions(kind \\ :turns), do: Map.get(@versions, kind, [])

    # Each version below is frozen once released: values are written out,
    # never read from code that may change.

    defp columns(:turns, 1, table) do
      alter table(table) do
        add(:conversation_id, :binary_id)
        add(:question, :text, null: false)
        add(:page, :string)
        add(:mode, :string, null: false)
        add(:reason, :string)
        add(:answer, :text)
        add(:sources, {:array, :string}, null: false, default: [])
        add(:gap, :boolean, null: false, default: false)
        add(:model, :string)
        add(:input_tokens, :integer)
        add(:output_tokens, :integer)
        add(:latency_ms, :integer, null: false, default: 0)
        add(:rating, :smallint)
        add(:comment, :text)
        add(:rated_at, :utc_datetime_usec)
      end

      create(index(table, [:inserted_at]))

      create(
        constraint(table, Turn.constraint_name(table),
          check: """
          mode IN ('ai', 'articles_only', 'declined')
          AND (rating IS NULL OR rating IN (-1, 1))
          AND latency_ms >= 0
          """
        )
      )
    end

    defp columns(:settings, 1, table) do
      alter table(table) do
        add(:settings, :map, null: false, default: %{})
        add(:api_key, :binary)
      end
    end

    defp columns(:articles, 1, table) do
      alter table(table) do
        add(:article_id, :string, null: false)
        add(:kind, :string, null: false)
        add(:title, :string, null: false)
        add(:summary, :text)
        add(:page, :text)
        add(:module, :string)
        add(:body, :text)
        add(:requires, {:array, :text}, null: false, default: [])
        add(:audience, :string, null: false, default: "tenant")
        add(:keywords, {:array, :text}, null: false, default: [])
        add(:questions, {:array, :text}, null: false, default: [])
        add(:related, {:array, :text}, null: false, default: [])
        add(:draft, :boolean, null: false, default: false)
      end

      create(
        constraint(table, Turn.constraint_name(table),
          check: """
          kind IN ('task', 'page', 'concept')
          AND audience IN ('tenant', 'platform')
          """
        )
      )
    end

    defp columns(:events, 1, table) do
      alter table(table) do
        add(:kind, :string, null: false)
        add(:action, :string, null: false)
        add(:rules, {:array, :string}, null: false, default: [])
        add(:question, :text)
        add(:page, :text)
        add(:details, :map, null: false, default: %{})
      end

      create(index(table, [:inserted_at]))
    end

    defp columns(:conversations, 1, table) do
      alter table(table) do
        add(:status, :string, null: false, default: "open")
        add(:subject, :string, null: false)
        add(:page, :text)
        add(:transcript, {:array, :map}, null: false, default: [])
        add(:waiting, :boolean, null: false, default: true)
        add(:last_message_at, :utc_datetime_usec)
      end

      create(index(table, [:last_message_at]))

      create(
        constraint(table, Turn.constraint_name(table), check: "status IN ('open', 'closed')")
      )
    end

    defp columns(:messages, 1, table) do
      alter table(table) do
        add(:sender, :string, null: false)
        add(:author, :string)
        add(:body, :text, null: false)
      end

      create(
        constraint(table, Turn.constraint_name(table),
          check: "sender IN ('user', 'agent', 'system')"
        )
      )
    end
  end
end
