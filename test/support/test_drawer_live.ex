if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.TestDrawerLive do
    @moduledoc """
    A drawer for tests, on `Ria.TestHost`. Its session's `"scope"` is the
    test host's scope, plus:

      * `:drawer`: `false` when the person doesn't get the drawer;
      * `:rate_result`: what `rate_turn/4` returns (default `:ok`); each
        rating is sent to the test as `{:rated, turn_id, rating, comment}`.
    """
    use Ria.Phoenix.Drawer, host: Ria.TestHost, router: Ria.TestRouter

    on_mount(Ria.TestDrawerLive)

    def on_mount(:default, _params, session, socket),
      do: {:cont, Phoenix.Component.assign(socket, :current_scope, session["scope"])}

    @impl Ria.Phoenix.Drawer
    def enabled?(scope), do: is_map(scope) and Map.get(scope, :drawer, true)

    @impl Ria.Phoenix.Drawer
    def rate_turn(scope, turn_id, rating, comment) do
      send(scope.test, {:rated, turn_id, rating, comment})
      Map.get(scope, :rate_result, :ok)
    end
  end
end
