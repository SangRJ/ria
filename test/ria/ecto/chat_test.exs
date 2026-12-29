defmodule Ria.Ecto.ChatTest do
  use ExUnit.Case, async: true

  alias Ria.Chat.Conversation
  alias Ria.Chat.Message
  alias Ria.Ecto.Chat, as: Stored
  alias Ria.TestConversationRow
  alias Ria.TestMessageRow

  @asked ~U[2026-12-29 08:15:00Z]

  @conversation %Conversation{
    subject: "I can't post the March invoice",
    page: "/invoices/new",
    transcript: [%{question: "How do I post an invoice?", answer: "Open Invoices."}],
    messages: [%Message{from: :user, body: "I can't post the March invoice", at: @asked}]
  }

  test "the fields go beside the host's own, the sender in a column SQL allows" do
    assert :waiting in TestConversationRow.__schema__(:fields)
    assert :transcript in TestConversationRow.__schema__(:fields)
    assert TestMessageRow.__schema__(:field_source, :from) == :sender
  end

  describe "a new conversation" do
    test "is open and waits for support, from its first message's time" do
      changeset =
        Stored.conversation_changeset(%TestConversationRow{user_id: "u-1"}, @conversation)

      assert changeset.valid?

      row = Ecto.Changeset.apply_changes(changeset)

      assert %TestConversationRow{status: :open, waiting: true, page: "/invoices/new"} = row
      assert row.last_message_at == %{@asked | microsecond: {0, 6}}

      assert row.transcript == [
               %{"question" => "How do I post an invoice?", "answer" => "Open Invoices."}
             ]
    end

    test "needs a subject" do
      refute Stored.conversation_changeset(%TestConversationRow{}, %{@conversation | subject: nil}).valid?
    end
  end

  describe "messages" do
    test "keep who wrote, and how much" do
      message = %Message{from: :agent, author: "Wanjiru", body: "I'll look now."}
      changeset = Stored.message_changeset(%TestMessageRow{conversation_id: "c-1"}, message)

      assert changeset.valid?
      row = %{Ecto.Changeset.apply_changes(changeset) | id: "m-1", inserted_at: @asked}

      assert Stored.to_message(row) == %Message{
               id: "m-1",
               conversation_id: "c-1",
               from: :agent,
               author: "Wanjiru",
               body: "I'll look now.",
               at: @asked
             }

      assert Stored.to_message(row, "Wanjiru K.").author == "Wanjiru K."
    end

    test "need a sender and a body no longer than a conversation takes" do
      refute Stored.message_changeset(%TestMessageRow{}, %Message{from: :user, body: ""}).valid?
      refute Stored.message_changeset(%TestMessageRow{}, %Message{body: "Hello"}).valid?

      long = String.duplicate("a", Ria.Chat.max_body() + 1)
      refute Stored.message_changeset(%TestMessageRow{}, %Message{from: :user, body: long}).valid?
    end

    test "leave support owing a reply when the person wrote last" do
      row = %TestConversationRow{waiting: false}
      at = ~U[2026-12-29 09:00:00.000000Z]

      assert %{waiting: true, last_message_at: ^at} =
               Stored.posted_changeset(row, %Message{from: :user, body: "Any news?", at: at}).changes

      assert %{waiting: false} =
               Stored.posted_changeset(%{row | waiting: true}, %Message{from: :agent, at: at}).changes
    end
  end

  describe "reading back" do
    test "a closed conversation waits for nobody, and gets its messages and people" do
      row =
        %TestConversationRow{user_id: "u-1"}
        |> Stored.conversation_changeset(@conversation)
        |> Ecto.Changeset.apply_changes()
        |> Map.put(:id, "c-1")

      row = row |> Stored.close_changeset() |> Ecto.Changeset.apply_changes()
      message = %Message{from: :user, body: "Thanks"}

      assert %Conversation{
               id: "c-1",
               status: :closed,
               waiting: false,
               user: "Amina Otieno",
               agent: "Wanjiru",
               messages: [^message],
               transcript: [%{question: "How do I post an invoice?", answer: "Open Invoices."}]
             } =
               Stored.to_conversation(row,
                 messages: [message],
                 user: "Amina Otieno",
                 agent: "Wanjiru"
               )
    end
  end

  test "queries put the latest first, and the waiting ones before them for support" do
    assert inspect(Stored.newest_first(TestConversationRow)) =~
             "order_by: [desc: t0.last_message_at]"

    assert inspect(Stored.waiting_first(TestConversationRow)) =~
             "order_by: [desc: t0.waiting, desc: t0.last_message_at]"
  end
end
