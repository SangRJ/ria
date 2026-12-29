defmodule Ria.Model.FakeTest do
  use ExUnit.Case, async: true

  alias Ria.Model.Fake

  @messages [%{role: :user, content: "Hi"}]

  defp collect(opts) do
    test = self()
    result = Ria.Model.stream_chat({Fake, opts}, @messages, &send(test, {:piece, &1}))
    {result, pieces()}
  end

  defp pieces do
    receive do
      {:piece, piece} -> [piece | pieces()]
    after
      0 -> []
    end
  end

  test "streams the scripted reply in pieces" do
    assert {{:ok, reply}, pieces} = collect(reply: "Open Adjustments.\nSources: x", chunk: 5)

    assert reply == %{
             text: "Open Adjustments.\nSources: x",
             model: "fake",
             usage: %{input: 0, output: 0}
           }

    assert pieces == ["Open ", "Adjus", "tment", "s.\nSo", "urces", ": x"]
  end

  test "a reply function gets the messages" do
    assert {{:ok, %{text: "1 messages"}}, _} = collect(reply: &"#{length(&1)} messages")
  end

  test "answers with no sources by default" do
    assert {{:ok, %{text: text}}, _} = collect([])
    assert text =~ "Sources: none"
  end

  test "returns a scripted error, streaming nothing" do
    assert {{:error, :quota}, []} = collect(error: :quota)
  end

  test "with :hold, waits after the first piece until released" do
    test = self()

    model =
      spawn(fn ->
        result =
          Ria.Model.stream_chat(
            {Fake, reply: "Open Adjustments.", chunk: 5, hold: test},
            @messages,
            &send(test, {:piece, &1})
          )

        send(test, {:done, result})
      end)

    assert_receive {:piece, "Open "}, 5_000
    assert_receive {Fake, :holding, ^model}, 5_000
    refute_received {:piece, _rest}
    refute_received {:done, _result}

    send(model, :release)
    assert_receive {:done, {:ok, %{text: "Open Adjustments."}}}, 5_000
    assert pieces() == ["Adjus", "tment", "s."]
  end

  test "tells :notify what it was sent" do
    collect(notify: self())
    assert_received {Fake, @messages}
  end
end
