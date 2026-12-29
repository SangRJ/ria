if Code.ensure_loaded?(Ecto.Migration) do
  defmodule Ria.TestMigrationAdapter do
    @moduledoc """
    An Ecto adapter that runs no SQL: each migration command goes to the
    process running the migration as `{:ria_ddl, command}`, so the tests
    see what `Ria.Ecto.Migration` asks of a database without one.
    """
    @behaviour Ecto.Adapter
    @behaviour Ecto.Adapter.Migration

    @impl Ecto.Adapter
    defmacro __before_compile__(_env), do: :ok

    @impl Ecto.Adapter
    def ensure_all_started(_config, _type), do: {:ok, []}

    @impl Ecto.Adapter
    def init(_config) do
      child = %{id: __MODULE__, start: {Agent, :start_link, [fn -> :ok end]}}
      {:ok, child, %{}}
    end

    @impl Ecto.Adapter
    def checkout(_meta, _opts, fun), do: fun.()

    @impl Ecto.Adapter
    def checked_out?(_meta), do: false

    @impl Ecto.Adapter
    def loaders(_primitive, type), do: [type]

    @impl Ecto.Adapter
    def dumpers(_primitive, type), do: [type]

    @impl Ecto.Adapter.Migration
    def supports_ddl_transaction?, do: false

    @impl Ecto.Adapter.Migration
    def execute_ddl(_meta, command, _opts) do
      send(self(), {:ria_ddl, command})
      {:ok, []}
    end

    @impl Ecto.Adapter.Migration
    def lock_for_migrations(_meta, _opts, fun), do: fun.()
  end

  defmodule Ria.TestRepo do
    @moduledoc "A repo on `Ria.TestMigrationAdapter`, for running migrations without a database."
    use Ecto.Repo, otp_app: :ria, adapter: Ria.TestMigrationAdapter

    @doc """
    Runs `migration`'s `change/0` up (or, with `:down`, back) and returns
    the commands it gave the database, in order. Ecto's own runner does
    the work, as `mix ecto.migrate` would.
    """
    def migrate(migration, direction \\ :up) do
      {flow, migrator} = if direction == :up, do: {:forward, :up}, else: {:backward, :down}
      Ecto.Migration.Runner.run(__MODULE__, [], 1, migration, flow, :change, migrator, log: false)
      commands()
    end

    defp commands do
      receive do
        {:ria_ddl, command} -> [command | commands()]
      after
        0 -> []
      end
    end
  end
end

if Code.ensure_loaded?(Ecto) do
  defmodule Ria.TestSettingsRow do
    @moduledoc "A host's schema for Ria's settings, as `Ria.Ecto.Settings` describes it."
    use Ecto.Schema
    import Ria.Ecto.Settings, only: [settings_fields: 1]

    @primary_key {:id, :binary_id, autogenerate: true}

    schema "ria_settings" do
      field(:tenant_id, :binary_id)
      settings_fields(key_type: :string)
      timestamps(type: :utc_datetime_usec)
    end
  end

  defmodule Ria.TestArticleRow do
    @moduledoc "A host's schema for written articles, as `Ria.Ecto.Article` describes it."
    use Ecto.Schema
    import Ria.Ecto.Article, only: [article_fields: 0]

    @primary_key {:id, :binary_id, autogenerate: true}

    schema "ria_articles" do
      field(:tenant_id, :binary_id)
      article_fields()
      timestamps(type: :utc_datetime_usec)
    end
  end

  defmodule Ria.TestEventRow do
    @moduledoc "A host's schema for events, as `Ria.Ecto.Event` describes it."
    use Ecto.Schema
    import Ria.Ecto.Event, only: [event_fields: 0]

    @primary_key {:id, :binary_id, autogenerate: true}

    schema "ria_events" do
      field(:tenant_id, :binary_id)
      field(:user_id, :binary_id)
      event_fields()
      timestamps(type: :utc_datetime_usec)
    end
  end

  defmodule Ria.TestConversationRow do
    @moduledoc "A host's schema for conversations, as `Ria.Ecto.Chat` describes it."
    use Ecto.Schema
    import Ria.Ecto.Chat, only: [conversation_fields: 0]

    @primary_key {:id, :binary_id, autogenerate: true}

    schema "ria_conversations" do
      field(:tenant_id, :binary_id)
      field(:user_id, :binary_id)
      conversation_fields()
      timestamps(type: :utc_datetime_usec)
    end
  end

  defmodule Ria.TestMessageRow do
    @moduledoc "A host's schema for conversations' messages, as `Ria.Ecto.Chat` describes it."
    use Ecto.Schema
    import Ria.Ecto.Chat, only: [message_fields: 0]

    @primary_key {:id, :binary_id, autogenerate: true}

    schema "ria_messages" do
      field(:conversation_id, :binary_id)
      field(:user_id, :binary_id)
      message_fields()
      timestamps(type: :utc_datetime_usec)
    end
  end
end
