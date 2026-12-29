if Code.ensure_loaded?(Ecto) do
  defmodule Ria.TestChatTurn do
    @moduledoc "A host's schema for kept turns, as `Ria.Ecto.Turn` describes it."
    use Ecto.Schema
    import Ria.Ecto.Turn, only: [turn_fields: 0]

    @primary_key {:id, :binary_id, autogenerate: true}

    schema "ria_chat_turns" do
      field(:user_id, :binary_id)
      turn_fields()
      timestamps(type: :utc_datetime_usec)
    end
  end
end
