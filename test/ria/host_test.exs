defmodule Ria.HostTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Ria.Event
  alias Ria.Host
  alias Ria.TestBareHost
  alias Ria.TestHost

  defp principal(fields \\ []),
    do: TestHost.principal(Map.merge(%{test: self()}, Map.new(fields)))

  test "tells which optional callbacks a host has" do
    assert Host.implements?(TestHost, :settings, 1)
    refute Host.implements?(TestBareHost, :settings, 1)
    refute Host.implements?(NotAModule, :settings, 1)
  end

  test "does without what a host leaves out" do
    principal = principal(model: {Ria.Model.Fake, []})

    assert Host.own_model(TestBareHost, principal) == nil
    assert Host.within_limits?(TestBareHost, principal)
    assert Host.saved_settings(TestBareHost, principal) == nil
    assert Host.written_articles(TestBareHost, principal) == []
    assert Host.flags_today(TestBareHost, principal) == nil
    refute Host.allow_private_addresses?(TestBareHost, principal)
  end

  test "allows private addresses only when the host says exactly true" do
    assert Host.allow_private_addresses?(TestHost, principal(allow_private: true))
    refute Host.allow_private_addresses?(TestHost, principal(allow_private: false))
    refute Host.allow_private_addresses?(TestHost, principal(allow_private: "yes"))
  end

  test "an event the host can't keep is logged, and nothing fails" do
    event = Event.change(:key_removed, %{})

    assert Host.record_event(TestHost, principal(), event) == :ok
    assert_received {:event, ^event}

    log =
      capture_log(fn ->
        assert Host.record_event(TestHost, principal(put_result: {:error, :down}), event) == :ok
      end)

    assert log =~ "didn't keep a key_removed event"

    log = capture_log(fn -> assert Host.record_event(TestBareHost, principal(), event) == :ok end)
    assert log =~ "keeps no events"
  end
end
