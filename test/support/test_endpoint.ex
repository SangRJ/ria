if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.TestEndpoint do
    @moduledoc "The endpoint the drawer's tests run on; `test/test_helper.exs` configures and starts it."
    use Phoenix.Endpoint, otp_app: :ria
  end
end
