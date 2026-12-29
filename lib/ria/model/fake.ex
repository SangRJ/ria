defmodule Ria.Model.Fake do
  @moduledoc """
  A stand-in model: a scripted reply, streamed in pieces, and no network.
  For tests, and for working on screens without waiting for a real model.

  Options:

    * `:reply`: the text to answer with, or a function that gets the
      messages and returns it. By default it answers that it has no answer
      yet, citing no article (`Sources: none`).
    * `:error`: answer `{:error, error}` instead, for example `:quota`.
    * `:notify`: a pid that gets `{Ria.Model.Fake, messages}` on each call,
      so a test can check what the prompt held.
    * `:chunk`: how many characters each streamed piece holds; default `12`.
    * `:hold`: a pid. After the first piece, the model sends it
      `{Ria.Model.Fake, :holding, model}` and waits until `model` gets
      `:release` (at most 5 seconds) before streaming the rest, so a test can
      see what a screen shows while an answer streams in.
  """

  @behaviour Ria.Model

  @default_reply "I have no answer yet.\nSources: none"

  @impl true
  def stream_chat(messages, opts, on_delta) do
    case opts[:notify] do
      nil -> :ok
      pid -> send(pid, {__MODULE__, messages})
    end

    case opts[:error] do
      nil -> reply(messages, opts, on_delta)
      error -> {:error, error}
    end
  end

  defp reply(messages, opts, on_delta) do
    text =
      case Keyword.get(opts, :reply, @default_reply) do
        fun when is_function(fun, 1) -> fun.(messages)
        text when is_binary(text) -> text
      end

    text
    |> String.graphemes()
    |> Enum.chunk_every(Keyword.get(opts, :chunk, 12))
    |> Enum.map(&Enum.join/1)
    |> Enum.with_index()
    |> Enum.each(fn {piece, index} ->
      on_delta.(piece)
      if index == 0, do: hold(opts[:hold])
    end)

    {:ok, %{text: text, model: "fake", usage: %{input: 0, output: 0}}}
  end

  defp hold(nil), do: :ok

  defp hold(pid) do
    send(pid, {__MODULE__, :holding, self()})

    receive do
      :release -> :ok
    after
      5_000 -> :ok
    end
  end
end
