defmodule Ria.Model.AnthropicTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Ria.Model.Anthropic

  @messages [
    %{role: :system, content: "Rules."},
    %{role: :system, content: "Articles."},
    %{role: :user, content: "How do I write off stock?"},
    %{role: :assistant, content: "Open Adjustments."},
    %{role: :user, content: "And then?"}
  ]

  defp opts(extra \\ []) do
    Keyword.merge(
      [
        api_key: "sk-ant-test",
        model: "claude-opus-5-6",
        base_url: "http://claude.test/v1/",
        req_options: [plug: {Req.Test, __MODULE__}]
      ],
      extra
    )
  end

  defp ask(opts) do
    test = self()
    result = Anthropic.stream_chat(@messages, opts, &send(test, {:piece, &1}))
    {result, pieces()}
  end

  defp pieces do
    receive do
      {:piece, piece} -> [piece | pieces()]
    after
      0 -> []
    end
  end

  defp stream(conn, events) do
    conn =
      conn
      |> Plug.Conn.put_resp_content_type("text/event-stream")
      |> Plug.Conn.send_chunked(200)

    Enum.reduce(events, conn, fn {type, data}, conn ->
      {:ok, conn} = Plug.Conn.chunk(conn, "event: #{type}\ndata: #{JSON.encode!(data)}\n\n")
      conn
    end)
  end

  defp text(text),
    do:
      {"content_block_delta",
       %{
         "type" => "content_block_delta",
         "index" => 1,
         "delta" => %{"type" => "text_delta", "text" => text}
       }}

  @start {"message_start",
          %{
            "type" => "message_start",
            "message" => %{"model" => "claude-opus-5-6", "usage" => %{"input_tokens" => 210}}
          }}

  test "streams the text, skipping thinking, with the model and the usage" do
    Req.Test.stub(__MODULE__, fn conn ->
      stream(conn, [
        @start,
        {"ping", %{"type" => "ping"}},
        {"content_block_start",
         %{
           "type" => "content_block_start",
           "index" => 0,
           "content_block" => %{"type" => "thinking"}
         }},
        {"content_block_delta",
         %{
           "type" => "content_block_delta",
           "index" => 0,
           "delta" => %{"type" => "thinking_delta", "thinking" => "Hmm"}
         }},
        {"content_block_delta",
         %{
           "type" => "content_block_delta",
           "index" => 0,
           "delta" => %{"type" => "signature_delta", "signature" => "x"}
         }},
        text("Open "),
        text("Adjustments."),
        {"message_delta", %{"type" => "message_delta", "usage" => %{"output_tokens" => 42}}},
        {"message_stop", %{"type" => "message_stop"}}
      ])
    end)

    assert {{:ok, reply}, ["Open ", "Adjustments."]} = ask(opts())

    assert reply == %{
             text: "Open Adjustments.",
             model: "claude-opus-5-6",
             usage: %{input: 210, output: 42}
           }
  end

  test "speaks the Messages API: key header, version, system apart, no temperature" do
    test = self()

    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      send(
        test,
        {:request, conn.request_path, Plug.Conn.get_req_header(conn, "x-api-key"),
         Plug.Conn.get_req_header(conn, "anthropic-version"), JSON.decode!(body)}
      )

      stream(conn, [text("Hi")])
    end)

    assert {{:ok, _reply}, _pieces} =
             ask(opts(effort: "low", extra: %{"metadata" => %{"user_id" => "u1"}}))

    assert_received {:request, "/v1/messages", ["sk-ant-test"], [version], body}
    assert version == Anthropic.version()

    assert body == %{
             "model" => "claude-opus-5-6",
             "max_tokens" => 16_000,
             "stream" => true,
             "system" => "Rules.\n\nArticles.",
             "messages" => [
               %{"role" => "user", "content" => "How do I write off stock?"},
               %{"role" => "assistant", "content" => "Open Adjustments."},
               %{"role" => "user", "content" => "And then?"}
             ],
             "output_config" => %{"effort" => "low"},
             "metadata" => %{"user_id" => "u1"}
           }

    refute Map.has_key?(body, "temperature")
  end

  test "a reply that came whole is read too" do
    Req.Test.stub(__MODULE__, fn conn ->
      Req.Test.json(conn, %{
        "type" => "message",
        "model" => "claude-opus-5-6",
        "content" => [
          %{"type" => "thinking", "thinking" => ""},
          %{"type" => "text", "text" => "Whole."}
        ],
        "usage" => %{"input_tokens" => 5, "output_tokens" => 1}
      })
    end)

    assert {{:ok, %{text: "Whole.", usage: %{input: 5, output: 1}}}, ["Whole."]} = ask(opts())
  end

  test "an error in the stream ends the reply" do
    for {type, error} <- [
          {"overloaded_error", :unavailable},
          {"api_error", :unavailable},
          {"rate_limit_error", :quota},
          {"invalid_request_error", {:bad_response, "bad"}}
        ] do
      Req.Test.stub(__MODULE__, fn conn ->
        stream(conn, [
          @start,
          text("Part"),
          {"error", %{"type" => "error", "error" => %{"type" => type, "message" => "bad"}}}
        ])
      end)

      assert {{:error, ^error}, ["Part"]} = ask(opts())
    end
  end

  test "status codes become error codes; 529 (overloaded) is :unavailable" do
    for {status, error} <- [
          {529, :unavailable},
          {402, :quota},
          {401, :unauthorized},
          {400, {:http, 400}}
        ] do
      Req.Test.stub(__MODULE__, fn conn ->
        conn
        |> Plug.Conn.put_status(status)
        |> Req.Test.json(%{"type" => "error", "error" => %{"type" => "x", "message" => "no"}})
      end)

      assert capture_log(fn -> assert {{:error, ^error}, []} = ask(opts()) end) =~
               "HTTP #{status}: no"
    end
  end

  test "rejects missing or wrong options before calling anything" do
    assert {{:error, {:config, :api_key}}, []} = ask(opts(api_key: nil))
    assert {{:error, {:config, :model}}, []} = ask(opts(model: ""))
    assert {{:error, {:config, :effort}}, []} = ask(opts(effort: "none"))
    assert {{:error, {:config, :extra}}, []} = ask(opts(extra: [a: 1]))
  end
end
