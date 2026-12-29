defmodule Ria.Model.SSE do
  @moduledoc """
  Splits a server-sent events stream into the data of each event.

  Providers stream chat replies as server-sent events: `data: {...}` lines,
  each event ended by a blank line. Network chunks don't respect those
  boundaries, so `feed/2` keeps what is left of an unfinished event and
  joins it to the next chunk.
  """

  @doc """
  Adds `chunk` to what was left over (`buffer`) and returns the data of each
  complete event, plus the new leftover.

      iex> {events, rest} = Ria.Model.SSE.feed("", "data: one\\n\\ndata: tw")
      iex> {events, rest}
      {["one"], "data: tw"}
      iex> Ria.Model.SSE.feed(rest, "o\\n\\n")
      {["two"], ""}
  """
  @spec feed(String.t(), String.t()) :: {[String.t()], String.t()}
  def feed(buffer, chunk) do
    {complete, [rest]} =
      (buffer <> chunk)
      |> String.replace("\r\n", "\n")
      |> String.split("\n\n")
      |> Enum.split(-1)

    {Enum.flat_map(complete, &data/1), rest}
  end

  @doc """
  The data of a last event that the stream ended without a blank line after.
  """
  @spec flush(String.t()) :: [String.t()]
  def flush(buffer) do
    buffer
    |> String.replace("\r\n", "\n")
    |> String.split("\n\n")
    |> Enum.flat_map(&data/1)
  end

  # An event's data lines, joined; comments (": keep-alive") and other
  # fields are skipped.
  defp data(event) do
    lines =
      for line <- String.split(event, "\n"), String.starts_with?(line, "data:") do
        line |> String.replace_prefix("data:", "") |> String.replace_prefix(" ", "")
      end

    if lines == [], do: [], else: [Enum.join(lines, "\n")]
  end
end
