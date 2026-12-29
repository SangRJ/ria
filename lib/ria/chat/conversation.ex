defmodule Ria.Chat.Conversation do
  @moduledoc """
  A conversation with a person (`Ria.Chat`).

    * `:id`: the host's id for it, once kept.
    * `:status`: `:open`, or `:closed` once someone ended it.
    * `:subject`: the first line of the first message.
    * `:page`: the route of the page it started on, or `nil`.
    * `:transcript`: what the person asked Ria first, and its answers, as
      `%{question: text, answer: text | nil}`, oldest first, for whoever
      answers.
    * `:messages`: `Ria.Chat.Message`s, oldest first, when loaded
      (`c:Ria.Host.chat/2`); a list's entries may leave them out.
    * `:user`: who started it, as the host names them for support, or
      `nil`.
    * `:agent`: who answers it, as the host names them, or `nil` while
      waiting.
    * `:waiting`: `true` when the last message is the person's, so support
      owes a reply. The host sets it in lists.
    * `:updated_at`: the time of the last message.
  """

  defstruct [
    :id,
    :subject,
    :page,
    :user,
    :agent,
    :updated_at,
    status: :open,
    waiting: false,
    transcript: [],
    messages: []
  ]

  @type status :: :open | :closed

  @type t :: %__MODULE__{
          id: term(),
          status: status(),
          subject: String.t() | nil,
          page: String.t() | nil,
          transcript: [%{question: String.t(), answer: String.t() | nil}],
          messages: [Ria.Chat.Message.t()],
          user: String.t() | nil,
          agent: String.t() | nil,
          waiting: boolean(),
          updated_at: DateTime.t() | NaiveDateTime.t() | nil
        }
end
