if Code.ensure_loaded?(Ecto) do
  defmodule Ria.Ecto.Settings do
    @moduledoc """
    Keeping Ria's settings (`Ria.Settings`) in the host's database, one row
    per company (or one for the whole system), for `c:Ria.Host.settings/1`
    and `c:Ria.Host.put_settings/2`. Compiled only when the host has `ecto`.

    The settings go in one map column, so a setting added in a later Ria
    needs no migration. The AI provider's key goes in a column of its own,
    of a type that encrypts it, such as a `Cloak.Ecto.Binary` vault type:
    `settings_fields/1` asks for it, so a key is never kept in the clear by
    accident.

        defmodule App.Ria.Settings do
          use Ecto.Schema
          import Ria.Ecto.Settings, only: [settings_fields: 1]

          @primary_key {:id, :binary_id, autogenerate: true}

          schema "ria_settings" do
            field :tenant_id, :binary_id
            settings_fields(key_type: App.Vault.Binary)
            timestamps(type: :utc_datetime_usec)
          end
        end

    Then, in the host's context (`tenant_id` from the principal):

        # c:Ria.Host.settings/1
        case Repo.get_by(App.Ria.Settings, tenant_id: tenant_id) do
          nil -> nil
          row -> Ria.Ecto.Settings.to_settings(row)
        end

        # c:Ria.Host.put_settings/2
        (Repo.get_by(App.Ria.Settings, tenant_id: tenant_id) ||
           %App.Ria.Settings{tenant_id: tenant_id})
        |> Ria.Ecto.Settings.changeset(settings)
        |> Repo.insert_or_update()

    The table comes from `Ria.Ecto.Migration` (`for: :settings`). Nothing
    here touches a Repo.
    """

    import Ecto.Changeset

    @doc """
    Ria's fields, for inside the host's `schema` block: `:settings`, a map,
    and `:api_key`, of the type given as `:key_type`: one that encrypts it
    at rest. Pass `key_type: :string` only when the database itself is
    encrypted, and its backups too.
    """
    defmacro settings_fields(opts) do
      key_type =
        Keyword.get(opts, :key_type) ||
          raise ArgumentError,
                "settings_fields/1 needs :key_type, the Ecto type that keeps the AI " <>
                  "provider's key encrypted at rest (a Cloak.Ecto.Binary vault type, say)"

      quote do
        field(:settings, :map, default: %{})
        field(:api_key, unquote(key_type), redact: true)
      end
    end

    @doc "A changeset keeping `settings` in `row`, new or saved before."
    @spec changeset(Ecto.Schema.t(), Ria.Settings.t()) :: Ecto.Changeset.t()
    def changeset(row, %Ria.Settings{} = settings) do
      change(row, settings: Ria.Settings.to_stored(settings), api_key: settings.api_key)
    end

    @doc "The settings `row` keeps (`Ria.Settings.from_stored/2`)."
    @spec to_settings(Ecto.Schema.t()) :: Ria.Settings.t()
    def to_settings(%{settings: stored, api_key: key}),
      do: Ria.Settings.from_stored(stored || %{}, key)
  end
end
