defmodule Ria.Model do
  @moduledoc """
  The model that writes Ria's answers: a connector module and its options.

  Ria makes one call per question. The prompt goes in as chat messages and
  the reply streams back a piece at a time. A connector turns that into one
  provider's API:

    * `Ria.Model.OpenAICompatible`: the chat-completions format, which
      OpenAI, Google Gemini, Groq, Mistral, OpenRouter, DeepSeek and Ollama
      (local, for development) all accept;
    * `Ria.Model.Anthropic`: Anthropic's own Messages API, for Claude;
    * `Ria.Model.Fake`: a scripted reply, for tests and screen work.

  A host names its model as `{connector, options}`:

      {Ria.Model.OpenAICompatible,
       base_url: "http://localhost:11434/v1", model: "ria-dev",
       extra: %{"reasoning_effort" => "none"}}

  or lets the people who look after Ria choose one in its settings
  (`Ria.Settings`, `Ria.Provider`). The option `local: true` says the
  model runs on the host's own servers, so questions don't leave them
  (`Ria.Settings.outside?/3`); connectors ignore it.

  Errors are codes, so the caller can choose what to show: `:quota` (the
  provider's limit or credit is used up), `:timeout`, `:unavailable` (the
  provider can't be reached or failed), `:unauthorized` (a bad key),
  `:empty_reply`, `:private_address` (an address the settings may not
  use), `{:http, status}`, `{:bad_response, detail}` and
  `{:config, option}`.
  """

  @type role :: :system | :user | :assistant
  @type message :: %{role: role(), content: String.t()}
  @type spec :: {module(), keyword()}
  @type usage :: %{input: non_neg_integer(), output: non_neg_integer()}
  @type reply :: %{text: String.t(), model: String.t() | nil, usage: usage() | nil}

  @type error ::
          :quota
          | :timeout
          | :unavailable
          | :unauthorized
          | :empty_reply
          | :private_address
          | {:http, pos_integer()}
          | {:bad_response, term()}
          | {:config, atom()}

  @doc """
  Sends `messages` and streams the reply, calling `on_delta` with each new
  piece of text as it arrives. Returns the whole reply at the end.
  """
  @callback stream_chat([message()], keyword(), (String.t() -> any())) ::
              {:ok, reply()} | {:error, error()}

  @doc "Calls the connector named by `spec`."
  @spec stream_chat(spec(), [message()], (String.t() -> any())) ::
          {:ok, reply()} | {:error, error()}
  def stream_chat({module, opts}, messages, on_delta)
      when is_atom(module) and is_list(opts) and is_function(on_delta, 1) do
    module.stream_chat(messages, opts, on_delta)
  end

  @doc """
  Checks that `spec` answers: one short request, which costs a few tokens.
  Returns how long it took, in milliseconds, or the error.

  A thinking model may spend the few words it is allowed thinking and
  write nothing: it still answered, so that counts as working.

      iex> {:ok, ms} = Ria.Model.check({Ria.Model.Fake, reply: "ready"})
      iex> is_integer(ms)
      true
  """
  @spec check(spec()) :: {:ok, non_neg_integer()} | {:error, error()}
  def check({module, opts}) when is_atom(module) and is_list(opts) do
    started = System.monotonic_time(:millisecond)
    messages = [%{role: :user, content: "Reply with one word: ready."}]

    case stream_chat({module, Keyword.put(opts, :max_tokens, 64)}, messages, fn _piece -> :ok end) do
      {:ok, _reply} -> {:ok, System.monotonic_time(:millisecond) - started}
      {:error, :empty_reply} -> {:ok, System.monotonic_time(:millisecond) - started}
      {:error, error} -> {:error, error}
    end
  end
end
