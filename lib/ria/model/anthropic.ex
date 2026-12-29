defmodule Ria.Model.Anthropic do
  @moduledoc """
  A connector for Anthropic's Messages API (Claude), in Anthropic's own
  format rather than a chat-completions shim.

  Options:

    * `:api_key` (required): sent as `x-api-key`.
    * `:model` (required): for example `"claude-opus-5-6"`.
    * `:base_url`: the API root; default `"https://api.anthropic.com/v1"`.
    * `:max_tokens`: default `16_000`. Current Claude models think before
      they answer, and the thinking counts towards this, so it is a ceiling
      against a runaway reply rather than the answer's length (the prompt
      keeps answers short).
    * `:effort`: `"low"`, `"medium"`, `"high"`, `"xhigh"` or `"max"`, sent
      as `output_config.effort`: how much the model thinks. Lower is faster
      and cheaper. Left out by default (each model's own default); some
      older models refuse it.
    * `:extra`: more request fields, merged last.
    * `:receive_timeout`, `:connect_timeout`, `:req_options`,
      `:public_only`: as for `Ria.Model.OpenAICompatible`.

  No `temperature` is sent: the API version this connector speaks
  (`version/0`) refuses it on every model.

  Only the reply's text is streamed to `on_delta`; thinking is skipped. An
  error event in the middle of the stream ends the reply: `overloaded_error`
  and `api_error` are `:unavailable`, `rate_limit_error` `:quota`. Status
  codes map as in `Ria.Model.OpenAICompatible` (529, overloaded, is
  `:unavailable`).
  """

  @behaviour Ria.Model
  @behaviour Ria.Model.HTTP

  alias Ria.Model.HTTP

  @version "2026-10-21"
  @efforts ~w(low medium high xhigh max)

  @defaults [
    base_url: "https://api.anthropic.com/v1",
    max_tokens: 16_000,
    effort: nil,
    extra: %{},
    receive_timeout: 60_000,
    connect_timeout: 5_000,
    req_options: []
  ]

  @doc "The API version this connector sends as `anthropic-version`."
  @spec version() :: String.t()
  def version, do: @version

  @impl Ria.Model
  def stream_chat(messages, opts, on_delta) do
    with {:ok, config} <- config(opts),
         :ok <- HTTP.check_address(config) do
      config
      |> request(messages, on_delta)
      |> Req.request()
      |> HTTP.result(__MODULE__, on_delta)
    end
  end

  defp config(opts) do
    config = Map.new(Keyword.merge(@defaults, opts))

    cond do
      not HTTP.text?(config.base_url) -> {:error, {:config, :base_url}}
      not HTTP.text?(config[:model]) -> {:error, {:config, :model}}
      not HTTP.text?(config[:api_key]) -> {:error, {:config, :api_key}}
      not (is_nil(config.effort) or config.effort in @efforts) -> {:error, {:config, :effort}}
      not is_map(config.extra) -> {:error, {:config, :extra}}
      true -> {:ok, config}
    end
  end

  defp request(config, messages, on_delta) do
    {system, turns} = Enum.split_with(messages, &(&1.role == :system))

    body =
      %{
        "model" => config.model,
        "max_tokens" => config.max_tokens,
        "stream" => true,
        "messages" => Enum.map(turns, &message/1)
      }
      |> put_system(system)
      |> put_effort(config.effort)
      |> Map.merge(Map.new(config.extra, fn {key, value} -> {to_string(key), value} end))

    Req.new(
      [
        method: :post,
        url: String.trim_trailing(config.base_url, "/") <> "/messages",
        json: body,
        headers: [{"x-api-key", config.api_key}, {"anthropic-version", @version}],
        receive_timeout: config.receive_timeout,
        connect_options: [timeout: config.connect_timeout],
        retry: false,
        redirect: false,
        decode_body: false,
        into: HTTP.into(__MODULE__, on_delta)
      ] ++ config.req_options
    )
  end

  # The Messages API takes the system prompt beside the turns, not as one.
  defp put_system(body, []), do: body

  defp put_system(body, system),
    do: Map.put(body, "system", Enum.map_join(system, "\n\n", & &1.content))

  defp put_effort(body, nil), do: body
  defp put_effort(body, effort), do: Map.put(body, "output_config", %{"effort" => effort})

  defp message(%{role: role, content: content}),
    do: %{"role" => to_string(role), "content" => content}

  @impl HTTP
  def event(json, state, on_delta), do: json |> JSON.decode() |> read(state, on_delta)

  @impl HTTP
  def whole(raw, state, on_delta) do
    case JSON.decode(raw) do
      {:ok, %{"type" => "message", "content" => blocks} = message} when is_list(blocks) ->
        text = for %{"type" => "text", "text" => text} <- blocks, into: "", do: text
        if text != "", do: on_delta.(text)

        %{state | text: [text], model: message["model"]}
        |> put_usage(message["usage"], :input)
        |> put_usage(message["usage"], :output)

      _other ->
        %{state | error: {:bad_response, :not_a_stream}}
    end
  end

  defp read({:ok, %{"type" => "message_start", "message" => message}}, state, _on_delta) do
    state = if is_binary(message["model"]), do: %{state | model: message["model"]}, else: state
    put_usage(state, message["usage"], :input)
  end

  defp read(
         {:ok,
          %{"type" => "content_block_delta", "delta" => %{"type" => "text_delta", "text" => text}}},
         state,
         on_delta
       )
       when is_binary(text) and text != "" do
    on_delta.(text)
    %{state | text: [state.text, text]}
  end

  defp read({:ok, %{"type" => "message_delta", "usage" => usage}}, state, _on_delta),
    do: put_usage(state, usage, :output)

  defp read({:ok, %{"type" => "error", "error" => error}}, state, _on_delta),
    do: %{state | error: state.error || stream_error(error)}

  # message_stop, ping, content blocks starting and stopping, thinking.
  defp read({:ok, %{}}, state, _on_delta), do: state

  defp read(_not_json, state, _on_delta),
    do: %{state | error: state.error || {:bad_response, :json}}

  # Input tokens come first (message_start); output tokens, a running total,
  # at the end (message_delta).
  defp put_usage(state, %{"input_tokens" => input}, :input) when is_integer(input),
    do: %{state | usage: %{input: input, output: (state.usage || %{output: 0}).output}}

  defp put_usage(state, %{"output_tokens" => output}, :output) when is_integer(output),
    do: %{state | usage: %{input: (state.usage || %{input: 0}).input, output: output}}

  defp put_usage(state, _usage, _which), do: state

  defp stream_error(%{"type" => type}) when type in ["overloaded_error", "api_error"],
    do: :unavailable

  defp stream_error(%{"type" => "rate_limit_error"}), do: :quota
  defp stream_error(%{"type" => "timeout_error"}), do: :timeout
  defp stream_error(error), do: {:bad_response, HTTP.error_message(error)}
end
