if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.Phoenix do
    @moduledoc """
    The help drawer for a Phoenix host: what its layouts call. Compiled only
    when the host has `phoenix_live_view`.

    A host plugs the drawer in with:

      1. its drawer, a LiveView made with `use Ria.Phoenix.Drawer`;
      2. `drawer/1` in its root layout, which renders that LiveView beside
         the page's, so a conversation survives moving between pages;
      3. the `RiaDrawer` hook (`import { RiaDrawer } from "ria"`) in its
         LiveSocket's hooks;
      4. the stylesheet: `@import "../../deps/ria/priv/static/ria.css";` in
         its CSS, and its colours in the `--ria-*` variables that file lists.

    The drawer floats its own button, where its settings say. A host may
    add its own Help button too, whose `phx-click` is `open_drawer/1`, with
    `aria-controls="ria-panel"` (the focus returns to it on close), and
    hide the floating one (`Ria.Settings`'s `:launcher`).

    The drawer's ids (`ria-drawer-root`, `ria-panel`) are fixed: one drawer
    per page.
    """

    use Phoenix.Component

    alias Phoenix.LiveView.JS

    @root "#ria-drawer-root"
    @chat_topic "ria:chat:"

    @doc """
    Renders the host's drawer, `module` (`use Ria.Phoenix.Drawer`), for the
    root layout: a LiveView of its own beside the page's. Render it only for
    people who get the drawer.

        <Ria.Phoenix.drawer :if={App.Ria.enabled?(@current_scope)} conn={@conn} module={AppWeb.Ria.DrawerLive} />

    On a LiveView page the conn names the page's `live_session`, and a
    LiveView rendered from it would run that session's `on_mount` hooks,
    which need the router. The drawer is no page: it runs its own.
    """
    attr(:conn, Plug.Conn, required: true)
    attr(:module, :atom, required: true, doc: "the host's drawer (`use Ria.Phoenix.Drawer`)")

    def drawer(assigns) do
      ~H"""
      {live_render(standalone(@conn), @module)}
      """
    end

    defp standalone(conn), do: Plug.Conn.put_private(conn, :phoenix_live_view, nil)

    @doc """
    The `phx-click` of a Help button: opens the drawer.

        <button aria-controls="ria-panel" phx-click={Ria.Phoenix.open_drawer()}>Help</button>
    """
    @spec open_drawer(JS.t()) :: JS.t()
    def open_drawer(js \\ %JS{}), do: JS.push(js, "open", target: @root)

    @doc """
    The route of the page at `path` in `router`, as the router writes it
    (`"/stock/counts/:id"` for `"/stock/counts/42"`), or `nil` when `path`
    is no page. The drawer's hook gives the path; Ria wants the route.

        Ria.Phoenix.route(AppWeb.Router, "/stock/counts/42")
        #=> "/stock/counts/:id"
    """
    @spec route(module(), String.t()) :: String.t() | nil
    def route(router, "/" <> _rest = path) when byte_size(path) <= 2_000 do
      if String.starts_with?(path, "//") do
        nil
      else
        path = path |> String.split(["?", "#"], parts: 2) |> hd()

        case Phoenix.Router.route_info(router, "GET", path, "") do
          %{route: route} -> route
          :error -> nil
        end
      end
    end

    def route(_router, _path), do: nil

    @doc """
    Tells the drawers showing the conversation with `id` (`Ria.Chat`) that
    it changed, so they show it again at once. The drawers call it
    themselves; a host calls it when its own tools add a message, such as a
    reply from its help desk. Needs the drawer's `:pubsub` option.

    The message carries only the id: each drawer asks the host again, as
    the person it shows, so nobody sees a conversation they may not.
    """
    @spec broadcast_chat(atom(), term()) :: :ok | {:error, term()}
    def broadcast_chat(pubsub, id),
      do: Phoenix.PubSub.broadcast(pubsub, chat_topic(id), {:ria_chat, id})

    @doc """
    The `Phoenix.PubSub` topic of the conversation with `id`.

        iex> Ria.Phoenix.chat_topic(42)
        "ria:chat:42"
    """
    @spec chat_topic(term()) :: String.t()
    def chat_topic(id), do: @chat_topic <> to_string(id)
  end
end
