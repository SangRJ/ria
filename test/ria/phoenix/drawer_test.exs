defmodule Ria.Phoenix.DrawerTest do
  @moduledoc """
  The help drawer (`Ria.Phoenix.Drawer`), on `Ria.TestHost`: who gets it,
  its button, the questions it offers, answers as they stream in and once
  checked, source cards, articles-only answers, feedback, the conversation
  and About. Its settings and the conversation with a person have tests of
  their own (`test/ria/phoenix/drawer/`).
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias Ria.Model.Fake
  alias Ria.Settings
  alias Ria.TestDrawerLive
  alias Ria.TestHost
  alias Ria.Turn

  @endpoint Ria.TestEndpoint

  @write_off "How do I write off damaged stock?"
  @adjustments "/stock/adjustments"
  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

  # A storekeeper: may write off and transfer stock in their branch.
  defp scope(fields \\ []) do
    Map.merge(%{test: self(), permissions: ["stock.create"]}, Map.new(fields))
  end

  defp mount(scope) do
    {:ok, view, html} = live_isolated(build_conn(), TestDrawerLive, session: %{"scope" => scope})
    {view, html}
  end

  # The drawer, opened on `path`.
  defp drawer(scope \\ scope(), path \\ @adjustments) do
    {view, _html} = mount(scope)
    render_hook(view, "page", %{"path" => path})
    render_click(view, "open", %{})
    view
  end

  defp ask(view, question) do
    view |> form("#ria-question-form", %{"question" => question}) |> render_submit()
    render_async(view, 5_000)
  end

  defp stored do
    assert_receive {:stored, %Turn{} = turn}, 5_000
    turn
  end

  defp prompt do
    assert_receive {Fake, messages}, 5_000
    Enum.map_join(messages, "\n", & &1.content)
  end

  # The access note on the first card shown.
  defp card_note(html) do
    [_all, note] = Regex.run(~r{<p class="ria-card-note">([^<]*)</p>}, html)
    note
  end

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

  # The model sends its first piece to the drawer, then tells the test it is
  # holding: two receivers, so the test may hear first. Wait until the drawer
  # shows the piece.
  defp streaming(view, tries \\ 500) do
    cond do
      has_element?(view, "#ria-streaming") ->
        view |> element("#ria-streaming") |> render()

      tries == 0 ->
        flunk("the answer never started streaming")

      true ->
        Process.sleep(10)
        streaming(view, tries - 1)
    end
  end

  describe "who gets it" do
    test "renders nothing, and ignores every event, for someone without the drawer" do
      {view, html} = mount(scope(drawer: false))
      refute html =~ "ria-panel"

      render_hook(view, "open", %{})
      render_hook(view, "ask", %{"question" => @write_off})
      refute render(view) =~ "ria-panel"
      refute_receive {:stored, _turn}, 100
    end

    test "nobody without a scope" do
      {:ok, _view, html} = live_isolated(build_conn(), TestDrawerLive, session: %{})
      refute html =~ "ria-panel"
    end
  end

  describe "its button" do
    test "floats bottom right, opens the panel, and hides while it is open" do
      {view, _html} = mount(scope())

      assert has_element?(
               view,
               ~s(#ria-drawer-root[data-position="bottom_right"][data-launcher="always"])
             )

      assert has_element?(view, "#ria-float")
      assert has_element?(view, ~s(#ria-launcher[aria-controls="ria-panel"]), "Ask R.I.A")
      assert has_element?(view, ~s(#ria-launcher-hide[data-ria-peek-trigger]))

      view |> element("#ria-launcher") |> render_click()
      assert_push_event(view, "ria:opened", %{})
      refute has_element?(view, "#ria-panel[hidden]")
      assert has_element?(view, "#ria-float[hidden]")
      assert has_element?(view, ~s(#ria-launcher[hidden][aria-expanded="true"]))
      assert has_element?(view, "#ria-launcher-hide[hidden]")

      render_click(view, "close", %{})
      refute has_element?(view, "#ria-float[hidden]")
      refute has_element?(view, "#ria-launcher[hidden]")
      refute has_element?(view, "#ria-launcher-hide[hidden]")
    end

    test "floats where the settings say, hides on phones, or isn't there at all" do
      {view, _html} = mount(scope(settings: %Settings{position: :top_left, launcher: :wide}))

      assert has_element?(
               view,
               ~s(#ria-drawer-root[data-position="top_left"][data-launcher="wide"])
             )

      assert has_element?(view, "#ria-float")
      assert has_element?(view, "#ria-launcher")
      assert has_element?(view, "#ria-launcher-hide")

      {view, _html} = mount(scope(settings: %Settings{launcher: :never}))
      refute has_element?(view, "#ria-float")
      refute has_element?(view, "#ria-launcher")
      refute has_element?(view, "#ria-launcher-hide")
      assert has_element?(view, "#ria-panel")
    end
  end

  describe "opening" do
    test "starts closed, opens on the page's questions the person may act on, and closes" do
      {view, html} = mount(scope())
      assert html =~ ~s(id="ria-drawer-root")
      assert has_element?(view, "#ria-panel[hidden]")

      render_hook(view, "page", %{"path" => @adjustments})
      render_click(view, "open", %{})
      assert_push_event(view, "ria:opened", %{})

      refute has_element?(view, "#ria-panel[hidden]")
      assert has_element?(view, "#ria-title", "R.I.A")
      refute render(view) =~ "Realtime Intelligent Assistant"
      assert view |> element("#ria-intro") |> render() =~ "Ask how to do something in TestERP"

      assert has_element?(view, "#ria-suggestions button", @write_off)

      assert has_element?(
               view,
               "#ria-suggestions button",
               "How do I send stock to another branch?"
             )

      refute render(view) =~ "How do I approve an adjustment?"

      render_click(view, "close", %{})
      assert_push_event(view, "ria:closed", %{})
      assert has_element?(view, "#ria-panel[hidden]")
    end

    test "follows the page" do
      view = drawer(scope(), "/nowhere")
      refute has_element?(view, "#ria-suggestions")

      render_hook(view, "page", %{"path" => @adjustments})
      assert has_element?(view, "#ria-suggestions")

      # Journals need access the person hasn't got.
      render_hook(view, "page", %{"path" => "/ledger/journals"})
      refute has_element?(view, "#ria-suggestions")
    end

    test "a question on offer is asked with a click, on the page showing, in a conversation" do
      view = drawer()

      view |> element("#ria-suggestions button", @write_off) |> render_click()
      assert_push_event(view, "ria:asked", %{})
      render_async(view, 5_000)

      assert %Turn{question: @write_off, page: @adjustments, conversation_id: id} = stored()
      assert id =~ @uuid
    end

    test "shows the host's example question in the box, or asks for one" do
      view = drawer()
      assert has_element?(view, ~s(#ria-question[placeholder="Type your question"]))
    end

    test "lets the box be as long as the settings allow" do
      view = drawer(scope(settings: %Settings{max_question: 300}))
      assert has_element?(view, ~s(#ria-question[maxlength="300"]))

      assert ask(view, String.duplicate("stock ", 60)) =~
               "Please keep a question under 300 characters."
    end
  end

  describe "the privacy line" do
    test "shows only when an outside AI answers" do
      outside = drawer(scope(model: {Fake, reply: "Hi"}))
      assert has_element?(outside, "#ria-privacy", "outside AI service")

      articles = drawer(scope(model: {Fake, reply: "Hi"}, settings: %Settings{mode: :articles}))
      refute has_element?(articles, "#ria-privacy")

      on_this_server = %Settings{
        provider: "ollama",
        base_url: "http://localhost:11434/v1",
        model: "llama3"
      }

      refute has_element?(drawer(scope(settings: on_this_server)), "#ria-privacy")
    end
  end

  describe "with no model" do
    test "answers with the help articles: their steps and a link to their page" do
      view = drawer()
      html = ask(view, @write_off)

      assert html =~ "Here is what the help articles say:"
      assert html =~ "WRITE-OFF-STEPS"
      assert has_element?(view, "#turns-turn-1-card-0", "Write off stock")

      assert has_element?(
               view,
               ~s(#turns-turn-1-card-0-open[href="#{@adjustments}"]),
               "Open Adjustments"
             )

      refute has_element?(view, "#ria-privacy")
      refute has_element?(view, "#ria-intro")

      assert %Turn{mode: :articles_only, reason: :off} = stored()
    end

    test "never shows steps the person may not follow, nor what they lack: only whom to ask" do
      html = scope(permissions: []) |> drawer() |> ask(@write_off)

      refute html =~ "WRITE-OFF-STEPS"
      assert card_note(html) == "Ask your administrator."
      refute html =~ "Stock Manager"
      refute html =~ "stock.create"
    end

    test "says where the person may do it instead, with the steps" do
      html =
        [permissions: [], elsewhere: %{"stock.create" => ["Ndola"]}]
        |> scope()
        |> drawer()
        |> ask(@write_off)

      assert html =~ "You can do this in Ndola only. Switch branch first."
      assert html =~ "WRITE-OFF-STEPS"
    end

    test "nor which module the person's company hasn't got" do
      html = [modules: ["ledger"]] |> scope() |> drawer() |> ask(@write_off)

      assert card_note(html) == "Ask your administrator."
      refute html =~ "WRITE-OFF-STEPS"
      refute html =~ "switched on"
    end
  end

  describe "with a model" do
    test "streams the answer as text, then shows it checked, with its sources" do
      reply = "Open **Stock > Adjustments** and pick Damaged.\nSources: stock.write-off"
      view = drawer(scope(model: {Fake, reply: reply, hold: self()}))

      view |> form("#ria-question-form", %{"question" => @write_off}) |> render_submit()
      assert_receive {Fake, :holding, model}, 5_000

      assert view |> element("#ria-pending") |> render() =~ @write_off
      assert streaming(view) =~ "Open **Stock"
      assert has_element?(view, "#ria-send[disabled]")
      refute has_element?(view, "#ria-intro")

      send(model, :release)
      html = render_async(view, 5_000)

      refute has_element?(view, "#ria-pending")
      assert html =~ "<strong>Stock &gt; Adjustments</strong>"
      refute html =~ "Sources:"
      assert has_element?(view, "#turns-turn-1-card-0", "Write off stock")
      assert has_element?(view, "#ria-privacy", "outside AI service")

      assert %Turn{mode: :ai, model: "fake", sources: ["stock.write-off"]} = stored()
    end

    test "may be stopped while it streams in, and asked again" do
      reply = "Open Stock.\nSources: stock.write-off"
      view = drawer(scope(model: {Fake, reply: reply, hold: self()}))

      view |> form("#ria-question-form", %{"question" => @write_off}) |> render_submit()
      assert_receive {Fake, :holding, model}, 5_000
      _streaming = streaming(view)
      down = Process.monitor(model)

      view |> element("#ria-stop") |> render_click()
      assert_receive {:DOWN, ^down, :process, ^model, _reason}, 5_000

      refute has_element?(view, "#ria-pending")
      assert has_element?(view, "#ria-notice", "Stopped.")
      refute_received {:stored, _turn}

      view |> element("#ria-retry") |> render_click()
      assert_receive {Fake, :holding, model}, 5_000
      send(model, :release)
      render_async(view, 5_000)

      assert %Turn{question: @write_off} = stored()
      refute has_element?(view, "#ria-notice")
    end

    test "can be copied" do
      reply = "Open **Stock > Adjustments**.\nSources: stock.write-off"
      view = drawer(scope(model: {Fake, reply: reply}))
      ask(view, @write_off)

      assert has_element?(view, "#turns-turn-1-text", "Stock > Adjustments")
      copy = view |> element("#turns-turn-1-copy") |> render()
      assert copy =~ "ria:copy"
      assert copy =~ "#turns-turn-1-text"
    end

    test "hides the Sources line while it streams in" do
      model = {Fake, reply: "Open Stock.\nSources: stock.write-off", chunk: 24, hold: self()}
      view = drawer(scope(model: model))

      view |> form("#ria-question-form", %{"question" => @write_off}) |> render_submit()
      assert_receive {Fake, :holding, model}, 5_000

      streaming = streaming(view)
      assert streaming =~ "Open Stock."
      refute streaming =~ "Sources"

      send(model, :release)
      render_async(view, 5_000)
    end

    test "links to pages open them beside the drawer; other links are dropped" do
      reply =
        "Open [Adjustments](/stock/adjustments), not [this](https://example.com).\nSources: none"

      html = [model: {Fake, reply: reply}] |> scope() |> drawer() |> ask(@write_off)

      assert html =~
               ~s(<a href="/stock/adjustments" data-phx-link="redirect" data-phx-link-state="push">Adjustments</a>)

      refute html =~ "example.com"
    end

    test "carries the conversation into follow-ups, until a new one starts" do
      reply = "Open Adjustments.\nSources: stock.write-off"
      view = drawer(scope(model: {Fake, reply: reply, notify: self()}))

      ask(view, @write_off)
      _first = prompt()
      ask(view, "And if it was only one bag?")
      assert prompt() =~ @write_off

      view |> element("#ria-new") |> render_click()
      refute has_element?(view, "#ria-turns article")
      assert has_element?(view, "#ria-suggestions")

      ask(view, "How do I send stock to another branch?")
      refute prompt() =~ @write_off

      [first, second, third] = [stored(), stored(), stored()]
      assert first.conversation_id == second.conversation_id
      refute third.conversation_id == first.conversation_id
    end

    test "says when AI answers are unavailable, or used up for today, and answers with the articles" do
      html = [model: {Fake, error: :quota}] |> scope() |> drawer() |> ask(@write_off)

      assert html =~ "AI answers are unavailable right now. Here is what the help articles say:"
      assert html =~ "WRITE-OFF-STEPS"

      html =
        [model: {Fake, reply: "Hi"}, within_limits: false]
        |> scope()
        |> drawer()
        |> ask(@write_off)

      assert html =~ "You&#39;ve had today&#39;s AI answers. Here is what the help articles say:"
    end
  end

  describe "a question" do
    test "about anything else is declined" do
      html = scope() |> drawer() |> ask("Who won the cup final?")
      assert html =~ "I can only help with questions about TestERP."
    end

    test "too long is refused, and a full conversation must start again" do
      view = drawer()

      assert ask(view, String.duplicate("stock ", 400)) =~ "Please keep a question under 2000"
      refute_received {:stored, _turn}

      for _ <- 1..20, do: ask(view, @write_off)
      assert ask(view, @write_off) =~ "This conversation is full."

      view |> element("#ria-notice-new") |> render_click()
      refute has_element?(view, "#ria-notice")
      refute ask(view, @write_off) =~ "This conversation is full."
    end

    test "that fails says so, and the drawer carries on" do
      view = drawer(scope(store_result: :unexpected))

      assert capture_log(fn -> ask(view, @write_off) end) =~ "Ria could not answer"
      assert has_element?(view, "#ria-notice", "Something went wrong while answering.")
      refute has_element?(view, "#ria-pending")
      assert %Turn{question: @write_off} = stored()

      assert capture_log(fn ->
               view |> element("#ria-retry") |> render_click()
               render_async(view, 5_000)
             end) =~ "Ria could not answer"

      assert %Turn{question: @write_off} = stored()
    end
  end

  describe "talking to a person" do
    test "is offered when the host keeps conversations, and under answers that didn't help" do
      view = drawer(scope(store: TestHost.start_store()))
      assert has_element?(view, "#ria-open-chat")

      ask(view, "Who won the cup final?")
      assert has_element?(view, "#turns-turn-1-talk", "Talk to a person")

      # An answer with its articles helped: no offer under it.
      ask(view, @write_off)
      refute has_element?(view, "#turns-turn-2-talk")
    end

    test "is offered after a thumbs down" do
      view = drawer(scope(store: TestHost.start_store(), store_result: {:ok, "turn-7"}))
      ask(view, @write_off)

      assert has_element?(view, "#turns-turn-1-thanks-talk", "Talk to a person")
    end

    test "isn't, once the settings turn it off" do
      view = drawer(scope(settings: %Settings{human_chat: false}))
      refute has_element?(view, "#ria-open-chat")

      ask(view, "Who won the cup final?")
      refute has_element?(view, "#turns-turn-1-talk")
    end

    test "isn't, when the host keeps no conversations" do
      {:ok, view, _html} =
        live_isolated(build_conn(), Ria.TestBareDrawerLive, session: %{"scope" => scope()})

      render_click(view, "open", %{})
      refute has_element?(view, "#ria-open-chat")
      refute has_element?(view, "#ria-open-settings")

      render_click(view, "view", %{"to" => "chat"})
      assert has_element?(view, "#ria-notice", "Talking to a person isn't available")
      refute has_element?(view, "#ria-chat")
    end
  end

  describe "About" do
    test "says what it is, and who conjured it up" do
      view = drawer()
      view |> element("#ria-open-about") |> render_click()

      assert has_element?(view, "#ria-title", "About R.I.A")
      assert has_element?(view, "#ria-about", "helps you get things done in TestERP")
      assert has_element?(view, "#ria-version", "R.I.A #{Application.spec(:ria, :vsn)}")

      # The sandbox opens beside the system, not in its place.
      assert has_element?(
               view,
               ~s(#ria-sandbox[href="https://ria-sandbox.onrender.com"][target="_blank"][rel="noopener noreferrer"]),
               "Try R.I.A in its sandbox"
             )

      assert has_element?(view, "#ria-signoff", "Conjured up by SangRogers")
      assert has_element?(view, ~s(#ria-author-github[href="https://github.com/SangRJ"]))
      assert has_element?(view, ~s(#ria-author-email[href="mailto:sangalerogers@gmail.com"]))

      assert has_element?(
               view,
               ~s(#ria-author-linkedin[href="https://www.linkedin.com/in/rogers-sangale"])
             )

      # The help waits, hidden, with its conversation.
      assert has_element?(view, "#ria-help[hidden]")
      view |> element("#ria-back") |> render_click()
      refute has_element?(view, "#ria-help[hidden]")
      refute has_element?(view, "#ria-about")
    end
  end

  describe "a conversation left unused" do
    test "is let go, and the next question starts a new one" do
      {:ok, view, _html} =
        live_isolated(build_conn(), Ria.TestQuickDrawerLive, session: %{"scope" => scope()})

      render_hook(view, "page", %{"path" => @adjustments})
      render_click(view, "open", %{})

      ask(view, @write_off)
      %Turn{conversation_id: first} = stored()
      assert has_element?(view, "#ria-turns article")

      assert eventually(fn -> has_element?(view, "#ria-intro") end)
      refute has_element?(view, "#ria-turns article")

      ask(view, @write_off)
      %Turn{conversation_id: second} = stored()
      refute second == first
    end

    test "is kept while questions keep coming" do
      view = drawer()
      ask(view, @write_off)
      ask(view, "And if it was only one bag?")

      assert [%Turn{conversation_id: id}, %Turn{conversation_id: id}] = [stored(), stored()]
    end
  end

  describe "feedback" do
    test "keeps a thumbs up, or a thumbs down and what was wrong" do
      view = drawer(scope(store_result: {:ok, "turn-7"}))
      ask(view, @write_off)

      view |> element("#turns-turn-1-up") |> render_click()
      assert_receive {:rated, "turn-7", 1, nil}

      view |> element("#turns-turn-1-down") |> render_click()
      assert_receive {:rated, "turn-7", -1, nil}

      view
      |> form("#turns-turn-1-comment", %{"comment" => "It named the wrong page"})
      |> render_submit()

      assert_receive {:rated, "turn-7", -1, "It named the wrong page"}

      view |> form("#turns-turn-1-comment", %{"comment" => "  "}) |> render_submit()
      assert_receive {:rated, "turn-7", -1, nil}
    end

    test "is offered only for answers the host kept" do
      view = drawer()
      ask(view, @write_off)
      refute has_element?(view, "#turns-turn-1-up")
    end

    test "goes to the host's rate_turn/4 when the drawer has none of its own" do
      {:ok, view, _html} =
        live_isolated(build_conn(), Ria.TestPlainDrawerLive,
          session: %{"scope" => scope(store_result: {:ok, "turn-9"})}
        )

      render_hook(view, "page", %{"path" => @adjustments})
      render_click(view, "open", %{})
      ask(view, @write_off)

      view |> element("#turns-turn-1-up") |> render_click()
      assert_receive {:rated, "turn-9", 1, nil}
    end

    test "that the host can't keep is logged" do
      view = drawer(scope(store_result: {:ok, "turn-7"}, rate_result: {:error, :not_found}))
      ask(view, @write_off)

      assert capture_log(fn -> view |> element("#turns-turn-1-up") |> render_click() end) =~
               "Ria could not keep a rating: :not_found"
    end
  end
end
