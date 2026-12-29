if Code.ensure_loaded?(Plug) do
  defmodule Ria.Plug do
    @moduledoc """
    Ria's HTTP API: what the drawer does, as JSON, for a frontend that isn't
    LiveView (React, Vue, a mobile app) and for systems written in other
    languages. `priv/openapi.json` describes every request and answer, and
    `priv/static/ria-client.js` calls it from a browser. Compiled only when
    the host has Plug.

    ## Mounting it

    In an Elixir host, behind the host's own sign-in, so the person's scope
    is in an assign, where the drawer finds it too:

        # router.ex
        scope "/" do
          pipe_through [:browser, :require_authenticated_user]
          forward "/ria/api", Ria.Plug, host: App.Ria.Host
        end

    Its JavaScript sends the page's CSRF token, as `x-csrf-token`, for the
    browser pipeline's check.

    For a system written in another language, a small Elixir service runs
    Ria, and the system signs a token for each signed-in person
    (`Ria.Token`), which its pages send as `Authorization: Bearer`. The
    token's claims are the scope `c:Ria.Host.principal/1` gets
    (`Ria.Principal.from_claims/1` reads them):

        forward "/ria/api", Ria.Plug,
          host: RiaService.Host,
          token: {RiaService, :token_secret, []},
          origins: ["https://erp.example.com"]

    Options:

      * `:host` (required): the `Ria.Host`.
      * `:scope`: the assign holding the person's scope (default
        `:current_scope`), when not `:token`.
      * `:token`: the secret that checks tokens, as `{module, function,
        args}`, read on each request so it may come from the environment.
      * `:secret`: signs the turns the API hands out (below), as `:token`'s.
        Default: `:token`'s secret, else the endpoint's `secret_key_base`.
      * `:origins`: the web origins whose pages may call it from a browser
        (CORS), such as `["https://erp.example.com"]`. Default: none, so
        only pages of its own origin may. Requests across origins carry a
        token, never cookies.
      * `:pubsub`: the `Phoenix.PubSub` of the host's LiveView drawers, so
        a message written through the API reaches them at once.
      * `:max_body`: the largest request body, in bytes (default 1 MB).

    Every request that changes something is JSON (`content-type:
    application/json`), which a page on another site can't send without
    the CORS check, and every response is marked not to be cached.

    ## Conversations

    The API keeps nothing between requests. Each answer comes with its
    `turn`, signed; the client sends a conversation's turns back with its
    next question (`history`), and the API takes only its own, unchanged and
    in their own conversation. A history written by anyone else is refused,
    so nobody can put words in Ria's mouth.

    ## Errors

    An error is `{"error": {"code": ..., "message": ...}}`, the message in
    words for the person, with `"fields"` for a form's problems: `401`
    (`unauthenticated`), `403` (`forbidden`, `unavailable`), `404`
    (`not_found`), `409` (`conversation_full`, `closed`, `built_in`), `413`,
    `415`, `422` (`invalid`, `blank`, `too_long`, `history`), `501`
    (`unsupported`: the host doesn't keep that) and `500`.
    """

    @behaviour Plug

    import Plug.Conn

    require Logger

    alias Ria.Admin
    alias Ria.Chat
    alias Ria.Plug.Encode
    alias Ria.Settings

    @compile {:no_warn_undefined, Ria.Phoenix}

    @max_history 50
    @cors_headers [
      {"access-control-allow-methods", "GET, POST, PUT, DELETE"},
      {"access-control-allow-headers", "authorization, content-type, x-csrf-token"},
      {"access-control-max-age", "600"}
    ]
    @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

    @impl true
    def init(opts) do
      opts =
        Keyword.validate!(opts, [
          :host,
          :token,
          :secret,
          :pubsub,
          scope: :current_scope,
          origins: [],
          max_body: 1_000_000
        ])

      host = opts[:host] || raise ArgumentError, "Ria.Plug needs :host, the Ria.Host module"

      if opts[:pubsub] && not Code.ensure_loaded?(Ria.Phoenix) do
        raise ArgumentError, "Ria.Plug's :pubsub tells LiveView drawers, and this host has none"
      end

      for {key, value} <- [token: opts[:token], secret: opts[:secret]], value != nil do
        secret_spec!(key, value)
      end

      %{
        host: host,
        scope: opts[:scope],
        token: opts[:token],
        secret: opts[:secret],
        pubsub: opts[:pubsub],
        origins: opts[:origins],
        parsers:
          Plug.Parsers.init(
            parsers: [:json],
            pass: ["*/*"],
            json_decoder: JSON,
            length: opts[:max_body]
          )
      }
    end

    @impl true
    def call(conn, config) do
      conn =
        conn
        |> put_resp_header("cache-control", "no-store")
        |> put_resp_header("x-content-type-options", "nosniff")
        |> cors(config)

      if conn.method == "OPTIONS",
        do: send_resp(conn, 204, ""),
        else: handle(conn, config)
    end

    defp handle(conn, config) do
      with :ok <- check_json(conn),
           {:ok, scope} <- authenticate(conn, config),
           {:ok, conn} <- parse(conn, config) do
        request = %{host: config.host, scope: scope, config: config}
        route(conn, conn.method, conn.path_info, request)
      else
        {:error, status, code, message} -> error(conn, status, code, message)
      end
    end

    # -- Routes --

    defp route(conn, "GET", [], request), do: info(conn, request)
    defp route(conn, "GET", ["suggestions"], request), do: suggestions(conn, request)
    defp route(conn, "POST", ["ask"], request), do: ask(conn, request)
    defp route(conn, "POST", ["rate"], request), do: rate(conn, request)

    defp route(conn, "GET", ["settings"], %{host: host, scope: scope}),
      do: respond(conn, Admin.settings(host, scope), &Encode.settings/1)

    defp route(conn, "PUT", ["settings"], %{host: host, scope: scope}),
      do: respond(conn, Admin.save_settings(host, scope, conn.body_params), &Encode.settings/1)

    defp route(conn, "POST", ["settings", "test"], request), do: test_connection(conn, request)

    defp route(conn, "DELETE", ["settings", "key"], %{host: host, scope: scope}),
      do: respond(conn, Admin.remove_key(host, scope), &Encode.settings/1)

    defp route(conn, "GET", ["security"], %{host: host, scope: scope}),
      do: respond(conn, Admin.security(host, scope), &Encode.security/1)

    defp route(conn, "PUT", ["security"], %{host: host, scope: scope}),
      do: respond(conn, Admin.save_security(host, scope, conn.body_params), &Encode.security/1)

    defp route(conn, "GET", ["events"], %{host: host, scope: scope}),
      do:
        respond(
          conn,
          Admin.events(host, scope),
          &%{events: Enum.map(&1, fn e -> Encode.event(e) end)}
        )

    defp route(conn, "GET", ["articles"], request), do: articles(conn, request)
    defp route(conn, "POST", ["articles"], request), do: save_article(conn, request, nil)

    defp route(conn, "GET", ["articles", id], %{host: host, scope: scope}),
      do: respond(conn, Admin.article(host, scope, id), &Encode.entry/1)

    defp route(conn, "PUT", ["articles", id], request), do: save_article(conn, request, id)

    defp route(conn, "DELETE", ["articles", id], %{host: host, scope: scope}),
      do: respond(conn, Admin.delete_article(host, scope, id), 204)

    defp route(conn, "GET", ["insights"], request), do: insights(conn, request)

    defp route(conn, "GET", ["chats"], %{host: host, scope: scope}),
      do:
        respond(
          conn,
          Chat.own(host, scope),
          &%{chats: Enum.map(&1, fn c -> Encode.conversation(c) end)}
        )

    defp route(conn, "POST", ["chats"], request), do: open_chat(conn, request)
    defp route(conn, "GET", ["chats", id], request), do: chat(conn, request, id)

    defp route(conn, "POST", ["chats", id, "messages"], request),
      do: post_chat(conn, request, id)

    defp route(conn, "POST", ["chats", id, "close"], request), do: close_chat(conn, request, id)

    defp route(conn, "GET", ["inbox"], %{host: host, scope: scope}),
      do:
        respond(
          conn,
          Chat.inbox(host, scope),
          &%{chats: Enum.map(&1, fn c -> Encode.conversation(c) end)}
        )

    defp route(conn, _method, _path, _request),
      do: error(conn, 404, "not_found", "There is nothing here.")

    # -- Asking --

    # What a page needs before the person asks anything.
    defp info(conn, %{host: host, scope: scope}) do
      principal = host.principal(scope)
      settings = Settings.for(host, principal)
      profile = host.profile()

      json(conn, 200, %{
        name: profile.name,
        system: profile.system_name,
        support: profile.support,
        version: to_string(Application.spec(:ria, :vsn)),
        mode: settings.mode,
        position: settings.position,
        launcher: settings.launcher,
        max_question: settings.max_question,
        outside: Settings.outside?(settings, host, principal),
        chat: Chat.available?(host, principal),
        chat_note: settings.chat_note,
        areas: Admin.areas_of(host, principal)
      })
    end

    defp suggestions(conn, %{host: host, scope: scope}) do
      page = text(conn.params["page"])
      json(conn, 200, %{questions: Ria.suggest(host, scope, page)})
    end

    defp ask(conn, request) do
      params = conn.body_params

      with {:ok, conversation_id} <- conversation_id(params["conversation_id"]),
           {:ok, history} <- history(conn, request, params["history"], conversation_id) do
        question = String.trim(text(params["question"]) || "")

        options = [
          page: text(params["page"]),
          history: history,
          conversation_id: conversation_id
        ]

        if streaming?(conn),
          do: stream_answer(conn, request, question, options),
          else: answer(conn, request, question, options)
      else
        {:error, status, code, message} -> error(conn, status, code, message)
      end
    end

    defp answer(conn, request, question, options) do
      case Ria.ask(request.host, request.scope, question, options) do
        {:ok, answer} -> json(conn, 200, answered(conn, request, question, answer, options))
        {:error, reason} -> failed(conn, reason)
      end
    end

    # Server-sent events: `piece`s of the answer as the model writes them,
    # shown as plain text, then the `answer`, which replaces them, or an
    # `error`. A client that goes away stops the model.
    defp stream_answer(conn, request, question, options) do
      parent = self()
      ref = make_ref()

      task =
        Task.async(fn ->
          try do
            on_piece = &send(parent, {ref, :piece, &1})
            Ria.ask(request.host, request.scope, question, [on_delta: on_piece] ++ options)
          catch
            kind, reason -> {:crashed, Exception.format(kind, reason, __STACKTRACE__)}
          end
        end)

      conn
      |> put_resp_content_type("text/event-stream")
      |> put_resp_header("x-accel-buffering", "no")
      |> send_chunked(200)
      |> relay(task, ref, fn result -> final_event(conn, request, question, options, result) end)
    end

    defp relay(conn, %Task{ref: task_ref} = task, ref, final) do
      receive do
        {^ref, :piece, piece} ->
          case chunk(conn, event("piece", %{text: piece})) do
            {:ok, conn} ->
              relay(conn, task, ref, final)

            {:error, _closed} ->
              Task.shutdown(task, :brutal_kill)
              conn
          end

        {^task_ref, result} ->
          Process.demonitor(task_ref, [:flush])

          case chunk(conn, final.(result)) do
            {:ok, conn} -> conn
            {:error, _closed} -> conn
          end
      end
    end

    defp final_event(conn, request, question, options, {:ok, answer}),
      do: event("answer", answered(conn, request, question, answer, options))

    defp final_event(_conn, _request, _question, _options, {:error, reason}) do
      {_status, code, message} = problem(reason)
      event("error", %{error: %{code: code, message: message}})
    end

    defp final_event(_conn, _request, _question, _options, {:crashed, report}) do
      Logger.error("Ria could not answer: " <> report)

      event("error", %{
        error: %{code: "failed", message: "Something went wrong. Please try again."}
      })
    end

    defp event(name, data), do: ["event: ", name, "\ndata: ", JSON.encode!(data), "\n\n"]

    defp answered(conn, request, question, answer, options) do
      conversation_id = options[:conversation_id]

      turn = %{
        question: question,
        answer: if(answer.mode == :declined, do: nil, else: answer.text),
        sources: answer.sources
      }

      %{
        answer: Encode.answer(answer),
        conversation_id: conversation_id,
        turn: Map.put(turn, :signature, sign_turn(conn, request, conversation_id, turn))
      }
    end

    defp rate(conn, %{host: host, scope: scope}) do
      params = conn.body_params

      case Ria.rate(host, scope, params["turn_id"], params["rating"], params["comment"]) do
        :ok ->
          send_resp(conn, 204, "")

        {:error, :invalid} ->
          error(conn, 422, "invalid", "Rate 1 or -1, with a comment of at most 1000 characters.")

        {:error, error} ->
          failed(conn, error)
      end
    end

    # -- Conversations with Ria --

    defp conversation_id(nil), do: {:ok, Ria.Turn.new_conversation_id()}

    defp conversation_id(id) when is_binary(id) do
      if Regex.match?(@uuid, id),
        do: {:ok, String.downcase(id)},
        else: {:error, 422, "invalid", "The conversation's id must be a UUID."}
    end

    defp conversation_id(_id),
      do: {:error, 422, "invalid", "The conversation's id must be a UUID."}

    defp history(_conn, _request, nil, _conversation_id), do: {:ok, []}

    defp history(conn, request, turns, conversation_id)
         when is_list(turns) and length(turns) <= @max_history do
      key = turn_key(conn, request)

      Enum.reduce_while(turns, {:ok, []}, fn turn, {:ok, kept} ->
        case verify_turn(key, conversation_id, turn) do
          {:ok, entry} -> {:cont, {:ok, [entry | kept]}}
          :error -> {:halt, {:error, 422, "history", changed_history()}}
        end
      end)
      |> then(fn
        {:ok, kept} -> {:ok, Enum.reverse(kept)}
        error -> error
      end)
    end

    defp history(_conn, _request, _turns, _conversation_id),
      do: {:error, 422, "history", changed_history()}

    defp changed_history,
      do: "This conversation's history isn't the one Ria gave. Start a new conversation."

    defp verify_turn(
           key,
           conversation_id,
           %{"question" => question, "signature" => signature} = turn
         )
         when is_binary(question) and is_binary(signature) do
      entry = %{question: question, answer: turn["answer"], sources: turn["sources"] || []}

      if :crypto.hash_equals(turn_signature(key, conversation_id, entry), pad(signature)),
        do: {:ok, entry},
        else: :error
    end

    defp verify_turn(_key, _conversation_id, _turn), do: :error

    defp sign_turn(conn, request, conversation_id, turn),
      do: turn_signature(turn_key(conn, request), conversation_id, turn)

    defp turn_signature(key, conversation_id, turn) do
      signed = JSON.encode!([conversation_id, turn.question, turn.answer, turn.sources])
      Base.url_encode64(:crypto.mac(:hmac, :sha256, key, signed), padding: false)
    end

    # hash_equals/2 needs binaries of one size: a signature of another size
    # is wrong anyway.
    defp pad(signature) when byte_size(signature) == 43, do: signature
    defp pad(_signature), do: String.duplicate("!", 43)

    defp turn_key(conn, %{config: config}) do
      base =
        cond do
          config.secret -> secret(config.secret)
          config.token -> secret(config.token)
          is_binary(conn.secret_key_base) -> conn.secret_key_base
          true -> raise ArgumentError, "Ria.Plug needs :secret, or a :token, to sign its turns"
        end

      :crypto.mac(:hmac, :sha256, base, "Ria.Plug turns")
    end

    # -- Settings --

    defp test_connection(conn, %{host: host, scope: scope}) do
      case Admin.test_connection(host, scope, conn.body_params) do
        {:ok, ms} ->
          json(conn, 200, %{ok: true, latency_ms: ms})

        {:error, error} when error in [:forbidden, :unsupported] ->
          failed(conn, error)

        {:error, {:invalid, _errors} = error} ->
          failed(conn, error)

        {:error, error} ->
          json(conn, 200, %{
            ok: false,
            error: %{code: code(error), message: Admin.connection_problem(error)}
          })
      end
    end

    # -- Articles --

    defp articles(conn, %{host: host, scope: scope}) do
      case Admin.articles(host, scope) do
        {:ok, entries} ->
          shown = Admin.search(entries, text(conn.params["query"]))
          json(conn, 200, %{articles: Enum.map(shown, &Encode.entry/1)})

        {:error, error} ->
          failed(conn, error)
      end
    end

    defp save_article(conn, %{host: host, scope: scope}, id) do
      params =
        if id,
          do: Map.put(conn.body_params, "id", id),
          else: Map.delete(conn.body_params, "id")

      case Admin.save_article(host, scope, params) do
        {:ok, article} -> json(conn, if(id, do: 200, else: 201), Encode.article(article))
        {:error, error} -> failed(conn, error)
      end
    end

    defp insights(conn, %{host: host, scope: scope}) do
      with {:ok, unanswered} <- Admin.unanswered(host, scope),
           {:ok, disliked} <- Admin.disliked(host, scope) do
        json(conn, 200, %{
          unanswered: Enum.map(unanswered, &Encode.unanswered/1),
          disliked: Enum.map(disliked, &Encode.disliked/1)
        })
      else
        {:error, error} -> failed(conn, error)
      end
    end

    # -- Conversations with a person --

    defp open_chat(conn, %{host: host, scope: scope} = request) do
      params = conn.body_params

      with {:ok, conversation_id} <- conversation_id(params["conversation_id"]),
           {:ok, history} <- history(conn, request, params["history"], conversation_id) do
        options = [page: text(params["page"]), history: history]

        case Chat.open(host, scope, text(params["body"]) || "", options) do
          {:ok, conversation} -> json(conn, 201, Encode.conversation(conversation))
          {:error, error} -> failed(conn, error)
        end
      else
        {:error, status, code, message} -> error(conn, status, code, message)
      end
    end

    defp chat(conn, %{host: host, scope: scope} = request, id) do
      case find_chat(request, id) do
        {:ok, conversation} ->
          respond(conn, Chat.get(host, scope, conversation.id), &Encode.conversation/1)

        {:error, error} ->
          failed(conn, error)
      end
    end

    defp post_chat(conn, %{host: host, scope: scope} = request, id) do
      with {:ok, conversation} <- find_chat(request, id),
           {:ok, message} <-
             Chat.post(host, scope, conversation.id, text(conn.body_params["body"]) || "") do
        notify(request, conversation.id)
        json(conn, 201, Encode.message(message))
      else
        {:error, error} -> failed(conn, error)
      end
    end

    defp close_chat(conn, %{host: host, scope: scope} = request, id) do
      with {:ok, conversation} <- find_chat(request, id),
           :ok <- Chat.close(host, scope, conversation.id) do
        notify(request, conversation.id)
        send_resp(conn, 204, "")
      else
        {:error, error} -> failed(conn, error)
      end
    end

    # A conversation's id arrives as a string, whatever the host's own: it
    # is found among the person's own conversations and, for support, their
    # inbox, so nobody reaches another's.
    defp find_chat(%{host: host, scope: scope}, id) do
      listed = listed(Chat.own(host, scope)) ++ listed(Chat.inbox(host, scope))

      case Enum.find(listed, &(Encode.id(&1.id) == id)) do
        nil -> {:error, {:not_found, id}}
        conversation -> {:ok, conversation}
      end
    end

    defp listed({:ok, chats}), do: chats
    defp listed({:error, _error}), do: []

    defp notify(%{config: %{pubsub: nil}}, _id), do: :ok
    defp notify(%{config: %{pubsub: pubsub}}, id), do: Ria.Phoenix.broadcast_chat(pubsub, id)

    # -- Requests --

    defp cors(conn, %{origins: origins}) do
      case get_req_header(conn, "origin") do
        [origin] -> if origin in origins, do: allow(conn, origin), else: conn
        _none -> conn
      end
    end

    defp allow(conn, origin) do
      @cors_headers
      |> Enum.reduce(conn, fn {name, value}, conn -> put_resp_header(conn, name, value) end)
      |> put_resp_header("access-control-allow-origin", origin)
      |> put_resp_header("vary", "origin")
    end

    defp check_json(%{method: method} = conn) when method in ["POST", "PUT", "DELETE"] do
      case get_req_header(conn, "content-type") do
        ["application/json" <> _rest] ->
          :ok

        _other ->
          {:error, 415, "unsupported_media_type", "Send JSON, as content-type: application/json."}
      end
    end

    defp check_json(_conn), do: :ok

    defp authenticate(conn, %{token: nil, scope: key}) do
      case conn.assigns[key] do
        nil -> {:error, 401, "unauthenticated", "Sign in first."}
        scope -> {:ok, scope}
      end
    end

    defp authenticate(conn, %{token: token}) do
      with [header] <- get_req_header(conn, "authorization"),
           [scheme, bearer] <- String.split(header, " ", parts: 2),
           "bearer" <- String.downcase(scheme),
           {:ok, claims} <- Ria.Token.verify(String.trim(bearer), secret(token)) do
        {:ok, claims}
      else
        _invalid ->
          {:error, 401, "unauthenticated",
           "Sign in again: the token is missing, wrong or out of date."}
      end
    end

    defp parse(%Plug.Conn{body_params: %Plug.Conn.Unfetched{}} = conn, config) do
      {:ok, Plug.Parsers.call(conn, config.parsers)}
    rescue
      Plug.Parsers.RequestTooLargeError ->
        {:error, 413, "too_large", "The request is too large."}

      Plug.Parsers.ParseError ->
        {:error, 400, "malformed", "The request isn't valid JSON."}
    end

    defp parse(conn, _config), do: {:ok, fetch_query_params(conn)}

    defp streaming?(conn) do
      conn
      |> get_req_header("accept")
      |> Enum.any?(&String.contains?(&1, "text/event-stream"))
    end

    defp secret({module, function, args}), do: apply(module, function, args)
    defp secret(secret) when is_binary(secret), do: secret

    defp secret_spec!(_key, {module, function, args})
         when is_atom(module) and is_atom(function) and is_list(args),
         do: :ok

    defp secret_spec!(_key, secret) when is_binary(secret), do: :ok

    defp secret_spec!(key, _value) do
      raise ArgumentError,
            "Ria.Plug's #{inspect(key)} is {module, function, args} giving the secret"
    end

    defp text(value) when is_binary(value), do: value
    defp text(_value), do: nil

    # -- Answers --

    defp respond(conn, :ok, status) when is_integer(status), do: send_resp(conn, status, "")

    defp respond(conn, {:ok, value}, encode) when is_function(encode, 1),
      do: json(conn, 200, encode.(value))

    defp respond(conn, {:error, error}, _encode), do: failed(conn, error)

    defp json(conn, status, data) do
      conn
      |> put_resp_content_type("application/json")
      |> send_resp(status, JSON.encode!(data))
    end

    defp failed(conn, {:invalid, errors}) when is_list(errors) do
      conn
      |> put_resp_content_type("application/json")
      |> send_resp(
        422,
        JSON.encode!(%{
          error: %{
            code: "invalid",
            message: "Some fields need changing.",
            fields: Map.new(errors, fn {field, message} -> {field, message} end)
          }
        })
      )
    end

    defp failed(conn, error) do
      {status, code, message} = problem(error)
      if status == 500, do: Logger.error("Ria's HTTP API failed: #{inspect(error)}")
      error(conn, status, code, message)
    end

    defp error(conn, status, code, message),
      do: json(conn, status, %{error: %{code: code, message: message}})

    # {status, code, message}: what the person reads, never why behind it.
    defp problem(:blank), do: {422, "blank", "Write something first."}
    defp problem(:too_long), do: {422, "too_long", "That is too long. Please shorten it."}

    defp problem(:conversation_full),
      do: {409, "conversation_full", "This conversation is full. Start a new one to ask more."}

    defp problem(:forbidden), do: {403, "forbidden", "You don't look after that."}

    defp problem(:unavailable),
      do: {403, "unavailable", "Talking to a person isn't available right now."}

    defp problem(:closed),
      do: {409, "closed", "This conversation has ended. Start a new one to write again."}

    defp problem(:built_in),
      do: {409, "built_in", "A built-in article can be corrected, not deleted."}

    defp problem(:unsupported), do: {501, "unsupported", "This system doesn't keep that."}
    defp problem(:not_found), do: {404, "not_found", "That is gone, or was never there."}
    defp problem({:not_found, _id}), do: problem(:not_found)
    defp problem(_error), do: {500, "failed", "Something went wrong. Please try again."}

    defp code({:http, _status}), do: "http"
    defp code(error) when is_atom(error), do: Atom.to_string(error)
    defp code(_error), do: "failed"
  end
end
