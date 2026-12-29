defmodule Ria.Answer do
  @moduledoc """
  What `Ria.ask/4` gives back for a question.

    * `:mode`:
      * `:ai`: the model answered; `:text` is its answer.
      * `:articles_only`: no model answer (see `:reason`); show the
        `:cards`, the best matching articles, instead.
      * `:declined`: the question isn't about the system, or may not be
        answered (see `:reason`); `:text` says so.
    * `:text`: Markdown, links already limited to pages the user can open,
      or `nil` in articles-only mode. Render it escaped.
    * `:reason`: why there is no model answer: `:off` (no model set),
      `:daily_limit`, `:quota`, `:timeout`, `:unavailable` or `:error`;
      for a declined question, `:blocked` (`Ria.Guard` stopped it, or the
      model's reply leaked its prompt) or `:locked_out` (the person is past
      the settings' lockout), else `nil`.
    * `:sources`: the ids of the articles the answer used.
    * `:cards`: those articles (or the best matches, in articles-only mode)
      as `Ria.Card`s.
    * `:turn_id`: the id the host stored the question under, if its
      `c:Ria.Host.store_turn/2` gave one.
  """

  defstruct [:mode, :text, :reason, :turn_id, sources: [], cards: []]

  @modes [:ai, :articles_only, :declined]
  @reasons [:off, :daily_limit, :quota, :timeout, :unavailable, :error, :blocked, :locked_out]
  @failed [:quota, :timeout, :unavailable, :error]

  @type mode :: :ai | :articles_only | :declined
  @type reason ::
          :off | :daily_limit | :quota | :timeout | :unavailable | :error | :blocked | :locked_out

  @type t :: %__MODULE__{
          mode: mode(),
          text: String.t() | nil,
          reason: reason() | nil,
          sources: [String.t()],
          cards: [Ria.Card.t()],
          turn_id: term()
        }

  @doc """
  Every `:mode` an answer can have.

      iex> Ria.Answer.modes()
      [:ai, :articles_only, :declined]
  """
  @spec modes() :: [mode()]
  def modes, do: @modes

  @doc """
  Every `:reason` an answer can give for having no model answer.

      iex> Ria.Answer.reasons()
      [:off, :daily_limit, :quota, :timeout, :unavailable, :error, :blocked, :locked_out]
  """
  @spec reasons() :: [reason()]
  def reasons, do: @reasons

  @doc """
  The reasons meaning the model was asked and failed. Such a question still
  counts towards a daily limit, as a model answer does.

      iex> Ria.Answer.failed_reasons()
      [:quota, :timeout, :unavailable, :error]
  """
  @spec failed_reasons() :: [reason()]
  def failed_reasons, do: @failed
end
