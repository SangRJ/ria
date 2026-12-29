if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.TestPage do
    @moduledoc "The controller behind `Ria.TestRouter`'s pages; tests only ask the router their routes."
    use Phoenix.Controller, formats: [:html]

    def index(conn, _params), do: send_resp(conn, 200, "")
    def show(conn, _params), do: send_resp(conn, 200, "")
  end
end
