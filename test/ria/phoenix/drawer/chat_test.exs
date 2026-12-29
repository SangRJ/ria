defmodule Ria.Phoenix.Drawer.ChatTest do
  @moduledoc """
  Talking to a person from the drawer (`Ria.Phoenix.Drawer.Chat`,
  `Ria.Phoenix.ChatHTML`), on `Ria.TestHost`: starting a conversation that
  carries what was asked of Ria, writing back and forth with support,
  ending it, and seeing replies as they come, by polling or by PubSub.
  """
  use ExUnit.Case, async: true

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias Ria.Chat.Conversation
  alias Ria.Chat.Message
  alias Ria.Settings
  alias Ria.TestHost

  @endpoint Ria.TestEndpoint

  @write_off "How do I write off damaged stock?"

  defp scope(fields) do
    Map.merge(%{test: self(), permissions: ["stock.create"]}, Map.new(fields))
  end

  defp drawer(module \\ Ria.TestDrawerLive, scope) do
    {:ok, view, _html} = live_isolated(build_conn(), module, session: %{"scope" => scope})
    render_hook(view, "page", %{"path" => "/stock/adjustments"})
    render_click(view, "open", %{})
    view
  end

  defp ask(view, question) do
    view |> form("#ria-question-form", %{"question" => question}) |> render_submit()
    render_async(view, 5_000)
  end

  defp talk(view), do: view |> element("#ria-open-chat") |> render_click()

  defp write(view, body), do: view |> form("#ria-chat-form", %{"body" => body}) |> render_submit()

  # Someone who answers for support, writing in the same store.
  defp support(store), do: %{test: self(), store: store, manages: [:support], user: "Ana"}

  defp eventually(check, tries \\ 500) do
    cond do
      check.() ->
        true

      tries == 0 ->
        false

      true ->
        Process.sleep(10)
        eventually(check, tries - 1)
    end
  end

  describe "starting a conversation" do
    test "carries what was asked of Ria, and the page, to support" do
      view = drawer(scope(store: TestHost.start_store()))
      ask(view, @write_off)

      talk(view)
      assert has_element?(view, "#ria-title", "Talk to a person")
      assert has_element?(view, "#ria-chat-intro", "Write to the TestERP support team")
      assert has_element?(view, "#ria-chat-intro", "Your questions to R.I.A in this conversation")

      write(view, "The Write off button is greyed out.\nWhat now?")

      assert_receive {:open_chat,
                      %Conversation{
                        subject: "The Write off button is greyed out.",
                        page: "/stock/adjustments",
                        transcript: [%{question: @write_off}]
                      }}

      assert has_element?(view, "#ria-chat-messages-0", "The Write off button is greyed out.")
      assert has_element?(view, "#ria-chat-messages-0[data-mine]", "You")
      assert_push_event(view, "ria:reset", %{id: "ria-chat-form"})
      assert has_element?(view, "#ria-chat-end")
      refute has_element?(view, "#ria-chat-intro")
    end

    test "shows the settings' line above it" do
      settings = %Settings{chat_note: "We reply within an hour, Monday to Friday."}
      view = drawer(scope(store: TestHost.start_store(settings: settings)))

      talk(view)
      assert has_element?(view, "#ria-chat-note", "We reply within an hour")
    end

    test "needs a message, and not too long a one" do
      view = drawer(scope(store: TestHost.start_store()))
      talk(view)

      assert has_element?(view, ~s(#ria-chat-body[maxlength="4000"]))

      write(view, "   ")
      assert has_element?(view, "#ria-chat-error", "Write a message first.")

      write(view, String.duplicate("a", 4_001))
      assert has_element?(view, "#ria-chat-error", "Please keep a message under 4000 characters.")
      refute_received {:open_chat, _conversation}
    end

    test "goes back to the help, with the conversation with Ria as it was" do
      view = drawer(scope(store: TestHost.start_store()))
      ask(view, @write_off)
      talk(view)

      view |> element("#ria-back") |> render_click()
      refute has_element?(view, "#ria-help[hidden]")
      assert has_element?(view, "#turns-turn-1")
    end
  end

  describe "the conversation" do
    test "shows support's replies as they come, without PubSub by asking again" do
      store = TestHost.start_store()
      view = drawer(Ria.TestQuickDrawerLive, scope(store: store))

      talk(view)
      write(view, "I can't find the Write off button.")

      {:ok, %Message{}} =
        Ria.Chat.post(TestHost, support(store), "chat-1", "Ask for stock.create.")

      assert eventually(fn ->
               has_element?(view, "#ria-chat-messages-1", "Ask for stock.create.")
             end)

      refute has_element?(view, "#ria-chat-messages-1[data-mine]")
      assert has_element?(view, "#ria-chat-messages-1", "Ana")
    end

    test "with PubSub, shows a reply at once" do
      store = TestHost.start_store()
      person = drawer(Ria.TestPubSubDrawerLive, scope(store: store))

      talk(person)
      write(person, "I can't find the Write off button.")

      agent = drawer(Ria.TestPubSubDrawerLive, support(store))
      agent |> element("#ria-open-settings") |> render_click()
      agent |> element("#ria-inbox-chat-1") |> render_click()
      agent |> form("#ria-reply-form", %{"body" => "Ask for stock.create."}) |> render_submit()

      assert has_element?(person, "#ria-chat-messages-1", "Ask for stock.create.")

      # And the person's answer reaches support at once.
      write(person, "Thanks!")
      assert has_element?(agent, "#ria-inbox-messages-2", "Thanks!")
    end

    test "ends, and another may start" do
      view = drawer(scope(store: TestHost.start_store()))
      talk(view)
      write(view, "I can't find the Write off button.")

      view |> element("#ria-chat-end") |> render_click()
      assert_receive {:close_chat, "chat-1"}
      assert has_element?(view, "#ria-chat", "This conversation has ended.")
      refute has_element?(view, "#ria-chat-form")

      view |> element("#ria-chat-new") |> render_click()
      write(view, "Another question.")
      assert_receive {:open_chat, %Conversation{subject: "Another question."}}

      assert has_element?(view, "#ria-chat-earlier", "I can't find the Write off button.")

      view |> element("#ria-chat-show-chat-1") |> render_click()
      assert has_element?(view, "#ria-chat-messages-0", "I can't find the Write off button.")
    end

    test "is the person's own: another's can't be shown" do
      store = TestHost.start_store()
      _theirs = Ria.Chat.open(TestHost, scope(store: store, user: "someone else"), "Mine.")

      view = drawer(scope(store: store))
      talk(view)

      refute has_element?(view, "#ria-chat-earlier")
      render_click(view, "chat:show", %{"id" => "chat-1"})
      refute has_element?(view, "#ria-chat-messages")
    end

    test "a closed one takes no more messages" do
      store = TestHost.start_store()
      view = drawer(scope(store: store))
      talk(view)
      write(view, "Hello?")

      :ok = Ria.Chat.close(TestHost, support(store), "chat-1")

      write(view, "Still there?")
      assert has_element?(view, "#ria-chat-error", "This conversation has ended.")
      refute_received {:post_chat, _id, _message}
    end
  end

  describe "when the settings turn it off" do
    test "the drawer goes back to the help the next time it opens" do
      store = TestHost.start_store()
      view = drawer(scope(store: store))
      talk(view)

      Agent.update(store, &%{&1 | settings: %Settings{human_chat: false}})
      render_click(view, "close", %{})
      render_click(view, "open", %{})

      refute has_element?(view, "#ria-chat")
      refute has_element?(view, "#ria-help[hidden]")
      refute has_element?(view, "#ria-open-chat")
    end
  end
end
