defmodule Ria.Event do
  @moduledoc """
  Something the people who look after Ria's security should know about.
  Ria hands each to the host (`c:Ria.Host.record_event/2`), which keeps it
  for the drawer's Security tab (`c:Ria.Host.events/1`) and may alert
  whoever should know at once: an e-mail to the company's administrators,
  a message to its security channel.

  Kinds (`:kind`):

    * a question `Ria.Guard` blocked or flagged: `:injection`, `:bypass` or
      `:code`, as the guard's categories;
    * `:leak`: an answer that repeated the hidden prompt, never shown;
    * `:locked_out`: a question from someone past the settings' lockout
      (`Ria.Settings`'s `:lockout_after`), not answered;
    * a change to Ria itself, for the audit trail: `:settings_changed`,
      `:security_changed`, `:key_removed`, `:article_saved`,
      `:article_deleted`.

  Fields:

    * `:kind`, as above, and `:action`: `:blocked`, `:flagged` or, for a
      change, `:recorded`.
    * `:rules`: for a question, the `Ria.Guard` rules it broke.
    * `:question`, `:page`: what was asked (personal data taken out, if the
      settings say so) and the page it was asked on.
    * `:details`: for a change, what changed: the fields, never their
      values when one is a key; an article's id and title.
    * `:at`: when, in UTC.
    * `:user`, `:id`: for the host to fill when it lists events, so the
      screen can say who (as the host names them).

  Who did it isn't a field: the host knows from the principal it gets with
  the event.
  """

  @question_kinds [:injection, :bypass, :code, :leak]
  @kinds @question_kinds ++
           [
             :locked_out,
             :settings_changed,
             :security_changed,
             :key_removed,
             :article_saved,
             :article_deleted
           ]
  @actions [:blocked, :flagged, :recorded]
  @max_question 500

  defstruct [:kind, :action, :question, :page, :at, :user, :id, rules: [], details: %{}]

  @type kind ::
          :injection
          | :bypass
          | :code
          | :leak
          | :locked_out
          | :settings_changed
          | :security_changed
          | :key_removed
          | :article_saved
          | :article_deleted

  @type action :: :blocked | :flagged | :recorded

  @type t :: %__MODULE__{
          kind: kind(),
          action: action(),
          rules: [String.t()],
          question: String.t() | nil,
          page: String.t() | nil,
          details: map(),
          at: DateTime.t() | NaiveDateTime.t() | nil,
          user: String.t() | nil,
          id: term()
        }

  @doc """
  Every kind of event.

      iex> Ria.Event.kinds()
      [:injection, :bypass, :code, :leak, :locked_out, :settings_changed, :security_changed, :key_removed, :article_saved, :article_deleted]
  """
  @spec kinds() :: [kind()]
  def kinds, do: @kinds

  @doc """
  The kinds that count towards a lockout (`c:Ria.Host.flags_today/1`):
  questions the guard blocked or flagged, and leaks. A locked-out person's
  later questions don't.
  """
  @spec question_kinds() :: [kind()]
  def question_kinds, do: @question_kinds

  @doc "Every action."
  @spec actions() :: [action()]
  def actions, do: @actions

  @doc false
  @spec question(kind(), action(), String.t(), keyword()) :: t()
  def question(kind, action, question, opts \\ []) do
    %__MODULE__{
      kind: kind,
      action: action,
      rules: Keyword.get(opts, :rules, []),
      question: String.slice(question, 0, @max_question),
      page: opts[:page],
      at: DateTime.utc_now()
    }
  end

  @doc false
  @spec change(kind(), map()) :: t()
  def change(kind, details) do
    %__MODULE__{kind: kind, action: :recorded, details: details, at: DateTime.utc_now()}
  end
end
