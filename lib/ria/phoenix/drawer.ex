if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.Phoenix.Drawer do
    @moduledoc """
    The help drawer, a LiveView where people ask R.I.A how to do things in
    the host system: a floating button and a side panel, the whole screen
    on a phone.

    A host makes its drawer with `use`, and renders it with
    `Ria.Phoenix.drawer/1` (see `Ria.Phoenix` for the rest of the wiring):

        defmodule AppWeb.Ria.DrawerLive do
          use Ria.Phoenix.Drawer,
            host: AppWeb.Ria.Host,
            router: AppWeb.Router,
            pubsub: App.PubSub

          # Puts the signed-in person's scope in `:current_scope`.
          on_mount {AppWeb.UserAuth, :mount_current_scope}

          @impl Ria.Phoenix.Drawer
          def enabled?(scope), do: App.Ria.enabled?(scope)
        end

    Options:

      * `:host` (required): the `Ria.Host` module.
      * `:router` (required): the host's router, to tell the route of the
        page showing (`Ria.Phoenix.route/2`).
      * `:scope`: the assign the host's `on_mount` hooks put the person's
        scope in, as `c:Ria.Host.principal/1` takes it; default
        `:current_scope`.
      * `:idle_after`: how long, in milliseconds, a conversation lasts with
        no question asked before the drawer starts a fresh one and lets the
        old one go; default 30 minutes, or `:infinity`.
      * `:pubsub`: the host's `Phoenix.PubSub`, so a conversation with a
        person shows each message as soon as it is written. The drawer
        tells the other side of the conversation itself; a host whose own
        tools add messages calls `Ria.Phoenix.broadcast_chat/2`. Without
        it, the drawer looks for new messages every `:poll_every`.
      * `:poll_every`: how often, in milliseconds, an open conversation is
        checked for new messages without `:pubsub`; default 5 seconds. The
        support inbox is checked every three times that.

    What it does:

      * Floats its own button to open it, where the settings say
        (`Ria.Settings`'s `:position` and `:launcher`). A host's own Help
        button opens it too (`Ria.Phoenix.open_drawer/1`).
      * Offers the questions about the page showing that the person may act
        on (`Ria.suggest/4`), before they ask anything.
      * Streams an answer in as plain text, which the person may stop, then
        shows the checked answer (`Ria.Answer`), rendered with
        `Ria.Markdown`, with a button to copy it, and its source cards: an
        article's steps word for word and a link to its page.
      * Keeps the conversation (up to `Ria.Policy`'s limit) until the person
        starts a new one or leaves it unused (`:idle_after`), and names it in
        each turn it hands the host (`Ria.Turn`'s `:conversation_id`, a
        UUID).
      * For what the person may not do, says only to ask their
        administrator (the profile's `:support`): never what is missing.
      * Asks for a thumbs up or down on each answer the host stored
        (`c:rate_turn/4`).
      * Lets the person talk to a person from support (`Ria.Chat`), when
        the host keeps conversations and the settings allow it, and offers
        it under answers that didn't help.
      * Gives the people who look after Ria its settings, in tabs for the
        areas they look after (`Ria.Admin`, `Ria.Phoenix.AdminHTML`), and
        those who answer for support their inbox.
      * Says what it is, in About.

    Every event is checked again on the server: the screens only show what
    `Ria.Admin` and `Ria.Chat` allow, and they check each change.
    """

    use Phoenix.Component

    import Phoenix.LiveView,
      only: [cancel_async: 2, push_event: 3, start_async: 3, stream: 4, stream_insert: 3]

    require Logger

    alias Ria.Answer
    alias Ria.Phoenix.Drawer.Admin
    alias Ria.Phoenix.Drawer.Chat
    alias Ria.Settings

    @typedoc "The host's scope for the person, as `c:Ria.Host.principal/1` takes it."
    @type scope :: term()

    @doc """
    Whether the person behind `scope` gets the drawer. It renders nothing,
    and ignores every event, for anyone else. Default: anyone with a scope.
    """
    @callback enabled?(scope()) :: boolean()

    @doc """
    Keeps the person's thumbs up (`1`) or down (`-1`), with what was wrong
    (`comment`, after a thumbs down), on an answer the host stored:
    `turn_id` is the id its `c:Ria.Host.store_turn/2` gave, as a string.
    Only offered for answers that have one. An error is logged. Default:
    the host's `c:Ria.Host.rate_turn/4`, or `{:error, :not_kept}` when it
    has none.
    """
    @callback rate_turn(
                scope(),
                turn_id :: String.t(),
                rating :: 1 | -1,
                comment :: String.t() | nil
              ) ::
                :ok | {:ok, term()} | {:error, term()}

    @views %{"help" => :help, "chat" => :chat, "admin" => :admin, "about" => :about}

    defmacro __using__(opts) do
      drawer = __MODULE__
      html = Ria.Phoenix.DrawerHTML

      quote do
        use Phoenix.LiveView

        @behaviour unquote(drawer)

        @ria_drawer unquote(drawer).config!(__MODULE__, unquote(opts))

        @impl Phoenix.LiveView
        def mount(params, session, socket),
          do: unquote(drawer).mount(@ria_drawer, params, session, socket)

        @impl Phoenix.LiveView
        def render(assigns), do: unquote(html).drawer(assigns)

        @impl Phoenix.LiveView
        def handle_event(event, params, socket),
          do: unquote(drawer).handle_event(event, params, socket)

        @impl Phoenix.LiveView
        def handle_info(message, socket), do: unquote(drawer).handle_info(message, socket)

        @impl Phoenix.LiveView
        def handle_async(name, result, socket),
          do: unquote(drawer).handle_async(name, result, socket)

        @impl unquote(drawer)
        def enabled?(scope), do: not is_nil(scope)

        @impl unquote(drawer)
        def rate_turn(scope, turn_id, rating, comment),
          do: unquote(drawer).host_rate_turn(@ria_drawer, scope, turn_id, rating, comment)

        defoverridable enabled?: 1, rate_turn: 4
      end
    end

    @doc false
    def config!(module, opts) do
      opts =
        Keyword.validate!(opts, [
          :host,
          :router,
          :pubsub,
          scope: :current_scope,
          idle_after: :timer.minutes(30),
          poll_every: :timer.seconds(5)
        ])

      for key <- [:host, :router], is_nil(opts[key]) do
        raise ArgumentError, "use Ria.Phoenix.Drawer needs the #{inspect(key)} option"
      end

      idle_after = opts[:idle_after]

      unless idle_after == :infinity or (is_integer(idle_after) and idle_after > 0) do
        raise ArgumentError,
              "use Ria.Phoenix.Drawer's :idle_after is milliseconds or :infinity, got: " <>
                inspect(idle_after)
      end

      poll_every = opts[:poll_every]

      unless is_integer(poll_every) and poll_every > 0 do
        raise ArgumentError,
              "use Ria.Phoenix.Drawer's :poll_every is milliseconds, got: " <>
                inspect(poll_every)
      end

      %{
        module: module,
        host: opts[:host],
        router: opts[:router],
        scope: opts[:scope],
        idle_after: idle_after,
        pubsub: opts[:pubsub],
        poll_every: poll_every
      }
    end

    @doc false
    def mount(config, _params, _session, socket) do
      profile = config.host.profile()
      enabled = config.module.enabled?(socket.assigns[config.scope])

      socket =
        socket
        |> assign(
          ria: config,
          enabled: enabled,
          name: profile.name,
          system_name: profile.system_name,
          support: profile.support,
          example: profile.example,
          version: version(),
          open: false,
          view: :help,
          route: nil,
          suggestions: [],
          suggested_for: nil,
          last_question: nil,
          retry: false
        )
        |> assign_settings(%Settings{}, false, [])
        |> Chat.init()
        |> Admin.init()
        |> new_conversation()

      {:ok, if(enabled, do: refresh_person(socket), else: socket)}
    end

    # -- For the views --

    @doc false
    def scope(%{assigns: %{ria: config} = assigns}), do: assigns[config.scope]

    @doc false
    def host(%{assigns: %{ria: config}}), do: config.host

    # What the person's settings decide for the drawer: worked out on mount,
    # each time it opens, and after the settings change.
    @doc false
    def refresh_person(socket) do
      host = host(socket)
      principal = host.principal(scope(socket))
      settings = Settings.for(host, principal)

      assign_settings(
        socket,
        settings,
        Settings.outside?(settings, host, principal),
        Ria.Admin.areas_of(host, principal)
      )
    end

    defp assign_settings(socket, settings, outside?, areas) do
      assign(socket,
        max_question: settings.max_question,
        outside?: outside?,
        position: settings.position,
        launcher: settings.launcher,
        chat?: Ria.Chat.supported?(socket.assigns.ria.host) and settings.human_chat,
        chat_note: settings.chat_note,
        areas: areas
      )
    end

    # -- Events --

    @doc false
    def handle_event(_event, _params, %{assigns: %{enabled: false}} = socket),
      do: {:noreply, socket}

    def handle_event("open", _params, socket) do
      {:noreply,
       socket
       |> assign(open: true)
       |> refresh_person()
       |> settle_view()
       |> refresh_suggestions()
       |> push_event("ria:opened", %{})}
    end

    def handle_event("close", _params, socket) do
      if socket.assigns.open do
        {:noreply, socket |> assign(open: false) |> push_event("ria:closed", %{})}
      else
        {:noreply, socket}
      end
    end

    def handle_event("page", %{"path" => path}, socket) when is_binary(path) do
      route = Ria.Phoenix.route(socket.assigns.ria.router, path)
      {:noreply, socket |> assign(route: route) |> refresh_suggestions()}
    end

    def handle_event("view", %{"to" => to}, socket) when is_map_key(@views, to) do
      {:noreply, show(socket, Map.fetch!(@views, to))}
    end

    def handle_event("ask", %{"question" => question}, socket) when is_binary(question) do
      {:noreply, ask(socket, question)}
    end

    def handle_event("stop", _params, %{assigns: %{pending: %{}}} = socket) do
      {:noreply,
       socket
       |> cancel_async(:answer)
       |> assign(pending: nil, notice: "Stopped. Ask again whenever you like.", retry: true)}
    end

    def handle_event("retry", _params, %{assigns: %{last_question: question}} = socket)
        when is_binary(question) do
      {:noreply, ask(socket, question)}
    end

    def handle_event("new", _params, socket) do
      if socket.assigns.pending do
        {:noreply, socket}
      else
        {:noreply, new_conversation(socket)}
      end
    end

    def handle_event("rate", %{"turn" => turn_id, "rating" => rating}, socket)
        when rating in [1, -1] do
      {:noreply, rate_turn(socket, turn_id, rating, nil)}
    end

    def handle_event("comment", %{"turn" => turn_id, "comment" => comment}, socket)
        when is_binary(comment) do
      comment = if String.trim(comment) == "", do: nil, else: comment
      {:noreply, rate_turn(socket, turn_id, -1, comment)}
    end

    def handle_event("chat:" <> event, params, socket),
      do: {:noreply, Chat.event(event, params, socket)}

    def handle_event("admin:" <> event, params, socket),
      do: {:noreply, Admin.event(event, params, socket)}

    def handle_event(_event, _params, socket), do: {:noreply, socket}

    defp show(socket, :chat), do: socket |> Admin.leave() |> Chat.enter()
    defp show(socket, :admin), do: socket |> Chat.leave() |> Admin.enter()

    defp show(socket, view) when view in [:help, :about],
      do: socket |> Chat.leave() |> Admin.leave() |> assign(view: view)

    # On opening: a view the person may no longer use falls back to the
    # help, and an open conversation catches up.
    defp settle_view(%{assigns: %{view: :chat, chat?: false}} = socket), do: show(socket, :help)
    defp settle_view(%{assigns: %{view: :admin, areas: []}} = socket), do: show(socket, :help)
    defp settle_view(socket), do: Chat.refresh(socket)

    # -- The answer --

    @doc false
    def handle_info({:ria_piece, ref, piece}, %{assigns: %{pending: %{ref: ref}}} = socket) do
      {:noreply, update(socket, :pending, &%{&1 | text: &1.text <> piece})}
    end

    # Unused for `:idle_after`: let the conversation go.
    def handle_info({:ria_idle, token}, %{assigns: %{idle: token, pending: nil}} = socket),
      do: {:noreply, new_conversation(socket)}

    def handle_info({:ria_chat, _id} = message, socket),
      do: {:noreply, Chat.info(message, socket)}

    def handle_info({:ria_poll, :chat, _token} = message, socket),
      do: {:noreply, Chat.info(message, socket)}

    def handle_info({:ria_poll, :inbox, _token} = message, socket),
      do: {:noreply, Admin.info(message, socket)}

    def handle_info(_message, socket), do: {:noreply, socket}

    @doc false
    def handle_async(:answer, {:ok, {:ok, %Answer{} = answer}}, socket) do
      %{pending: pending, count: count, history: history} = socket.assigns
      turn = %{id: "turn-#{count + 1}", question: pending.question, answer: answer}

      entry = %{
        question: pending.question,
        answer: if(answer.mode == :declined, do: nil, else: answer.text),
        sources: answer.sources
      }

      {:noreply,
       socket
       |> assign(pending: nil, count: count + 1, history: history ++ [entry])
       |> stream_insert(:turns, turn)
       |> idle_timer()}
    end

    def handle_async(:answer, {:ok, {:error, reason}}, socket) do
      {:noreply, socket |> assign(pending: nil) |> refused(reason)}
    end

    # Stopped by the person.
    def handle_async(:answer, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

    def handle_async(:answer, {:exit, reason}, socket) do
      Logger.error("Ria could not answer: #{inspect(reason)}")

      {:noreply,
       assign(socket,
         pending: nil,
         notice: "Something went wrong while answering. Please try again.",
         retry: true
       )}
    end

    def handle_async(:test_connection, result, socket),
      do: {:noreply, Admin.tested(socket, result)}

    defp ask(socket, question) do
      %{pending: pending, ria: config} = socket.assigns
      scope = scope(socket)
      question = String.trim(question)

      if pending || question == "" || not config.module.enabled?(scope) do
        socket
      else
        %{conversation_id: conversation_id, history: history, route: route} = socket.assigns
        drawer = self()
        ref = make_ref()

        socket
        |> assign(
          pending: %{ref: ref, question: question, text: ""},
          notice: nil,
          full: false,
          retry: false,
          last_question: question
        )
        |> push_event("ria:asked", %{})
        |> start_async(:answer, fn ->
          Ria.ask(config.host, scope, question,
            page: route,
            history: history,
            conversation_id: conversation_id,
            on_delta: &send(drawer, {:ria_piece, ref, &1})
          )
        end)
      end
    end

    defp refused(socket, :conversation_full) do
      assign(socket,
        notice: "This conversation is full. Start a new one to ask more.",
        full: true
      )
    end

    defp refused(socket, :too_long) do
      assign(socket,
        notice: "Please keep a question under #{socket.assigns.max_question} characters."
      )
    end

    defp refused(socket, _blank), do: socket

    defp rate_turn(socket, turn_id, rating, comment) when is_binary(turn_id) do
      %{ria: config} = socket.assigns

      case config.module.rate_turn(scope(socket), turn_id, rating, comment) do
        :ok -> :ok
        {:ok, _turn} -> :ok
        {:error, error} -> Logger.warning("Ria could not keep a rating: #{inspect(error)}")
      end

      socket
    end

    defp rate_turn(socket, _turn_id, _rating, _comment), do: socket

    @doc false
    def host_rate_turn(config, scope, turn_id, rating, comment) do
      case Ria.rate(config.host, scope, turn_id, rating, comment) do
        {:error, :unsupported} -> {:error, :not_kept}
        result -> result
      end
    end

    defp new_conversation(socket) do
      socket
      |> assign(
        conversation_id: Ria.Turn.new_conversation_id(),
        history: [],
        count: 0,
        pending: nil,
        notice: nil,
        full: false,
        retry: false,
        idle: nil,
        form: to_form(%{"question" => ""})
      )
      |> stream(:turns, [], reset: true)
    end

    # Each answer restarts the wait; only the newest timer counts.
    defp idle_timer(%{assigns: %{ria: %{idle_after: :infinity}}} = socket), do: socket

    defp idle_timer(%{assigns: %{ria: %{idle_after: after_ms}}} = socket) do
      token = make_ref()
      Process.send_after(self(), {:ria_idle, token}, after_ms)
      assign(socket, idle: token)
    end

    # The questions on offer follow the page, worked out only while the
    # drawer is open.
    defp refresh_suggestions(
           %{assigns: %{open: true, route: route, suggested_for: route}} = socket
         ),
         do: socket

    defp refresh_suggestions(%{assigns: %{open: true, route: route}} = socket) do
      suggestions = Ria.suggest(host(socket), scope(socket), route)
      assign(socket, suggestions: suggestions, suggested_for: route)
    end

    defp refresh_suggestions(socket), do: socket

    defp version do
      case Application.spec(:ria, :vsn) do
        nil -> nil
        vsn -> to_string(vsn)
      end
    end

    # A random (version 4) UUID, naming the conversation.
  end
end
