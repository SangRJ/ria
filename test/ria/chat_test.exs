defmodule Ria.ChatTest do
  use ExUnit.Case, async: true

  alias Ria.Chat
  alias Ria.Chat.Conversation
  alias Ria.Chat.Message
  alias Ria.Settings
  alias Ria.TestBareHost
  alias Ria.TestHost

  setup do
    {:ok, store: TestHost.start_store()}
  end

  defp scope(store, fields \\ []),
    do: Map.merge(%{test: self(), store: store}, Map.new(fields))

  defp agent(store), do: scope(store, user: "Agent Ann", manages: [:support])

  describe "availability" do
    test "needs a host that keeps conversations, and the settings' leave", %{store: store} do
      principal = TestHost.principal(scope(store))

      assert Chat.supported?(TestHost)
      assert Chat.available?(TestHost, principal)
      refute Chat.supported?(TestBareHost)
      refute Chat.available?(TestBareHost, principal)

      Agent.update(store, &%{&1 | settings: %Settings{human_chat: false}})
      refute Chat.available?(TestHost, principal)
      assert Chat.open(TestHost, scope(store), "Help") == {:error, :unavailable}
      refute_received {:open_chat, _}
    end

    test "only someone who answers for support gets an inbox", %{store: store} do
      assert Chat.inbox(TestHost, scope(store)) == {:error, :forbidden}
      assert {:ok, []} = Chat.inbox(TestHost, agent(store))
      refute Chat.agent?(TestBareHost, TestHost.principal(agent(store)))
    end
  end

  describe "a conversation" do
    test "starts with the person's message and what they asked Ria", %{store: store} do
      history = [
        %{question: "How do I approve?", answer: nil, sources: []},
        %{question: "Who can?", answer: String.duplicate("a", 2_500), sources: []}
      ]

      assert {:ok, %Conversation{id: "chat-1", status: :open} = conversation} =
               Chat.open(
                 TestHost,
                 scope(store),
                 "  I need an adjustment approved today.\r\nIt's urgent.  ",
                 history: history,
                 page: "/stock/adjustments"
               )

      assert conversation.subject == "I need an adjustment approved today."
      assert conversation.page == "/stock/adjustments"

      assert [
               %{question: "How do I approve?", answer: nil},
               %{question: "Who can?", answer: long}
             ] =
               conversation.transcript

      assert String.length(long) == 2_003

      assert [%Message{from: :user, body: "I need an adjustment approved today.\nIt's urgent."}] =
               conversation.messages

      assert_received {:open_chat, %Conversation{}}
    end

    test "a long first line makes a short subject", %{store: store} do
      assert {:ok, %Conversation{subject: subject}} =
               Chat.open(TestHost, scope(store), String.duplicate("word ", 60))

      assert String.length(subject) == 120
      assert String.ends_with?(subject, "...")
    end

    test "refuses a blank or overlong message", %{store: store} do
      assert Chat.open(TestHost, scope(store), "  ") == {:error, :blank}
      assert Chat.open(TestHost, scope(store), nil) == {:error, :blank}

      assert Chat.open(TestHost, scope(store), String.duplicate("a", 4_001)) ==
               {:error, :too_long}
    end

    test "goes back and forth between the person and support", %{store: store} do
      {:ok, %{id: id}} = Chat.open(TestHost, scope(store), "Help with a count")

      assert {:ok, [%Conversation{id: ^id, waiting: true}]} = Chat.inbox(TestHost, agent(store))

      assert {:ok, %Message{from: :agent, body: "On it."}} =
               Chat.post(TestHost, agent(store), id, "On it.")

      assert {:ok, %Message{from: :user}} = Chat.post(TestHost, scope(store), id, "Thanks!")

      assert {:ok, %Conversation{messages: messages}} = Chat.get(TestHost, scope(store), id)

      assert Enum.map(messages, &{&1.from, &1.body}) == [
               user: "Help with a count",
               agent: "On it.",
               user: "Thanks!"
             ]

      assert {:ok, [%Conversation{id: ^id}]} = Chat.own(TestHost, scope(store))
      assert {:ok, []} = Chat.own(TestHost, agent(store))
    end

    test "is closed by either side, and takes no more messages", %{store: store} do
      {:ok, %{id: id}} = Chat.open(TestHost, scope(store), "Help")

      assert Chat.close(TestHost, agent(store), id) == :ok
      assert_received {:close_chat, ^id}
      assert Chat.post(TestHost, scope(store), id, "Hello?") == {:error, :closed}
    end

    test "is no one else's to read or write in", %{store: store} do
      {:ok, %{id: id}} = Chat.open(TestHost, scope(store), "Private matter")
      stranger = scope(store, user: "someone else")

      assert Chat.get(TestHost, stranger, id) == {:error, {:not_found, id}}
      assert Chat.post(TestHost, stranger, id, "Hi") == {:error, {:not_found, id}}
      assert Chat.close(TestHost, stranger, id) == {:error, {:not_found, id}}
      refute_received {:post_chat, _, _}
      refute_received {:close_chat, _}
    end
  end
end
