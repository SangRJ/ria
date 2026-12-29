defmodule Ria.Model.OpenAICompatibleTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Ria.Model.OpenAICompatible

  @messages [
    %{role: :system, content: "Rules."},
    %{role: :user, content: "How do I write off stock?"}
  ]

  defp opts(extra \\ []) do
    Keyword.merge(
      [
        base_url: "http://model.test/v1/",
        model: "ria-dev",
        req_options: [plug: {Req.Test, __MODULE__}]
      ],
      extra
    )
  end

  # Runs a call, collecting the pieces streamed to on_delta.
  defp ask(opts) do
    {:ok, pieces} = Agent.start_link(fn -> [] end)

    result =
      OpenAICompatible.stream_chat(
        @messages,
        opts,
        &Agent.update(pieces, fn acc -> [&1 | acc] end)
      )

    {result, pieces |> Agent.get(& &1) |> Enum.reverse()}
  end

  defp stream(conn, chunks) do
    conn =
      conn
      |> Plug.Conn.put_resp_content_type("text/event-stream")
      |> Plug.Conn.send_chunked(200)

    Enum.reduce(chunks, conn, fn chunk, conn ->
      {:ok, conn} = Plug.Conn.chunk(conn, chunk)
      conn
    end)
  end

  defp delta(text), do: ~s(data: {"choices":[{"delta":{"content":#{JSON.encode!(text)}}}]}\n\n)

  test "streams the reply, piece by piece, even when chunks split an event" do
    Req.Test.stub(__MODULE__, fn conn ->
      stream(conn, [
        ~s(data: {"model":"ria-dev","choices":[{"delta":{"role":"assistant","content":""}}]}\n\n),
        delta("Open "),
        String.slice(delta("Adjustments."), 0, 20),
        String.slice(delta("Adjustments."), 20..-1//1) <> "\r\n",
        ~s(: keep-alive\n\n),
        ~s(data: {"choices":[],"usage":{"prompt_tokens":180,"completion_tokens":7}}\n\n),
        "data: [DONE]\n\n"
      ])
    end)

    assert {{:ok, reply}, pieces} = ask(opts())

    assert reply == %{
             text: "Open Adjustments.",
             model: "ria-dev",
             usage: %{input: 180, output: 7}
           }

    assert pieces == ["Open ", "Adjustments."]
  end

  test "sends the messages, the settings and any extra fields; no key, no auth header" do
    test = self()

    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      send(
        test,
        {:request, conn.request_path, Plug.Conn.get_req_header(conn, "authorization"),
         JSON.decode!(body)}
      )

      stream(conn, [delta("Hi"), "data: [DONE]\n\n"])
    end)

    assert {{:ok, _reply}, _pieces} =
             ask(opts(extra: %{"temperature" => 0, reasoning_effort: "none"}))

    assert_received {:request, "/v1/chat/completions", [], body}

    assert body == %{
             "model" => "ria-dev",
             "messages" => [
               %{"role" => "system", "content" => "Rules."},
               %{"role" => "user", "content" => "How do I write off stock?"}
             ],
             "stream" => true,
             "stream_options" => %{"include_usage" => true},
             "temperature" => 0,
             "max_tokens" => 800,
             "reasoning_effort" => "none"
           }
  end

  test "sends the API key as a bearer token" do
    test = self()

    Req.Test.stub(__MODULE__, fn conn ->
      send(test, {:auth, Plug.Conn.get_req_header(conn, "authorization")})
      stream(conn, [delta("Hi")])
    end)

    assert {{:ok, %{text: "Hi"}}, _} = ask(opts(api_key: "gsk_test"))
    assert_received {:auth, ["Bearer gsk_test"]}
  end

  test "a stream that ends without a blank line still gives its last event" do
    Req.Test.stub(__MODULE__, fn conn ->
      stream(conn, [delta("One "), String.trim_trailing(delta("two"))])
    end)

    assert {{:ok, %{text: "One two", usage: nil}}, ["One ", "two"]} = ask(opts())
  end

  test "a provider that ignores streaming answers with one JSON body" do
    Req.Test.stub(__MODULE__, fn conn ->
      Req.Test.json(conn, %{
        "model" => "m",
        "choices" => [%{"message" => %{"role" => "assistant", "content" => "Whole answer."}}],
        "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 2}
      })
    end)

    assert {{:ok, reply}, ["Whole answer."]} = ask(opts())
    assert reply == %{text: "Whole answer.", model: "m", usage: %{input: 10, output: 2}}
  end

  test "a reply with no text is :empty_reply" do
    Req.Test.stub(__MODULE__, fn conn ->
      stream(conn, [
        ~s(data: {"choices":[{"delta":{"reasoning":"Thinking..."}}]}\n\n),
        "data: [DONE]\n\n"
      ])
    end)

    assert {{:error, :empty_reply}, []} = ask(opts())
  end

  test "an error inside the stream, or data that isn't JSON, is a bad response" do
    Req.Test.stub(__MODULE__, fn conn ->
      stream(conn, [delta("Part"), ~s(data: {"error":{"message":"model overloaded"}}\n\n)])
    end)

    assert {{:error, {:bad_response, "model overloaded"}}, ["Part"]} = ask(opts())

    Req.Test.stub(__MODULE__, fn conn -> stream(conn, ["data: {not json\n\n"]) end)
    assert {{:error, {:bad_response, :json}}, []} = ask(opts())

    Req.Test.stub(__MODULE__, fn conn -> Req.Test.text(conn, "<html>gateway</html>") end)
    assert {{:error, {:bad_response, :not_a_stream}}, []} = ask(opts())
  end

  describe "failures become error codes" do
    for {status, error} <- [
          {429, :quota},
          {402, :quota},
          {401, :unauthorized},
          {403, :unauthorized},
          {408, :timeout},
          {504, :timeout},
          {500, :unavailable},
          {503, :unavailable},
          {404, {:http, 404}}
        ] do
      test "HTTP #{status} is #{inspect(error)}" do
        Req.Test.stub(__MODULE__, fn conn ->
          conn
          |> Plug.Conn.put_status(unquote(status))
          |> Req.Test.json(%{"error" => %{"message" => "provider says no"}})
        end)

        log =
          capture_log(fn -> assert {{:error, unquote(Macro.escape(error))}, []} = ask(opts()) end)

        assert log =~ "HTTP #{unquote(status)}: provider says no"
      end
    end

    test "a timeout is :timeout and a dropped connection :unavailable" do
      Req.Test.stub(__MODULE__, &Req.Test.transport_error(&1, :timeout))
      assert capture_log(fn -> assert {{:error, :timeout}, []} = ask(opts()) end) =~ "timed out"

      Req.Test.stub(__MODULE__, &Req.Test.transport_error(&1, :closed))
      assert capture_log(fn -> assert {{:error, :unavailable}, []} = ask(opts()) end) =~ "closed"
    end
  end

  test "rejects missing or wrong options before calling anything" do
    assert {{:error, {:config, :base_url}}, []} = ask(opts(base_url: nil))
    assert {{:error, {:config, :model}}, []} = ask(opts(model: " "))
    assert {{:error, {:config, :api_key}}, []} = ask(opts(api_key: 123))
    assert {{:error, {:config, :extra}}, []} = ask(opts(extra: [reasoning_effort: "none"]))
  end

  describe "safety" do
    test "with :public_only, refuses an address on a private network before connecting" do
      Req.Test.stub(__MODULE__, fn _conn -> flunk("connected") end)

      for url <- [
            "http://127.0.0.1:11434/v1",
            "http://10.1.2.3/v1",
            "http://169.254.169.254/v1",
            "http://localhost/v1"
          ] do
        log =
          capture_log(fn ->
            assert {{:error, :private_address}, []} = ask(opts(base_url: url, public_only: true))
          end)

        assert log =~ "private network"
      end
    end

    test "with :public_only, a public address is called as usual" do
      Req.Test.stub(__MODULE__, fn conn -> stream(conn, [delta("Hi")]) end)

      assert {{:ok, %{text: "Hi"}}, _} =
               ask(opts(base_url: "http://8.8.8.8/v1", public_only: true))
    end

    test "cuts off a reply that grows past 2 MB" do
      Req.Test.stub(__MODULE__, fn conn ->
        stream(conn, List.duplicate(delta(String.duplicate("a", 100_000)), 25))
      end)

      assert {{:error, {:bad_response, :too_large}}, pieces} = ask(opts())
      assert length(pieces) < 25
    end
  end
end
