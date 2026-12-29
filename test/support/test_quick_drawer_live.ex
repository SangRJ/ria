if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.TestQuickDrawerLive do
    @moduledoc """
    `Ria.TestDrawerLive`, but quick: a conversation unused for 250 ms is let
    go, and an open conversation with a person is checked every 50 ms.
    """
    use Ria.Phoenix.Drawer,
      host: Ria.TestHost,
      router: Ria.TestRouter,
      idle_after: 250,
      poll_every: 50

    on_mount Ria.TestDrawerLive
  end

  defmodule Ria.TestPubSubDrawerLive do
    @moduledoc """
    `Ria.TestDrawerLive`, telling the other side of a conversation through
    `Ria.TestPubSub`. It never polls in a test's time, so what it shows
    came by the PubSub.
    """
    use Ria.Phoenix.Drawer,
      host: Ria.TestHost,
      router: Ria.TestRouter,
      pubsub: Ria.TestPubSub,
      poll_every: :timer.minutes(10)

    on_mount Ria.TestDrawerLive
  end

  defmodule Ria.TestPlainDrawerLive do
    @moduledoc """
    `Ria.TestDrawerLive` with nothing of its own: the default options, and
    the default `rate_turn/4`, the host's.
    """
    use Ria.Phoenix.Drawer, host: Ria.TestHost, router: Ria.TestRouter

    on_mount Ria.TestDrawerLive
  end

  defmodule Ria.TestBareDrawerLive do
    @moduledoc "A drawer on `Ria.TestBareHost`, which keeps no settings, articles or conversations."
    use Ria.Phoenix.Drawer, host: Ria.TestBareHost, router: Ria.TestRouter

    on_mount Ria.TestDrawerLive
  end
end
