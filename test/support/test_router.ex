if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.TestRouter do
    @moduledoc "The pages of `Ria.TestHost`, for `Ria.Phoenix.route/2`."
    use Phoenix.Router

    get("/stock/adjustments", Ria.TestPage, :index)
    get("/stock/counts/:id", Ria.TestPage, :show)
    get("/ledger/journals", Ria.TestPage, :index)
  end
end
