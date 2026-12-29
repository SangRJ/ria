defmodule Ria.Settings do
  @moduledoc """
  How Ria answers, as the people who look after it set it (in the drawer's
  settings, or through the HTTP API), kept by the host
  (`c:Ria.Host.settings/1`, `c:Ria.Host.put_settings/2`).

  Until any are saved, `%Ria.Settings{}` applies: the AI's answer from the
  host's own model (`c:Ria.Host.model/1`), with the articles under it, or
  the articles alone when the host has no model, as before settings
  existed.

  Fields:

    * `:mode`: how questions are answered (`modes/0`):
      * `:articles`: with the help articles only. No AI: free, and nothing
        leaves the system.
      * `:ai`: an AI writes each answer from the help articles; the answer
        doesn't list the articles under it.
      * `:both` (default): the AI's answer, with the articles it used under
        it, so people can read the steps word for word.
    * `:provider`: the id of a `Ria.Provider`, or `nil` to use the host's
      own model, if it has one.
    * `:base_url`: the API's address: a preset's own, or the one typed for
      `Ria.Provider.other/0`.
    * `:model`: the model's name at that address.
    * `:api_key`: the key. Never shown again: screens get `key_hint/1`, and
      `inspect/1` leaves it out. It goes with its address: changing the
      address drops a saved key, so it never reaches another API.
    * `:timeout`: seconds to wait for the AI, 5 to 600; default 60.
    * `:reasoning_effort`: how much a thinking model thinks before it
      answers: `"none"`, `"low"`, `"medium"` or `"high"`, or `nil` to leave
      each model's default. Lower is faster.
    * `:daily_limit`: AI answers per person in 24 hours, or `nil` for no
      limit. Ria counts with `c:Ria.Host.ai_answers_today/1`, so a host
      without it can't limit.
    * `:human_chat`: whether people may leave Ria for a conversation with
      a person (`Ria.Chat`), when the host keeps those; default `true`.
    * `:chat_note`: a line shown above that conversation, such as when
      someone answers ("We reply within an hour, Monday to Friday"), or
      `nil`.
    * `:position`: where the drawer's button floats, and the side its
      panel opens on (`positions/0`): `:bottom_right` (default),
      `:bottom_left`, `:top_right` or `:top_left`.
    * `:launcher`: when the drawer shows its button (`launchers/0`):
      `:always` (default), `:wide` (not on phones) or `:never`, for a
      system whose own Help button opens the drawer. A host whose layout
      has one may hide it until a company says otherwise, by returning
      `%Ria.Settings{launcher: :never}` from `c:Ria.Host.settings/1` while
      none are saved.
    * `:req_options`: passed to the connector's `Req.new/1`, for tests;
      never taken from a form.

  Whatever the settings, the articles answer when the AI can't: none set
  up, a used-up quota, a timeout or a person's daily limit.

  ## Security

  These fields are changed apart from the rest (`fields/1`), by the people
  who look after Ria's security (`Ria.Principal`'s `:security`):

    * `:guard_injection`, `:guard_bypass`, `:guard_code`: what `Ria.Guard`
      does about each kind of misuse: `:block` (stop the question and
      record it), `:flag` (answer it and record it) or `:off`. Defaults:
      block injection and code, flag bypass.
    * `:lockout_after`: how many blocked or flagged questions a person may
      ask in 24 hours before Ria stops answering them, or `nil` (default)
      for never. Ria counts with `c:Ria.Host.flags_today/1`.
    * `:max_question`: the longest question, in characters: 100 to 4000;
      default 2000.
    * `:redact`: whether personal data and secrets are taken out of
      questions before they reach the AI or the host's storage
      (`Ria.Guard.redact/1`); default `true`.

  ## Keeping them

  `to_stored/1` gives the settings as a plain map for the host's store,
  without the key, and `from_stored/2` reads them back with it. The key is
  a secret: keep it apart, encrypted at rest. `Ria.Ecto.Settings` does
  both for a host with Ecto.
  """

  alias Ria.Model.Anthropic
  alias Ria.Provider

  @derive {Inspect, except: [:api_key]}
  defstruct mode: :both,
            provider: nil,
            base_url: nil,
            model: nil,
            api_key: nil,
            timeout: 60,
            reasoning_effort: nil,
            daily_limit: nil,
            human_chat: true,
            chat_note: nil,
            position: :bottom_right,
            launcher: :always,
            guard_injection: :block,
            guard_bypass: :flag,
            guard_code: :block,
            lockout_after: nil,
            max_question: 2_000,
            redact: true,
            req_options: []

  @type mode :: :articles | :ai | :both
  @type position :: :bottom_right | :bottom_left | :top_right | :top_left
  @type launcher :: :always | :wide | :never
  @type group :: :answers | :appearance | :security

  @type t :: %__MODULE__{
          mode: mode(),
          provider: String.t() | nil,
          base_url: String.t() | nil,
          model: String.t() | nil,
          api_key: String.t() | nil,
          timeout: pos_integer(),
          reasoning_effort: String.t() | nil,
          daily_limit: non_neg_integer() | nil,
          human_chat: boolean(),
          chat_note: String.t() | nil,
          position: position(),
          launcher: launcher(),
          guard_injection: Ria.Guard.action(),
          guard_bypass: Ria.Guard.action(),
          guard_code: Ria.Guard.action(),
          lockout_after: pos_integer() | nil,
          max_question: pos_integer(),
          redact: boolean(),
          req_options: keyword()
        }

  @modes [:articles, :ai, :both]
  @positions [:bottom_right, :bottom_left, :top_right, :top_left]
  @launchers [:always, :wide, :never]
  @efforts ~w(none low medium high)
  @max_daily 100_000

  @answers ~w(mode provider base_url model api_key timeout reasoning_effort daily_limit human_chat chat_note)
  @appearance ~w(position launcher)
  @security ~w(guard_injection guard_bypass guard_code lockout_after max_question redact)
  @connection ~w(mode provider base_url model api_key)

  # {field, range, message}; a blank value is the default, or nil where
  # nil means "none".
  @numbers [
    timeout: {5..600, "must be between 5 and 600 seconds"},
    daily_limit: {0..@max_daily, "must be a number from 0 to #{@max_daily}, or empty"},
    lockout_after: {1..100, "must be a number from 1 to 100, or empty"},
    max_question: {100..4_000, "must be between 100 and 4000 characters"}
  ]

  @doc """
  Every answer mode, in the order the form lists them.

      iex> Ria.Settings.modes()
      [:articles, :ai, :both]
  """
  @spec modes() :: [mode()]
  def modes, do: @modes

  @doc """
  Where the drawer's button may float, in the order the form lists them.

      iex> Ria.Settings.positions()
      [:bottom_right, :bottom_left, :top_right, :top_left]
  """
  @spec positions() :: [position()]
  def positions, do: @positions

  @doc """
  When the drawer may show its button, in the order the form lists them.

      iex> Ria.Settings.launchers()
      [:always, :wide, :never]
  """
  @spec launchers() :: [launcher()]
  def launchers, do: @launchers

  @doc "The reasoning efforts a form may offer."
  @spec efforts() :: [String.t()]
  def efforts, do: @efforts

  @doc """
  The fields of a group, as a form's params name them: `:answers` (how Ria
  answers, the AI connection and the chat with a person), `:appearance`
  (where the drawer's button floats, and whether it shows) or `:security`.

      iex> Ria.Settings.fields(:security)
      ["guard_injection", "guard_bypass", "guard_code", "lockout_after", "max_question", "redact"]
  """
  @spec fields(group()) :: [String.t()]
  def fields(:answers), do: @answers
  def fields(:appearance), do: @appearance
  def fields(:security), do: @security

  @doc """
  The settings in force for the person behind `principal`: the host's saved
  ones, or the defaults.
  """
  @spec for(module(), Ria.Principal.t()) :: t()
  def for(host, principal), do: Ria.Host.saved_settings(host, principal) || %__MODULE__{}

  @doc """
  `settings` with `params` from a form or an API, string or atom keys. A
  field left out stays as it is; one given blank is cleared, except the key:
  a blank key keeps the saved one (`remove_key/1` takes it away).

  Returns every problem at once, as `{field, message}` pairs.

      iex> {:ok, settings} = Ria.Settings.change(%Ria.Settings{}, %{"mode" => "both", "provider" => "groq", "model" => "llama-3.3-70b-versatile", "api_key" => "gsk_0123456789abcdef"})
      iex> {settings.base_url, Ria.Settings.key_hint(settings)}
      {"https://api.groq.com/openai/v1", "cdef"}

      iex> Ria.Settings.change(%Ria.Settings{}, %{"mode" => "ai", "provider" => "groq", "timeout" => "2"})
      {:error, [timeout: "must be between 5 and 600 seconds", model: "is needed for AI answers", api_key: "is needed for Groq"]}
  """
  @spec change(t(), map()) :: {:ok, t()} | {:error, [{atom(), String.t()}]}
  def change(%__MODULE__{} = settings, params) when is_map(params) do
    params = string_keys(params)

    {changed, errors} =
      {settings, []}
      |> put_fields(settings, params)
      |> require_connection(params)

    case errors do
      [] -> {:ok, changed}
      errors -> {:error, Enum.reverse(errors)}
    end
  end

  @doc """
  The settings to keep, as a map of strings, numbers and booleans that any
  store holds (a JSON column, say), without the key: the host keeps that
  apart, encrypted. `from_stored/2` reads it back.

      iex> stored = Ria.Settings.to_stored(%Ria.Settings{mode: :articles, api_key: "sk-0123456789"})
      iex> {stored["mode"], Map.has_key?(stored, "api_key")}
      {"articles", false}
  """
  @spec to_stored(t()) :: %{String.t() => String.t() | integer() | boolean() | nil}
  def to_stored(%__MODULE__{} = settings), do: Map.delete(to_params(settings), "api_key")

  @doc """
  The settings kept as `stored` (`to_stored/1`, string or atom keys), with
  their `key`. A kept value this version of Ria doesn't take is left at its
  default, and one it doesn't know is ignored, so what a store holds never
  stops Ria from answering.

      iex> stored = %{"mode" => "ai", "provider" => "groq", "model" => "llama-3.3-70b-versatile"}
      iex> settings = Ria.Settings.from_stored(stored, "gsk_0123456789abcdef")
      iex> {settings.mode, settings.base_url, Ria.Settings.key_hint(settings)}
      {:ai, "https://api.groq.com/openai/v1", "cdef"}

      iex> settings = Ria.Settings.from_stored(%{"mode" => "telepathy", "timeout" => 30, "colour" => "red"})
      iex> {settings.mode, settings.timeout}
      {:both, 30}
  """
  @spec from_stored(map(), String.t() | nil) :: t()
  def from_stored(stored, key \\ nil) when is_map(stored) do
    params = stored |> string_keys() |> Map.put("api_key", key)

    case put_fields({%__MODULE__{}, []}, %__MODULE__{}, params) do
      {settings, []} ->
        settings

      {_settings, errors} ->
        refused = Enum.map(errors, fn {field, _message} -> Atom.to_string(field) end)

        {settings, _errors} =
          put_fields({%__MODULE__{}, []}, %__MODULE__{}, Map.drop(params, refused))

        settings
    end
  end

  @doc "`settings` without the saved key."
  @spec remove_key(t()) :: t()
  def remove_key(%__MODULE__{} = settings), do: %{settings | api_key: nil}

  @doc "Whether an AI writes the answers (`:ai` or `:both`)."
  @spec ai?(t()) :: boolean()
  def ai?(%__MODULE__{mode: mode}), do: mode in [:ai, :both]

  @doc "The settings' provider (`Ria.Provider`), or `nil` for the host's own model."
  @spec provider(t()) :: Provider.t() | nil
  def provider(%__MODULE__{provider: id}), do: Provider.get(id)

  @doc """
  The model the settings name, as `Ria.Model` takes it, or `nil` when they
  name none (the host's own model applies) or the connection isn't complete.

  An address typed for `Ria.Provider.other/0` may not be on a private
  network (`Ria.Guard.private_address?/1`), nor resolve to one when the
  connector connects, unless `:allow_private` is `true` (see
  `c:Ria.Host.allow_private_addresses?/1`): then the spec is `nil`.
  """
  @spec model_spec(t(), keyword()) :: Ria.Model.spec() | nil
  def model_spec(%__MODULE__{} = settings, opts \\ []) do
    provider = provider(settings)
    allow_private = Keyword.get(opts, :allow_private, false)

    cond do
      is_nil(provider) -> nil
      not text?(settings.base_url) or not text?(settings.model) -> nil
      provider.key == :required and is_nil(settings.api_key) -> nil
      typed_private?(settings, allow_private) -> nil
      true -> {provider.connector, options(provider.connector, settings, allow_private)}
    end
  end

  @doc """
  The model that answers for the person behind `principal` on `host`: the
  one the settings name, else the host's own (`c:Ria.Host.model/1`); `nil`
  when the settings answer with articles alone, or there is none.
  """
  @spec model(t(), module(), Ria.Principal.t()) :: Ria.Model.spec() | nil
  def model(%__MODULE__{} = settings, host, principal) do
    cond do
      not ai?(settings) ->
        nil

      provider(settings) ->
        model_spec(settings, allow_private: Ria.Host.allow_private_addresses?(host, principal))

      true ->
        Ria.Host.own_model(host, principal)
    end
  end

  @doc """
  Whether the address of `settings` is one typed for another address that
  is on a private network, which only a host may allow.
  """
  @spec private_address?(t()) :: boolean()
  def private_address?(%__MODULE__{provider: "other", base_url: url}) when is_binary(url),
    do: Ria.Guard.private_address?(url)

  def private_address?(%__MODULE__{}), do: false

  @doc """
  Whether questions leave the host's own servers: an AI answers, and it
  isn't a provider that runs on the host's server (`Ria.Provider`'s
  `:local`), or the host's own model marked `local: true`
  (`c:Ria.Host.model/1`).
  """
  @spec outside?(t(), module(), Ria.Principal.t()) :: boolean()
  def outside?(%__MODULE__{} = settings, host, principal) do
    case provider(settings) do
      %Provider{local: true} ->
        false

      _other ->
        case model(settings, host, principal) do
          nil -> false
          {_connector, options} -> not Keyword.get(options, :local, false)
        end
    end
  end

  @doc """
  What a screen may show of the saved key: its last four characters, or
  `nil` when there is none, or it is too short to show any of it.

      iex> Ria.Settings.key_hint(%Ria.Settings{api_key: "sk-0123456789abcdef"})
      "cdef"
      iex> Ria.Settings.key_hint(%Ria.Settings{api_key: "short"})
      nil
  """
  @spec key_hint(t()) :: String.t() | nil
  def key_hint(%__MODULE__{api_key: key}) when is_binary(key) do
    if String.length(key) >= 12, do: String.slice(key, -4, 4), else: nil
  end

  def key_hint(%__MODULE__{}), do: nil

  @doc "Whether a key is saved."
  @spec key?(t()) :: boolean()
  def key?(%__MODULE__{api_key: key}), do: is_binary(key) and key != ""

  @doc """
  The settings as a form's or an API's params: string keys and values, and
  never the key itself.
  """
  @spec to_params(t()) :: %{String.t() => term()}
  def to_params(%__MODULE__{} = settings) do
    %{
      "mode" => Atom.to_string(settings.mode),
      "provider" => settings.provider || "",
      "base_url" => settings.base_url || "",
      "model" => settings.model || "",
      "api_key" => "",
      "timeout" => settings.timeout,
      "reasoning_effort" => settings.reasoning_effort || "",
      "daily_limit" => settings.daily_limit,
      "human_chat" => settings.human_chat,
      "chat_note" => settings.chat_note || "",
      "position" => Atom.to_string(settings.position),
      "launcher" => Atom.to_string(settings.launcher),
      "guard_injection" => Atom.to_string(settings.guard_injection),
      "guard_bypass" => Atom.to_string(settings.guard_bypass),
      "guard_code" => Atom.to_string(settings.guard_code),
      "lockout_after" => settings.lockout_after,
      "max_question" => settings.max_question,
      "redact" => settings.redact
    }
  end

  # -- Changing --

  # Every field, each checked on its own: the connection as a whole is
  # checked apart (require_connection/2).
  defp put_fields(acc, saved, params) do
    acc
    |> put_mode(params)
    |> put_provider(params)
    |> put_base_url(params)
    |> put_text(params, :model, 200)
    |> put_number(params, :timeout)
    |> put_effort(params)
    |> put_number(params, :daily_limit)
    |> put_key(saved, params)
    |> put_boolean(params, :human_chat)
    |> put_text(params, :chat_note, 300)
    |> put_choice(params, :position, @positions)
    |> put_choice(params, :launcher, @launchers)
    |> put_choice(params, :guard_injection, Ria.Guard.actions())
    |> put_choice(params, :guard_bypass, Ria.Guard.actions())
    |> put_choice(params, :guard_code, Ria.Guard.actions())
    |> put_number(params, :lockout_after)
    |> put_number(params, :max_question)
    |> put_boolean(params, :redact)
  end

  defp string_keys(params), do: Map.new(params, fn {key, value} -> {to_string(key), value} end)

  defp put_mode({settings, errors}, %{"mode" => mode}) do
    case Enum.find(@modes, &(to_string(&1) == to_string(mode))) do
      nil -> {settings, [{:mode, "must be articles, ai or both"} | errors]}
      mode -> {%{settings | mode: mode}, errors}
    end
  end

  defp put_mode(acc, _params), do: acc

  defp put_provider({settings, errors}, %{"provider" => provider}) do
    case blank_to_nil(provider) do
      nil ->
        {%{settings | provider: nil}, errors}

      id ->
        if Provider.get(id),
          do: {%{settings | provider: id}, errors},
          else: {settings, [{:provider, "isn't one Ria knows"} | errors]}
    end
  end

  defp put_provider(acc, _params), do: acc

  # A preset's address is its own, whatever was sent; another address is
  # typed, and must be a web address.
  defp put_base_url({settings, errors}, params) do
    case {provider(settings), params} do
      {nil, _params} ->
        {%{settings | base_url: nil}, errors}

      {%Provider{base_url: url}, _params} when is_binary(url) ->
        {%{settings | base_url: url}, errors}

      {%Provider{}, %{"base_url" => url}} ->
        url = blank_to_nil(url)

        if is_nil(url) or web_address?(url),
          do: {%{settings | base_url: url}, errors},
          else: {settings, [{:base_url, "must start with http:// or https://"} | errors]}

      {%Provider{}, _params} ->
        {settings, errors}
    end
  end

  defp put_text({settings, errors}, params, field, max) do
    case Map.fetch(params, to_string(field)) do
      {:ok, value} ->
        case blank_to_nil(value) do
          nil -> {Map.put(settings, field, nil), errors}
          text when byte_size(text) > max -> {settings, [{field, too_long(max)} | errors]}
          text -> {Map.put(settings, field, text), errors}
        end

      :error ->
        {settings, errors}
    end
  end

  defp put_number({settings, errors}, params, field) do
    {range, message} = Keyword.fetch!(@numbers, field)

    case Map.fetch(params, Atom.to_string(field)) do
      :error ->
        {settings, errors}

      {:ok, value} ->
        case number(value, range) do
          :blank -> {Map.put(settings, field, blank_number(field)), errors}
          {:ok, number} -> {Map.put(settings, field, number), errors}
          :error -> {settings, [{field, message} | errors]}
        end
    end
  end

  defp number(value, range) do
    case integer(value) do
      {:ok, number} -> if number in range, do: {:ok, number}, else: :error
      other -> other
    end
  end

  # Blank means none where none is allowed, else the default.
  defp blank_number(field) when field in [:daily_limit, :lockout_after], do: nil
  defp blank_number(field), do: Map.fetch!(%__MODULE__{}, field)

  defp put_effort({settings, errors}, %{"reasoning_effort" => effort}) do
    case blank_to_nil(effort) do
      nil -> {%{settings | reasoning_effort: nil}, errors}
      effort when effort in @efforts -> {%{settings | reasoning_effort: effort}, errors}
      _other -> {settings, [{:reasoning_effort, "must be none, low, medium or high"} | errors]}
    end
  end

  defp put_effort(acc, _params), do: acc

  defp put_boolean({settings, errors}, params, field) do
    case Map.fetch(params, Atom.to_string(field)) do
      {:ok, value} when value in [true, "true", "on", "1"] ->
        {Map.put(settings, field, true), errors}

      {:ok, value} when value in [false, "false", "off", "0", "", nil] ->
        {Map.put(settings, field, false), errors}

      {:ok, _value} ->
        {settings, [{field, "must be true or false"} | errors]}

      :error ->
        {settings, errors}
    end
  end

  defp put_choice({settings, errors}, params, field, choices) do
    case Map.fetch(params, Atom.to_string(field)) do
      {:ok, value} ->
        case Enum.find(choices, &(to_string(&1) == to_string(value))) do
          nil -> {settings, [{field, "must be #{or_list(choices)}"} | errors]}
          choice -> {Map.put(settings, field, choice), errors}
        end

      :error ->
        {settings, errors}
    end
  end

  defp or_list(choices) do
    words = Enum.map(choices, &Atom.to_string/1)
    Enum.join(Enum.drop(words, -1), ", ") <> " or " <> List.last(words)
  end

  # A key typed replaces the saved one. A saved key goes with its address:
  # when the address changes it is dropped, so it never reaches another API.
  defp put_key({settings, errors}, saved, params) do
    case blank_to_nil(params["api_key"]) do
      nil when settings.base_url != saved.base_url ->
        {%{settings | api_key: nil}, errors}

      nil ->
        {settings, errors}

      key when byte_size(key) > 500 ->
        {settings, [{:api_key, too_long(500)} | errors]}

      key ->
        {%{settings | api_key: key}, errors}
    end
  end

  # With the AI answering and a provider chosen, the connection must be
  # whole. Without a provider, the host's own model answers, if it has one.
  # A field that already has a problem isn't also reported missing, and a
  # change that leaves the connection alone (security, say) isn't checked.
  defp require_connection({settings, errors} = acc, params) do
    provider = provider(settings)

    if ai?(settings) and provider != nil and Enum.any?(@connection, &Map.has_key?(params, &1)) do
      missing =
        [
          base_url: is_nil(settings.base_url) && "is needed for AI answers",
          model: is_nil(settings.model) && "is needed for AI answers",
          api_key:
            (provider.key == :required and is_nil(settings.api_key)) &&
              "is needed for #{provider.name}"
        ]
        |> Enum.filter(fn {field, message} -> message && not Keyword.has_key?(errors, field) end)

      {settings, Enum.reverse(missing) ++ errors}
    else
      acc
    end
  end

  # -- Using --

  defp options(Anthropic, settings, allow_private) do
    [
      base_url: settings.base_url,
      model: settings.model,
      api_key: settings.api_key,
      receive_timeout: settings.timeout * 1_000,
      effort: anthropic_effort(settings.reasoning_effort)
    ] ++ public_only(settings, allow_private) ++ req_options(settings)
  end

  defp options(_chat_completions, settings, allow_private) do
    extra =
      if settings.reasoning_effort,
        do: %{"reasoning_effort" => settings.reasoning_effort},
        else: %{}

    [
      base_url: settings.base_url,
      model: settings.model,
      api_key: settings.api_key,
      receive_timeout: settings.timeout * 1_000,
      extra: extra
    ] ++ public_only(settings, allow_private) ++ req_options(settings)
  end

  # A typed address is checked again when the connector connects, against
  # what its name resolves to then.
  defp public_only(%__MODULE__{provider: "other"}, false), do: [public_only: true]
  defp public_only(%__MODULE__{}, _allow_private), do: []

  defp typed_private?(settings, false), do: private_address?(settings)
  defp typed_private?(_settings, true), do: false

  # Claude can't stop thinking; the least it does is "low".
  defp anthropic_effort("none"), do: "low"
  defp anthropic_effort(effort), do: effort

  defp req_options(%__MODULE__{req_options: []}), do: []
  defp req_options(%__MODULE__{req_options: options}), do: [req_options: options]

  # -- Input --

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      text -> text
    end
  end

  defp blank_to_nil(value) when is_atom(value) and not is_nil(value), do: Atom.to_string(value)
  defp blank_to_nil(_value), do: nil

  defp integer(value) when is_integer(value), do: {:ok, value}

  defp integer(value) when is_binary(value) do
    case String.trim(value) do
      "" ->
        :blank

      text ->
        case Integer.parse(text) do
          {number, ""} -> {:ok, number}
          _other -> :error
        end
    end
  end

  defp integer(nil), do: :blank
  defp integer(_value), do: :error

  defp web_address?(url) do
    uri = URI.parse(url)
    uri.scheme in ["http", "https"] and is_binary(uri.host) and uri.host != ""
  end

  defp too_long(max), do: "must be at most #{max} characters"

  defp text?(value), do: is_binary(value) and String.trim(value) != ""
end
