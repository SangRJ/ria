defmodule Ria.Chat.Message do
  @moduledoc """
  One message in a conversation with a person (`Ria.Chat`).

    * `:id`, `:conversation_id`: the host's ids, once kept.
    * `:from`: `:user`, the person who asked for help; `:agent`, someone
      answering for support; or `:system`, a note such as "Conversation
      closed".
    * `:author`: the name to show beside it, as the host names them, or
      `nil`.
    * `:body`: plain text, at most `Ria.Chat.max_body/0` characters.
    * `:at`: when it was written.
  """

  defstruct [:id, :conversation_id, :from, :author, :body, :at]

  @type from :: :user | :agent | :system

  @type t :: %__MODULE__{
          id: term(),
          conversation_id: term(),
          from: from(),
          author: String.t() | nil,
          body: String.t(),
          at: DateTime.t() | NaiveDateTime.t() | nil
        }
end
