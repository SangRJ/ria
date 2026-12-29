defmodule Ria.Model.SSETest do
  use ExUnit.Case, async: true

  alias Ria.Model.SSE

  doctest Ria.Model.SSE

  test "joins an event split across many chunks, in any place" do
    stream = "data: {\"a\":1}\n\ndata: {\"b\":2}\n\ndata: [DONE]\n\n"

    for size <- 1..8 do
      chunks = stream |> String.graphemes() |> Enum.chunk_every(size) |> Enum.map(&Enum.join/1)

      {events, rest} =
        Enum.reduce(chunks, {[], ""}, fn chunk, {events, buffer} ->
          {new, buffer} = SSE.feed(buffer, chunk)
          {events ++ new, buffer}
        end)

      assert {events, rest} == {[~s({"a":1}), ~s({"b":2}), "[DONE]"], ""}, "chunks of #{size}"
    end
  end

  test "accepts CRLF line ends, even with CR and LF in different chunks" do
    {[], rest} = SSE.feed("", "data: one\r")
    assert SSE.feed(rest, "\n\r\n") == {["one"], ""}
  end

  test "skips comments and other fields, and joins multi-line data" do
    assert SSE.feed("", ": keep-alive\n\nevent: x\nid: 1\ndata: a\ndata:b\n\n") == {["a\nb"], ""}
  end

  test "flush/1 gives the data of an unfinished last event" do
    assert SSE.flush("data: last") == ["last"]
    assert SSE.flush("") == []
    assert SSE.flush(": comment") == []
  end
end
