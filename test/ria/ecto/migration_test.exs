defmodule Ria.Ecto.MigrationTest do
  use ExUnit.Case, async: true
  doctest Ria.Ecto.Migration

  alias Ecto.Migration.Constraint
  alias Ecto.Migration.Index
  alias Ecto.Migration.Table
  alias Ria.Ecto.Migration
  alias Ria.TestRepo

  # A host's migrations, one per kind of table.
  for {name, table, kind} <- [
        {Turns, :ria_chat_turns, nil},
        {Settings, :ria_settings, :settings},
        {Articles, :ria_articles, :articles},
        {Events, :ria_events, :events},
        {Conversations, :ria_conversations, :conversations},
        {Messages, :ria_messages, :messages}
      ] do
    defmodule Module.concat(__MODULE__, name) do
      use Ecto.Migration

      @table table
      @opts if(kind, do: [for: kind, version: 1], else: [version: 1])

      def change, do: Migration.change(@table, @opts)
    end
  end

  test "has version 1 of every kind of table" do
    assert Migration.versions() == [1]

    for kind <- Migration.kinds() do
      assert Migration.versions(kind) == [1]
    end
  end

  test "refuses a version or a kind it hasn't got, before changing anything" do
    assert_raise ArgumentError, ~r/no version 2 for :turns/, fn ->
      Migration.change(:ria_chat_turns, version: 2)
    end

    assert_raise ArgumentError, ~r/keeps no :invoices/, fn ->
      Migration.change(:ria_invoices, for: :invoices, version: 1)
    end
  end

  describe "the questions asked, version 1" do
    test "adds Ria's columns, an index and a check that never change" do
      assert [
               {:alter, %Table{name: "ria_chat_turns"}, columns},
               {:create, %Index{table: "ria_chat_turns", columns: [:inserted_at]}},
               {:create, %Constraint{name: "ria_chat_turns_values_in_range", check: check}}
             ] = TestRepo.migrate(__MODULE__.Turns)

      assert names(columns) ==
               ~w(conversation_id question page mode reason answer sources gap model input_tokens output_tokens latency_ms rating comment rated_at)a

      assert {:add, :question, :text, [null: false]} in columns

      # Released: its values are written out, not taken from Ria.Answer.
      assert check =~ "mode IN ('ai', 'articles_only', 'declined')"
      assert check =~ "rating IN (-1, 1)"
    end

    test "goes back down" do
      assert [
               {:drop, %Constraint{name: "ria_chat_turns_values_in_range"}, :restrict},
               {:drop, %Index{columns: [:inserted_at]}, :restrict},
               {:alter, %Table{name: "ria_chat_turns"}, removed}
             ] = TestRepo.migrate(__MODULE__.Turns, :down)

      assert Enum.all?(removed, &(elem(&1, 0) == :remove))
    end
  end

  describe "the other tables, version 1" do
    test "settings: a map, and the key apart, for a type that encrypts it" do
      assert [{:alter, %Table{name: "ria_settings"}, columns}] =
               TestRepo.migrate(__MODULE__.Settings)

      assert {:add, :settings, :map, [null: false, default: %{}]} in columns
      assert {:add, :api_key, :binary, []} in columns
    end

    test "articles: their fields, and a check on kind and audience" do
      assert [
               {:alter, %Table{name: "ria_articles"}, columns},
               {:create, %Constraint{name: "ria_articles_values_in_range", check: check}}
             ] = TestRepo.migrate(__MODULE__.Articles)

      assert names(columns) ==
               ~w(article_id kind title summary page module body requires audience keywords questions related draft)a

      assert check =~ "kind IN ('task', 'page', 'concept')"
      assert check =~ "audience IN ('tenant', 'platform')"
    end

    test "events: their fields, and an index for deleting old ones" do
      assert [
               {:alter, %Table{name: "ria_events"}, columns},
               {:create, %Index{columns: [:inserted_at]}}
             ] = TestRepo.migrate(__MODULE__.Events)

      assert names(columns) == ~w(kind action rules question page details)a
    end

    test "conversations and messages, with checks on their states" do
      assert [
               {:alter, %Table{name: "ria_conversations"}, columns},
               {:create, %Index{columns: [:last_message_at]}},
               {:create, %Constraint{check: "status IN ('open', 'closed')"}}
             ] = TestRepo.migrate(__MODULE__.Conversations)

      assert names(columns) == ~w(status subject page transcript waiting last_message_at)a

      assert [
               {:alter, %Table{name: "ria_messages"}, columns},
               {:create, %Constraint{check: "sender IN ('user', 'agent', 'system')"}}
             ] = TestRepo.migrate(__MODULE__.Messages)

      assert names(columns) == ~w(sender author body)a
    end

    test "each goes back down" do
      for migration <-
            [__MODULE__.Settings, __MODULE__.Articles, __MODULE__.Events] ++
              [__MODULE__.Conversations, __MODULE__.Messages] do
        assert {:alter, %Table{}, removed} = List.last(TestRepo.migrate(migration, :down))
        assert Enum.all?(removed, &(elem(&1, 0) == :remove))
      end
    end
  end

  defp names(columns), do: Enum.map(columns, &elem(&1, 1))
end
