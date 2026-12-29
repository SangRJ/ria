defmodule Ria.Turn do
  @moduledoc """
  One question and what came of it, handed to `c:Ria.Host.store_turn/2` so
  the host can keep the conversation, review answers and find gaps.

    * `:question`, `:page`: what was asked, and on which page.
    * `:conversation_id`: the conversation it belongs to, as the caller of
      `Ria.ask/4` named it (`:conversation_id`), or `nil`.
    * `:mode`, `:reason`, `:answer`, `:sources`: as in `Ria.Answer`
      (`:answer` is its text).
    * `:gap`: `true` when the model answered without any article, which
      means the help is missing something users ask about.
    * `:model`, `:usage`, `:latency_ms`: which model answered, its token
      counts and how long the whole question took.
    * `:flags`: the `Ria.Guard` rules the question broke, if it was
      blocked or flagged (the `Ria.Event` handed to
      `c:Ria.Host.record_event/2` has them too).

  The question is kept as the model got it: with personal data taken out
  when the settings say so (`Ria.Settings`'s `:redact`).
  """

  defstruct [
    :question,
    :page,
    :conversation_id,
    :mode,
    :reason,
    :answer,
    :model,
    :usage,
    :latency_ms,
    sources: [],
    gap: false,
    flags: []
  ]

  @type t :: %__MODULE__{
          question: String.t(),
          page: String.t() | nil,
          conversation_id: term(),
          mode: Ria.Answer.mode(),
          reason: Ria.Answer.reason() | nil,
          answer: String.t() | nil,
          model: String.t() | nil,
          usage: Ria.Model.usage() | nil,
          latency_ms: non_neg_integer(),
          sources: [String.t()],
          gap: boolean(),
          flags: [String.t()]
        }

  @doc """
  A new conversation's id (`:conversation_id`): a random UUID, version 4,
  as `Ria.Ecto.Turn` keeps it.

      iex> Ria.Turn.new_conversation_id() =~ ~r/\\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\\z/
      true
  """
  @spec new_conversation_id() :: String.t()
  def new_conversation_id do
    <<a::48, _version::4, b::12, _variant::2, c::62>> = :crypto.strong_rand_bytes(16)
    <<u0::32, u1::16, u2::16, u3::16, u4::48>> = <<a::48, 4::4, b::12, 2::2, c::62>>

    [<<u0::32>>, <<u1::16>>, <<u2::16>>, <<u3::16>>, <<u4::48>>]
    |> Enum.map_join("-", &Base.encode16(&1, case: :lower))
  end
end
