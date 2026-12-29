defmodule Ria.Model.OpenAICompatible do
  @moduledoc """
  A connector for providers that accept the chat-completions format (the
  one OpenAI's API defined): OpenAI, Google Gemini, Groq, Mistral,
  OpenRouter, DeepSeek, Ollama and others (`Ria.Provider` lists them).

  Options:

    * `:base_url` (required): the API root, for example
      `"http://localhost:11434/v1"` (Ollama) or
      `"https://api.groq.com/openai/v1"` (Groq).
    * `:model` (required): the model name, for example `"ria-dev"`.
    * `:api_key`: sent as a bearer token; leave it out for Ollama.
    * `:temperature`: default `0.2`, for steady rather than creative answers.
    * `:max_tokens`: the longest reply, default `800`.
    * `:extra`: more request fields, for example
      `%{"reasoning_effort" => "none"}`, which turns off a thinking model's
      thinking (Ollama, and Groq's Qwen models). Merged last, so it can
      override any field above.
    * `:receive_timeout`: how long to wait for the next piece of the reply,
      in milliseconds; default `60_000`. A local model on a laptop CPU can
      take minutes to start answering a long prompt.
    * `:connect_timeout`: default `5_000`.
    * `:req_options`: passed to `Req.new/1` last, for example
      `[plug: {Req.Test, MyStub}]` in tests.
    * `:public_only`: `true` to refuse an address on a private network, or
      a name that resolves to one (`:private_address`); `Ria.Settings`
      sets it for an address typed in the settings.

  No redirect is followed, and a reply over 2 MB is cut off
  (`{:bad_response, :too_large}`).

  Status codes become `Ria.Model` errors: 429, and 402 (the credit is used
  up), are `:quota`; 401 and 403 `:unauthorized`; 408 and 504 `:timeout`;
  other 5xx `:unavailable`. A failed request is not retried: the caller
  falls back to showing articles.
  """

  @behaviour Ria.Model
  @behaviour Ria.Model.HTTP

  alias Ria.Model.HTTP

  @defaults [
    temperature: 0.2,
    max_tokens: 800,
    extra: %{},
    receive_timeout: 60_000,
    connect_timeout: 5_000,
    req_options: []
  ]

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
      not HTTP.text?(config[:base_url]) ->
        {:error, {:config, :base_url}}

      not HTTP.text?(config[:model]) ->
        {:error, {:config, :model}}

      not (is_nil(config[:api_key]) or is_binary(config.api_key)) ->
        {:error, {:config, :api_key}}

      not is_map(config.extra) ->
        {:error, {:config, :extra}}

      true ->
        {:ok, config}
    end
  end

  defp request(config, messages, on_delta) do
    body =
      Map.merge(
        %{
          "model" => config.model,
          "messages" => Enum.map(messages, &message/1),
          "stream" => true,
          "stream_options" => %{"include_usage" => true},
          "temperature" => config.temperature,
          "max_tokens" => config.max_tokens
        },
        Map.new(config.extra, fn {key, value} -> {to_string(key), value} end)
      )

    Req.new(
      [
        method: :post,
        url: String.trim_trailing(config.base_url, "/") <> "/chat/completions",
        json: body,
        headers: auth(config[:api_key]),
        receive_timeout: config.receive_timeout,
        connect_options: [timeout: config.connect_timeout],
        retry: false,
        redirect: false,
        decode_body: false,
        into: HTTP.into(__MODULE__, on_delta)
      ] ++ config.req_options
    )
  end

  defp message(%{role: role, content: content}),
    do: %{"role" => to_string(role), "content" => content}

  defp auth(nil), do: []
  defp auth(key), do: [{"authorization", "Bearer " <> key}]

  @impl HTTP
  def event("[DONE]", state, _on_delta), do: state
  def event(json, state, on_delta), do: json |> JSON.decode() |> chunk(state, on_delta)

  @impl HTTP
  def whole(raw, state, on_delta), do: raw |> JSON.decode() |> whole_reply(state, on_delta)

  defp chunk({:ok, %{"error" => error}}, state, _on_delta),
    do: %{state | error: {:bad_response, HTTP.error_message(error)}}

  defp chunk({:ok, %{} = chunk}, state, on_delta) do
    state = state |> put_model(chunk) |> put_usage(chunk)

    case chunk do
      %{"choices" => [%{"delta" => %{"content" => content}} | _]}
      when is_binary(content) and content != "" ->
        on_delta.(content)
        %{state | text: [state.text, content]}

      _other ->
        state
    end
  end

  defp chunk(_not_json, state, _on_delta),
    do: %{state | error: state.error || {:bad_response, :json}}

  defp whole_reply(
         {:ok, %{"choices" => [%{"message" => %{"content" => content}} | _]} = body},
         state,
         on_delta
       )
       when is_binary(content) do
    if content != "", do: on_delta.(content)
    %{state | text: [content]} |> put_model(body) |> put_usage(body)
  end

  defp whole_reply(_other, state, _on_delta), do: %{state | error: {:bad_response, :not_a_stream}}

  defp put_model(state, %{"model" => model}) when is_binary(model), do: %{state | model: model}
  defp put_model(state, _chunk), do: state

  defp put_usage(state, %{"usage" => %{"prompt_tokens" => input, "completion_tokens" => output}})
       when is_integer(input) and is_integer(output),
       do: %{state | usage: %{input: input, output: output}}

  defp put_usage(state, _chunk), do: state
end
