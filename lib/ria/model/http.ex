defmodule Ria.Model.HTTP do
  @moduledoc false
  # The streamed POST every HTTP connector makes (Ria.Model.OpenAICompatible,
  # Ria.Model.Anthropic): server-sent events read as they arrive, the reply's
  # state carried on the response so nothing outlives the call, and failures
  # turned into Ria.Model errors. A connector gives what differs: how it reads
  # one event, and a reply that came whole instead of streamed.
  #
  # Status codes: 429 and 402 (credit used up) are :quota; 401 and 403
  # :unauthorized; 408 and 504 :timeout; other 5xx (529, overloaded, too)
  # :unavailable; anything else {:http, status}. Nothing is retried: the
  # caller falls back to showing articles.
  #
  # Safety: no redirects are followed; a reply over @max_bytes is cut off
  # ({:bad_response, :too_large}); with `public_only: true` (an address
  # typed in the settings), an address that resolves to a private network
  # is refused before connecting (:private_address).

  require Logger

  alias Ria.Model.SSE

  @max_bytes 2_000_000

  @type on_delta :: (String.t() -> any())

  @type state :: %{
          buffer: String.t(),
          raw: iodata(),
          bytes: non_neg_integer(),
          text: iodata(),
          events: non_neg_integer(),
          model: String.t() | nil,
          usage: Ria.Model.usage() | nil,
          error: Ria.Model.error() | nil
        }

  @doc "Reads the data of one server-sent event into the state."
  @callback event(String.t(), state(), on_delta()) :: state()

  @doc "Reads a reply that came as one JSON body instead of a stream."
  @callback whole(String.t(), state(), on_delta()) :: state()

  @doc "The request's `:into` option: reads the stream as it arrives."
  @spec into(module(), on_delta()) :: function()
  def into(connector, on_delta) do
    fn {:data, data}, {req, resp} ->
      state = state(resp)
      state = %{state | raw: [state.raw, data], bytes: state.bytes + byte_size(data)}

      cond do
        state.bytes > @max_bytes ->
          state = %{state | error: state.error || {:bad_response, :too_large}}
          {:halt, {req, Req.Response.put_private(resp, :ria, state)}}

        resp.status == 200 ->
          {events, buffer} = SSE.feed(state.buffer, data)

          state =
            Enum.reduce(events, %{state | buffer: buffer}, &event(connector, &1, &2, on_delta))

          {:cont, {req, Req.Response.put_private(resp, :ria, state)}}

        true ->
          {:cont, {req, Req.Response.put_private(resp, :ria, state)}}
      end
    end
  end

  @doc """
  `:ok`, or `{:error, :private_address}` when the connector was told to
  reach public addresses only (`public_only: true` in `config`) and the
  address's host is, or resolves to, one on a private network.
  """
  @spec check_address(map()) :: :ok | {:error, :private_address}
  def check_address(%{public_only: true, base_url: url}) when is_binary(url) do
    host = URI.parse(url).host || ""

    if Ria.Guard.private_address?(url) or Enum.any?(resolve(host), &Ria.Guard.private_ip?/1) do
      log("refused #{host}: it is on a private network")
      {:error, :private_address}
    else
      :ok
    end
  end

  def check_address(_config), do: :ok

  defp resolve(""), do: []

  defp resolve(host) do
    name = String.to_charlist(host)

    for family <- [:inet, :inet6],
        {:ok, addresses} <- [:inet.getaddrs(name, family)],
        address <- addresses,
        do: address
  end

  @doc "The reply, or the error, from what `Req.request/1` returned."
  @spec result({:ok, Req.Response.t()} | {:error, Exception.t()}, module(), on_delta()) ::
          {:ok, Ria.Model.reply()} | {:error, Ria.Model.error()}
  def result({:ok, %Req.Response{status: 200} = resp}, connector, on_delta),
    do: finish(connector, state(resp), on_delta)

  def result({:ok, %Req.Response{status: status} = resp}, _connector, _on_delta) do
    detail = resp |> error_body() |> error_detail()
    log("HTTP #{status}#{detail}")
    {:error, status_error(status)}
  end

  def result({:error, %Req.TransportError{reason: :timeout}}, _connector, _on_delta) do
    log("timed out")
    {:error, :timeout}
  end

  def result({:error, exception}, _connector, _on_delta) do
    log(Exception.message(exception))
    {:error, :unavailable}
  end

  @doc "A provider's error object or message, short enough for a log line."
  @spec error_message(term()) :: String.t()
  def error_message(%{"message" => message}) when is_binary(message),
    do: String.slice(message, 0, 300)

  def error_message(message) when is_binary(message), do: String.slice(message, 0, 300)
  def error_message(_error), do: "unknown error"

  @doc "Whether `value` is text with something in it."
  @spec text?(term()) :: boolean()
  def text?(value), do: is_binary(value) and String.trim(value) != ""

  defp event(connector, data, state, on_delta),
    do: connector.event(data, %{state | events: state.events + 1}, on_delta)

  defp state(resp) do
    Req.Response.get_private(resp, :ria, %{
      buffer: "",
      raw: [],
      bytes: 0,
      text: [],
      events: 0,
      model: nil,
      usage: nil,
      error: nil
    })
  end

  defp finish(connector, state, on_delta) do
    state =
      Enum.reduce(
        SSE.flush(state.buffer),
        %{state | buffer: ""},
        &event(connector, &1, &2, on_delta)
      )

    state = if state.events == 0, do: whole(connector, state, on_delta), else: state
    text = IO.iodata_to_binary(state.text)

    cond do
      state.error -> {:error, state.error}
      String.trim(text) == "" -> {:error, :empty_reply}
      true -> {:ok, %{text: text, model: state.model, usage: state.usage}}
    end
  end

  # A provider that ignores "stream": true answers with one JSON body.
  defp whole(connector, state, on_delta) do
    case IO.iodata_to_binary(state.raw) do
      "" -> state
      raw -> connector.whole(raw, state, on_delta)
    end
  end

  defp error_body(resp) do
    case IO.iodata_to_binary(state(resp).raw) do
      "" when is_binary(resp.body) -> resp.body
      raw -> raw
    end
  end

  defp error_detail(body) do
    case JSON.decode(body) do
      {:ok, %{"error" => error}} -> ": " <> error_message(error)
      _other -> ""
    end
  end

  defp status_error(status) when status in [402, 429], do: :quota
  defp status_error(status) when status in [401, 403], do: :unauthorized
  defp status_error(status) when status in [408, 504], do: :timeout
  defp status_error(status) when status in 500..599, do: :unavailable
  defp status_error(status), do: {:http, status}

  defp log(what), do: Logger.warning("Ria: the model request failed: #{what}")
end
