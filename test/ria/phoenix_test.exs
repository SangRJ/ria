defmodule Ria.PhoenixTest do
  @moduledoc """
  What a Phoenix host wires up (`Ria.Phoenix`): the drawer in its root
  layout, the Help button, the page's route, and the drawer's stylesheet and
  hook.
  """
  use ExUnit.Case, async: true

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias Phoenix.LiveView.JS

  doctest Ria.Phoenix

  @css Path.expand("../../priv/static/ria.css", __DIR__)
  @js Path.expand("../../priv/static/ria.js", __DIR__)
  @markup Path.wildcard(Path.expand("../../lib/ria/phoenix/**/*.ex", __DIR__))

  describe "drawer/1" do
    test "renders the host's drawer for the root layout, even on a LiveView page" do
      conn =
        build_conn()
        |> Plug.Test.init_test_session(%{"scope" => %{test: self()}})
        |> Plug.Conn.put_private(:phoenix_endpoint, Ria.TestEndpoint)
        # A page's live_session, which the drawer must not inherit.
        |> Plug.Conn.put_private(:phoenix_live_view, :a_page_session)

      html = render_component(&Ria.Phoenix.drawer/1, conn: conn, module: Ria.TestDrawerLive)

      assert html =~ ~s(id="ria-drawer-root")
      assert html =~ ~s(phx-hook="RiaDrawer")
    end
  end

  describe "open_drawer/1" do
    test "pushes open to the drawer, after whatever else the button does" do
      assert to_json(Ria.Phoenix.open_drawer()) =~ ~s("event":"open")
      assert to_json(Ria.Phoenix.open_drawer()) =~ ~s("target":"#ria-drawer-root")

      chained = JS.hide(to: "#menu") |> Ria.Phoenix.open_drawer() |> to_json()
      assert chained =~ ~s("hide")
      assert chained =~ ~s("event":"open")
    end
  end

  describe "broadcast_chat/2" do
    test "tells the drawers watching a conversation, with its id alone" do
      start_supervised!({Phoenix.PubSub, name: __MODULE__.PubSub})
      Phoenix.PubSub.subscribe(__MODULE__.PubSub, Ria.Phoenix.chat_topic(7))

      assert Ria.Phoenix.broadcast_chat(__MODULE__.PubSub, 7) == :ok
      assert_receive {:ria_chat, 7}
      assert Ria.Phoenix.chat_topic("chat-1") == "ria:chat:chat-1"
    end
  end

  describe "route/2" do
    test "is the route of the page at a path, as the router writes it" do
      assert Ria.Phoenix.route(Ria.TestRouter, "/stock/adjustments") == "/stock/adjustments"
      assert Ria.Phoenix.route(Ria.TestRouter, "/stock/counts/42") == "/stock/counts/:id"

      assert Ria.Phoenix.route(Ria.TestRouter, "/stock/adjustments?tab=open") ==
               "/stock/adjustments"
    end

    test "is nil for no page, another site, or nonsense" do
      assert Ria.Phoenix.route(Ria.TestRouter, "/nowhere/at/all") == nil
      assert Ria.Phoenix.route(Ria.TestRouter, "stock/adjustments") == nil
      assert Ria.Phoenix.route(Ria.TestRouter, "//stock/adjustments") == nil
      assert Ria.Phoenix.route(Ria.TestRouter, "/" <> String.duplicate("a", 2_001)) == nil
      assert Ria.Phoenix.route(Ria.TestRouter, nil) == nil
    end
  end

  describe "the stylesheet" do
    test "covers every file of the drawer's markup, whose classes are all literal" do
      names = Enum.map(@markup, &Path.basename/1)
      assert "drawer_html.ex" in names
      assert "admin_html.ex" in names
      assert "chat_html.ex" in names

      for file <- @markup do
        refute File.read!(file) =~ ~r/class=\{/, "#{file} has a class worked out at run time"
      end
    end

    test "styles every ria-* class the drawer uses, and only those" do
      css = File.read!(@css)
      used = classes_in_markup()
      styled = ~r/\.(ria-[a-z0-9-]+)/ |> Regex.scan(css) |> Enum.map(&List.last/1) |> MapSet.new()

      assert MapSet.difference(used, styled) |> Enum.sort() == []
      assert MapSet.difference(styled, used) |> Enum.sort() == []
    end

    test "defines the pastel beige palette with system and explicit light/dark modes" do
      css = File.read!(@css)

      assert css =~ "--ria-accent: #e7d7c1;"
      assert css =~ "--ria-on-accent: #261d14;"
      assert css =~ "--ria-accent-ink: #7a5833;"
      assert css =~ "@media (prefers-color-scheme: dark)"
      assert css =~ ~s([data-theme="light"])
      assert css =~ ~s([data-theme="dark"])
      assert css =~ "color-scheme: var(--ria-color-scheme);"
      assert css =~ ".ria-drawer[data-peek]"
    end
  end

  describe "the hook" do
    test "is exported for the host's JavaScript, at the library's version" do
      assert File.read!(@js) =~ "export const RiaDrawer = {"

      package = Path.expand("../../package.json", __DIR__) |> File.read!() |> Jason.decode!()
      assert package["version"] == Mix.Project.config()[:version]
      assert package["module"] == "./priv/static/ria.js"
    end
  end

  defp to_json(js), do: js |> Phoenix.HTML.Safe.to_iodata() |> IO.iodata_to_binary() |> unescape()

  defp unescape(html), do: String.replace(html, "&quot;", "\"")

  # Every ria-* class in the drawer's markup, from its class="..." attributes
  # (Markdown's container, ria-markdown, included). State is shown with
  # data-* and aria-* attributes, never a class worked out at run time.
  defp classes_in_markup do
    markup = Enum.map_join(@markup, "\n", &File.read!/1)

    ~r/class="([^"]*)"/
    |> Regex.scan(markup)
    |> Enum.flat_map(fn [_attr, classes] -> String.split(classes) end)
    |> Enum.filter(&String.starts_with?(&1, "ria-"))
    |> MapSet.new()
  end
end
