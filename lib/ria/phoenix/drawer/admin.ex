if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.Phoenix.Drawer.Admin do
    @moduledoc false
    # The drawer's settings (Ria.Phoenix.AdminHTML): a tab for each area the
    # person looks after. Every event goes through Ria.Admin or Ria.Chat,
    # which check the person's areas again, so a tab left open after their
    # access changed can do nothing more.

    import Phoenix.Component, only: [assign: 2, to_form: 2]
    import Phoenix.LiveView, only: [push_event: 3, start_async: 3]

    require Logger

    alias Ria.Admin
    alias Ria.Article
    alias Ria.Phoenix.Drawer
    alias Ria.Phoenix.Drawer.Chat
    alias Ria.Settings

    @blank_article %{
      "title" => "",
      "summary" => "",
      "kind" => "task",
      "page" => "",
      "module" => "",
      "requires" => "",
      "keywords" => "",
      "questions" => "",
      "related" => "",
      "body" => "",
      "audience" => "tenant",
      "draft" => "true"
    }

    def init(socket) do
      assign(socket,
        tab: nil,
        admin_notice: nil,
        admin_error: nil,
        settings_form: nil,
        settings_errors: [],
        key_hint: nil,
        key?: false,
        chat_supported?: false,
        testing: false,
        test_result: nil,
        security_form: nil,
        security_errors: [],
        events: [],
        entries: [],
        query: "",
        editor: nil,
        pages: [],
        unanswered: [],
        disliked: [],
        inbox: [],
        inbox_chat: nil,
        inbox_poll: nil,
        audience: :tenant
      )
    end

    def enter(socket) do
      host = Drawer.host(socket)
      principal = host.principal(Drawer.scope(socket))

      case Admin.areas_of(host, principal) do
        [] ->
          assign(socket, view: :help, areas: [])

        [first | _rest] = areas ->
          tab = if socket.assigns.tab in areas, do: socket.assigns.tab, else: first

          socket
          |> assign(view: :admin, areas: areas, audience: principal.audience)
          |> show_tab(tab)
      end
    end

    def leave(socket), do: assign(socket, inbox_poll: nil)

    # -- Events --

    def event("tab", %{"tab" => tab}, socket) do
      case Enum.find(socket.assigns.areas, &(Atom.to_string(&1) == tab)) do
        nil -> socket
        area -> show_tab(socket, area)
      end
    end

    def event("settings_change", %{"settings" => params}, socket) when is_map(params),
      do: assign(socket, settings_form: to_form(params, as: :settings))

    def event("settings_save", %{"settings" => params}, socket) when is_map(params),
      do: save_settings(socket, params)

    # The connection as the form has it now (phx-change keeps it).
    def event("settings_test", _params, %{assigns: %{settings_form: %{} = form}} = socket) do
      host = Drawer.host(socket)
      scope = Drawer.scope(socket)
      params = form.params

      socket
      |> assign(testing: true, test_result: nil, settings_errors: [])
      |> start_async(:test_connection, fn -> Admin.test_connection(host, scope, params) end)
    end

    def event("remove_key", _params, socket) do
      case Admin.remove_key(Drawer.host(socket), Drawer.scope(socket)) do
        {:ok, settings} ->
          socket
          |> settings_loaded(settings)
          |> assign(admin_notice: "The key is removed.", admin_error: nil)
          |> Drawer.refresh_person()

        {:error, error} ->
          failed(socket, error)
      end
    end

    def event("security_change", %{"security" => params}, socket) when is_map(params),
      do: assign(socket, security_form: to_form(params, as: :security))

    def event("security_save", %{"security" => params}, socket) when is_map(params),
      do: save_security(socket, params)

    def event("search", %{"query" => query}, socket) when is_binary(query),
      do: assign(socket, query: String.slice(query, 0, 200))

    def event("article_new", _params, socket), do: open_editor(socket, nil, %{})

    def event("article_edit", %{"id" => id}, socket) when is_binary(id) do
      case Admin.article(Drawer.host(socket), Drawer.scope(socket), id) do
        {:ok, entry} -> open_editor(socket, entry, %{})
        {:error, error} -> failed(socket, error)
      end
    end

    def event(
          "article_change",
          %{"article" => params},
          %{assigns: %{editor: %{} = editor}} = socket
        )
        when is_map(params) do
      params = Map.merge(editor.form.params, params)
      assign(socket, editor: %{editor | form: to_form(params, as: :article)})
    end

    def event("article_save", %{"article" => params} = all, %{assigns: %{editor: %{}}} = socket)
        when is_map(params),
        do: save_article(socket, params, all["action"] == "publish")

    def event("article_preview", _params, %{assigns: %{editor: %{} = editor}} = socket),
      do: assign(socket, editor: %{editor | preview: not editor.preview})

    def event("article_download", _params, %{assigns: %{editor: %{id: id}}} = socket)
        when is_binary(id) do
      case Admin.article(Drawer.host(socket), Drawer.scope(socket), id) do
        {:ok, %{article: article}} ->
          push_event(socket, "ria:download", %{
            name: article.id <> ".md",
            text: Article.to_markdown(article)
          })

        {:error, error} ->
          failed(socket, error)
      end
    end

    def event("article_delete", _params, %{assigns: %{editor: %{id: id} = editor}} = socket)
        when is_binary(id) do
      case Admin.delete_article(Drawer.host(socket), Drawer.scope(socket), id) do
        :ok ->
          notice =
            if editor.origin == :edited,
              do: "The original article is back.",
              else: "The article is deleted."

          socket |> load(:articles) |> assign(admin_notice: notice)

        {:error, :built_in} ->
          assign(socket, admin_error: "A built-in article can be corrected, not deleted.")

        {:error, error} ->
          failed(socket, error)
      end
    end

    def event("article_close", _params, socket),
      do: socket |> assign(admin_notice: nil, admin_error: nil) |> load(:articles)

    # From Insights: an article for a question nobody could answer.
    def event("write", %{"question" => question} = params, socket) when is_binary(question) do
      if :articles in socket.assigns.areas do
        socket
        |> show_tab(:articles)
        |> open_editor(nil, %{"questions" => question, "page" => params["page"] || ""})
      else
        socket
      end
    end

    def event("inbox_open", %{"id" => id}, socket) when is_binary(id) do
      case Enum.find(socket.assigns.inbox, &(to_string(&1.id) == id)) do
        nil -> socket
        conversation -> socket |> assign(inbox_chat: conversation) |> Chat.reload(:inbox_chat)
      end
    end

    def event("inbox_back", _params, socket),
      do: socket |> Chat.watch(nil) |> assign(admin_error: nil) |> load(:support)

    def event("reply", %{"body" => body}, %{assigns: %{inbox_chat: %{}}} = socket)
        when is_binary(body),
        do: Chat.post(socket, :inbox_chat, body, "ria-reply-form")

    def event("chat_close", _params, %{assigns: %{inbox_chat: %{}}} = socket),
      do: Chat.close(socket, :inbox_chat)

    def event(_event, _params, socket), do: socket

    # The connection test, run off the drawer's process.
    def tested(socket, {:ok, {:ok, ms}}),
      do:
        assign(socket,
          testing: false,
          test_result: {:ok, "Connected: the AI answered in #{ms} ms."}
        )

    def tested(socket, {:ok, {:error, {:invalid, errors}}}),
      do: assign(socket, testing: false, settings_errors: errors)

    def tested(socket, {:ok, {:error, error}}) when error in [:forbidden, :unsupported],
      do: socket |> assign(testing: false) |> failed(error)

    def tested(socket, {:ok, {:error, error}}),
      do: assign(socket, testing: false, test_result: {:error, Admin.connection_problem(error)})

    def tested(socket, {:exit, reason}) do
      Logger.error("Ria could not test the AI connection: #{inspect(reason)}")

      assign(socket,
        testing: false,
        test_result: {:error, "The test couldn't finish. Please try again."}
      )
    end

    def info({:ria_poll, :inbox, token}, %{assigns: %{inbox_poll: token}} = socket) do
      socket = if socket.assigns.open, do: refresh_inbox(socket), else: socket
      poll_inbox(socket)
    end

    def info(_message, socket), do: socket

    # -- Tabs --

    defp show_tab(socket, tab) do
      socket
      |> Chat.watch(nil)
      |> assign(tab: tab, admin_notice: nil, admin_error: nil, inbox_poll: nil, inbox_chat: nil)
      |> load(tab)
    end

    defp load(socket, :settings) do
      case Admin.settings(Drawer.host(socket), Drawer.scope(socket)) do
        {:ok, settings} -> settings_loaded(socket, settings)
        {:error, error} -> failed(socket, error)
      end
    end

    defp load(socket, :security) do
      host = Drawer.host(socket)
      scope = Drawer.scope(socket)

      with {:ok, settings} <- Admin.security(host, scope),
           {:ok, events} <- Admin.events(host, scope) do
        assign(socket,
          security_form: security_form(settings),
          security_errors: [],
          events: events
        )
      else
        {:error, error} -> failed(socket, error)
      end
    end

    defp load(socket, :articles) do
      case Admin.articles(Drawer.host(socket), Drawer.scope(socket)) do
        {:ok, entries} -> assign(socket, entries: entries, editor: nil)
        {:error, error} -> failed(socket, error)
      end
    end

    defp load(socket, :insights) do
      host = Drawer.host(socket)
      scope = Drawer.scope(socket)

      with {:ok, unanswered} <- Admin.unanswered(host, scope),
           {:ok, disliked} <- Admin.disliked(host, scope) do
        assign(socket, unanswered: unanswered, disliked: disliked)
      else
        {:error, error} -> failed(socket, error)
      end
    end

    defp load(socket, :support) do
      case Ria.Chat.inbox(Drawer.host(socket), Drawer.scope(socket)) do
        {:ok, inbox} -> socket |> assign(inbox: inbox, inbox_chat: nil) |> poll_inbox()
        {:error, error} -> failed(socket, error)
      end
    end

    # The person no longer looks after it, or the host can't keep it.
    defp failed(socket, :forbidden) do
      case Admin.areas(Drawer.host(socket), Drawer.scope(socket)) do
        [] ->
          socket
          |> assign(areas: [], view: :help, tab: nil)
          |> assign(notice: "You no longer look after these settings.")

        areas ->
          assign(socket,
            areas: areas,
            tab: nil,
            admin_notice: nil,
            admin_error: "You no longer look after that. Choose another tab."
          )
      end
    end

    defp failed(socket, :unsupported),
      do: assign(socket, admin_error: "This system doesn't keep what that needs.")

    defp failed(socket, {:not_found, _id}),
      do: socket |> load(:articles) |> assign(admin_error: "That article is gone.")

    defp failed(socket, error) do
      Logger.warning("Ria's settings failed: #{inspect(error)}")
      assign(socket, admin_notice: nil, admin_error: "Something went wrong. Please try again.")
    end

    # -- General and security --

    defp settings_loaded(socket, settings) do
      assign(socket,
        settings_form: to_form(Settings.to_params(settings), as: :settings),
        settings_errors: [],
        key_hint: Settings.key_hint(settings),
        key?: Settings.key?(settings),
        chat_supported?: Ria.Chat.supported?(Drawer.host(socket)),
        test_result: nil
      )
    end

    defp save_settings(socket, params) do
      case Admin.save_settings(Drawer.host(socket), Drawer.scope(socket), params) do
        {:ok, settings} ->
          socket
          |> settings_loaded(settings)
          |> assign(admin_notice: "Saved. They apply from the next question.", admin_error: nil)
          |> Drawer.refresh_person()

        {:error, {:invalid, errors}} ->
          assign(socket,
            settings_form: to_form(params, as: :settings),
            settings_errors: errors,
            admin_notice: nil
          )

        {:error, error} ->
          failed(socket, error)
      end
    end

    defp security_form(settings), do: to_form(Settings.to_params(settings), as: :security)

    defp save_security(socket, params) do
      host = Drawer.host(socket)
      scope = Drawer.scope(socket)

      case Admin.save_security(host, scope, params) do
        {:ok, settings} ->
          events =
            case Admin.events(host, scope) do
              {:ok, events} -> events
              {:error, _error} -> socket.assigns.events
            end

          socket
          |> assign(security_form: security_form(settings), security_errors: [], events: events)
          |> assign(admin_notice: "Saved. They apply from the next question.", admin_error: nil)
          |> Drawer.refresh_person()

        {:error, {:invalid, errors}} ->
          assign(socket,
            security_form: to_form(params, as: :security),
            security_errors: errors,
            admin_notice: nil
          )

        {:error, error} ->
          failed(socket, error)
      end
    end

    # -- Articles --

    defp open_editor(socket, nil, prefill) do
      form = to_form(Map.merge(@blank_article, prefill), as: :article)

      assign(socket,
        editor: %{id: nil, origin: nil, form: form, errors: [], preview: false},
        pages: pages(socket),
        admin_notice: nil
      )
    end

    defp open_editor(socket, %{article: article, origin: origin}, _prefill) do
      form = to_form(article_params(article), as: :article)

      assign(socket,
        editor: %{id: article.id, origin: origin, form: form, errors: [], preview: false},
        pages: pages(socket)
      )
    end

    defp save_article(socket, params, publish?) do
      %{editor: editor} = socket.assigns
      host = Drawer.host(socket)
      scope = Drawer.scope(socket)

      params =
        editor.form.params
        |> Map.merge(params)
        |> Map.put("draft", to_string(not publish?))
        |> then(&if(editor.id, do: Map.put(&1, "id", editor.id), else: Map.delete(&1, "id")))

      with {:ok, article} <- Admin.save_article(host, scope, params),
           {:ok, entry} <- Admin.article(host, scope, article.id) do
        notice =
          if article.draft,
            do: "Saved as a draft: answers don't use it until it's published.",
            else: "Published: answers use it from the next question."

        socket
        |> open_editor(entry, %{})
        |> assign(admin_notice: notice, admin_error: nil)
      else
        {:error, {:invalid, errors}} ->
          form = to_form(params, as: :article)
          assign(socket, editor: %{editor | form: form, errors: errors}, admin_notice: nil)

        {:error, error} ->
          failed(socket, error)
      end
    end

    defp article_params(%Article{} = article) do
      %{
        "kind" => Atom.to_string(article.kind),
        "title" => article.title,
        "summary" => article.summary,
        "page" => article.page || "",
        "module" => article.module || "",
        "requires" => Enum.join(article.requires, ", "),
        "keywords" => Enum.join(article.keywords, ", "),
        "questions" => Enum.join(article.questions, "\n"),
        "related" => Enum.join(article.related, ", "),
        "body" => article.body,
        "audience" => Atom.to_string(article.audience),
        "draft" => to_string(article.draft)
      }
    end

    # The pages the person can open, for the editor's list of routes.
    defp pages(socket) do
      host = Drawer.host(socket)
      host.pages(host.principal(Drawer.scope(socket)))
    end

    # -- Support --

    defp refresh_inbox(socket) do
      case Ria.Chat.inbox(Drawer.host(socket), Drawer.scope(socket)) do
        {:ok, inbox} -> assign(socket, inbox: inbox)
        {:error, _error} -> socket
      end
    end

    defp poll_inbox(%{assigns: %{ria: %{poll_every: every}}} = socket) do
      token = make_ref()
      Process.send_after(self(), {:ria_poll, :inbox, token}, every * 3)
      assign(socket, inbox_poll: token)
    end
  end
end
