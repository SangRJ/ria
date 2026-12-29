if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.Phoenix.Drawer.Chat do
    @moduledoc false
    # The drawer's conversations with a person (Ria.Chat): the person's own,
    # in the Talk to a person view (the `:chat` assign), and the one support
    # has open in the settings' Support tab (`:inbox_chat`). Ria.Chat checks
    # who may do what, on every event.
    #
    # The conversation showing is watched: through the host's PubSub when
    # the drawer has one, else by asking the host again every `:poll_every`.

    import Phoenix.Component, only: [assign: 2, assign: 3, to_form: 1]
    import Phoenix.LiveView, only: [connected?: 1, push_event: 3]

    require Logger

    alias Ria.Chat.Conversation
    alias Ria.Phoenix.Drawer

    def init(socket) do
      assign(socket,
        chats: [],
        chat: nil,
        chat_form: to_form(%{"body" => ""}),
        chat_error: nil,
        watching: nil,
        chat_poll: nil
      )
    end

    # -- The person's own conversations --

    def enter(socket) do
      case Ria.Chat.own(Drawer.host(socket), Drawer.scope(socket)) do
        {:ok, chats} ->
          socket
          |> assign(view: :chat, chats: chats, chat: current(chats, socket.assigns.chat))
          |> assign(chat_error: nil)
          |> reload(:chat)

        {:error, _unavailable} ->
          assign(socket,
            view: :help,
            chat?: false,
            notice: "Talking to a person isn't available right now."
          )
      end
    end

    def leave(socket), do: watch(socket, nil)

    # The conversation showing, again: after the drawer opens, or a message.
    def refresh(%{assigns: %{view: :chat}} = socket), do: reload(socket, :chat)

    def refresh(%{assigns: %{view: :admin, tab: :support}} = socket),
      do: reload(socket, :inbox_chat)

    def refresh(socket), do: socket

    def event("start", %{"body" => body}, socket) when is_binary(body) do
      %{history: history, route: route} = socket.assigns
      host = Drawer.host(socket)

      case Ria.Chat.open(host, Drawer.scope(socket), body, history: history, page: route) do
        {:ok, conversation} ->
          socket
          |> assign(chats: [conversation | socket.assigns.chats], chat: conversation)
          |> assign(chat_error: nil)
          |> watch(conversation.id)
          |> push_event("ria:reset", %{id: "ria-chat-form"})

        {:error, error} ->
          assign(socket, chat_error: problem(error))
      end
    end

    def event("send", %{"body" => body}, %{assigns: %{chat: %Conversation{}}} = socket)
        when is_binary(body),
        do: post(socket, :chat, body, "ria-chat-form")

    def event("close", _params, %{assigns: %{chat: %Conversation{}}} = socket),
      do: socket |> close(:chat) |> list()

    def event("show", %{"id" => id}, socket) when is_binary(id) do
      case Enum.find(socket.assigns.chats, &(to_string(&1.id) == id)) do
        nil -> socket
        conversation -> socket |> assign(chat: conversation, chat_error: nil) |> reload(:chat)
      end
    end

    def event("new", _params, socket),
      do: socket |> assign(chat: nil, chat_error: nil) |> watch(nil)

    def event(_event, _params, socket), do: socket

    defp current(chats, shown) do
      Enum.find(chats, &(&1.status == :open)) ||
        (shown && Enum.find(chats, &(&1.id == shown.id)))
    end

    defp list(socket) do
      case Ria.Chat.own(Drawer.host(socket), Drawer.scope(socket)) do
        {:ok, chats} -> assign(socket, chats: chats)
        {:error, _error} -> socket
      end
    end

    # -- Either side --

    @doc false
    def reload(socket, key) do
      case socket.assigns[key] do
        %Conversation{id: id} ->
          loaded(socket, key, Ria.Chat.get(Drawer.host(socket), Drawer.scope(socket), id))

        nil ->
          watch(socket, nil)
      end
    end

    defp loaded(socket, key, {:ok, conversation}) do
      socket
      |> assign(key, conversation)
      |> watch(if conversation.status == :open, do: conversation.id)
    end

    defp loaded(socket, key, {:error, error}) do
      unless expected?(error),
        do: Logger.warning("Ria could not load a conversation: #{inspect(error)}")

      socket |> assign(key, nil) |> watch(nil)
    end

    @doc false
    def post(socket, key, body, form) do
      %Conversation{id: id} = socket.assigns[key]

      case Ria.Chat.post(Drawer.host(socket), Drawer.scope(socket), id, body) do
        {:ok, _message} ->
          socket
          |> notify(id)
          |> say(key, nil)
          |> reload(key)
          |> push_event("ria:reset", %{id: form})

        {:error, :closed} ->
          socket |> reload(key) |> say(key, problem(:closed))

        {:error, error} ->
          say(socket, key, problem(error))
      end
    end

    @doc false
    def close(socket, key) do
      %Conversation{id: id} = socket.assigns[key]

      case Ria.Chat.close(Drawer.host(socket), Drawer.scope(socket), id) do
        :ok -> socket |> notify(id) |> reload(key)
        {:error, error} -> say(socket, key, problem(error))
      end
    end

    # A message or the poll: the conversation showing may have changed.
    def info({:ria_chat, id}, %{assigns: %{watching: watching}} = socket)
        when not is_nil(watching) do
      if to_string(id) == to_string(watching), do: refresh(socket), else: socket
    end

    def info({:ria_poll, :chat, token}, %{assigns: %{chat_poll: token}} = socket) do
      socket = if socket.assigns.open, do: refresh(socket), else: socket

      # Still watching the same conversation: ask again later.
      if socket.assigns.chat_poll == token, do: schedule(socket, token)
      socket
    end

    def info(_message, socket), do: socket

    # -- Watching --

    @doc false
    def watch(%{assigns: %{watching: id}} = socket, id), do: socket
    def watch(socket, id), do: socket |> unsubscribe() |> subscribe(id)

    defp subscribe(socket, nil), do: assign(socket, watching: nil, chat_poll: nil)

    defp subscribe(%{assigns: %{ria: %{pubsub: nil}}} = socket, id) do
      token = make_ref()
      schedule(socket, token)
      assign(socket, watching: id, chat_poll: token)
    end

    defp subscribe(%{assigns: %{ria: %{pubsub: pubsub}}} = socket, id) do
      if connected?(socket), do: Phoenix.PubSub.subscribe(pubsub, Ria.Phoenix.chat_topic(id))
      assign(socket, watching: id, chat_poll: nil)
    end

    defp unsubscribe(%{assigns: %{watching: nil}} = socket), do: socket
    defp unsubscribe(%{assigns: %{ria: %{pubsub: nil}}} = socket), do: socket

    defp unsubscribe(%{assigns: %{ria: %{pubsub: pubsub}, watching: id}} = socket) do
      Phoenix.PubSub.unsubscribe(pubsub, Ria.Phoenix.chat_topic(id))
      socket
    end

    defp schedule(%{assigns: %{ria: %{poll_every: every}}}, token),
      do: Process.send_after(self(), {:ria_poll, :chat, token}, every)

    # Tells the other side's drawers, which watch the same conversation.
    defp notify(%{assigns: %{ria: %{pubsub: nil}}} = socket, _id), do: socket

    defp notify(%{assigns: %{ria: %{pubsub: pubsub}}} = socket, id) do
      Phoenix.PubSub.broadcast_from(pubsub, self(), Ria.Phoenix.chat_topic(id), {:ria_chat, id})
      socket
    end

    # -- Wording --

    defp say(socket, :chat, message), do: assign(socket, chat_error: message)
    defp say(socket, :inbox_chat, message), do: assign(socket, admin_error: message)

    defp problem(:blank), do: "Write a message first."
    defp problem(:too_long), do: "Please keep a message under #{Ria.Chat.max_body()} characters."
    defp problem(:unavailable), do: "Talking to a person isn't available right now."
    defp problem(:closed), do: "This conversation has ended. Start a new one to write again."
    defp problem(:forbidden), do: "That conversation isn't one you may answer."
    defp problem({:not_found, _id}), do: "That conversation is gone."

    defp problem(error) do
      Logger.warning("Ria could not keep a message: #{inspect(error)}")
      "Your message couldn't be sent. Please try again."
    end

    defp expected?(error),
      do: error in [:forbidden, :unavailable, :not_found] or match?({:not_found, _id}, error)
  end
end
