# The drawer's tests (test/ria/phoenix) need an endpoint to render on.
if Code.ensure_loaded?(Phoenix.LiveView) do
  Application.put_env(:ria, Ria.TestEndpoint,
    secret_key_base: String.duplicate("ria-test-secret-", 4),
    live_view: [signing_salt: "ria-test-salt"],
    server: false
  )

  {:ok, _apps} = Application.ensure_all_started(:phoenix_live_view)
  {:ok, _endpoint} = Ria.TestEndpoint.start_link()
  {:ok, _pubsub} = Phoenix.PubSub.Supervisor.start_link(name: Ria.TestPubSub)
end

# The storage tests (test/ria/ecto) run migrations on a repo that keeps
# no database: its adapter hands each command back to the test.
if Code.ensure_loaded?(Ecto.Migration) do
  {:ok, _repo} = Ria.TestRepo.start_link()
end

Logger.configure(level: :warning)
ExUnit.start()
