if Code.ensure_loaded?(Plug) do
  defmodule Ria.Plug.Encode do
    @moduledoc false
    # Ria's structs as the HTTP API's JSON, which priv/openapi.json
    # describes: plain maps of strings, numbers, booleans and lists, ids as
    # strings and times in UTC, ISO 8601.

    alias Ria.Answer
    alias Ria.Article
    alias Ria.Card
    alias Ria.Chat.Conversation
    alias Ria.Chat.Message
    alias Ria.Event
    alias Ria.Provider
    alias Ria.Settings

    @article_fields [
      :id,
      :kind,
      :title,
      :summary,
      :page,
      :module,
      :body,
      :requires,
      :audience,
      :keywords,
      :questions,
      :related,
      :draft
    ]

    def answer(%Answer{} = answer) do
      %{
        mode: answer.mode,
        text: answer.text,
        html: html(answer.text),
        reason: answer.reason,
        sources: answer.sources,
        cards: Enum.map(answer.cards, &card/1),
        turn_id: id(answer.turn_id)
      }
    end

    # The access says what the person may do, never why not.
    def card(%Card{} = card) do
      {access, branches} =
        case card.access do
          {:switch_branch, branches} -> {:switch_branch, branches}
          access -> {access, []}
        end

      %{
        id: card.id,
        kind: card.kind,
        title: card.title,
        summary: card.summary,
        body: card.body,
        body_html: html(card.body),
        href: card.href,
        page_label: card.page_label,
        access: access,
        branches: branches
      }
    end

    # Never the key: whether there is one, and its last characters.
    def settings(%Settings{} = settings) do
      %{
        mode: settings.mode,
        provider: settings.provider,
        base_url: settings.base_url,
        model: settings.model,
        has_key: Settings.key?(settings),
        key_hint: Settings.key_hint(settings),
        timeout: settings.timeout,
        reasoning_effort: settings.reasoning_effort,
        daily_limit: settings.daily_limit,
        human_chat: settings.human_chat,
        chat_note: settings.chat_note,
        position: settings.position,
        launcher: settings.launcher,
        providers: Enum.map(Provider.all(), &provider/1)
      }
    end

    def security(%Settings{} = settings) do
      %{
        guard_injection: settings.guard_injection,
        guard_bypass: settings.guard_bypass,
        guard_code: settings.guard_code,
        lockout_after: settings.lockout_after,
        max_question: settings.max_question,
        redact: settings.redact
      }
    end

    def provider(%Provider{} = provider) do
      %{
        id: provider.id,
        name: provider.name,
        base_url: provider.base_url,
        key: provider.key,
        example: provider.example,
        keys_at: provider.keys_at,
        local: provider.local
      }
    end

    def event(%Event{} = event) do
      %{
        id: id(event.id),
        kind: event.kind,
        action: event.action,
        rules: event.rules,
        question: event.question,
        page: event.page,
        details: event.details,
        at: time(event.at),
        user: event.user
      }
    end

    def entry(%{article: article, origin: origin}),
      do: %{article: article(article), origin: origin}

    def article(%Article{} = article), do: Map.take(article, @article_fields)

    def unanswered(item) when is_map(item) do
      %{
        question: item[:question],
        page: item[:page],
        count: item[:count] || 1,
        last_asked: time(item[:last_asked])
      }
    end

    def disliked(item) when is_map(item) do
      %{
        question: item[:question],
        answer: item[:answer],
        comment: item[:comment],
        page: item[:page],
        rated_at: time(item[:rated_at])
      }
    end

    def conversation(%Conversation{} = conversation) do
      %{
        id: id(conversation.id),
        status: conversation.status,
        subject: conversation.subject,
        page: conversation.page,
        transcript: conversation.transcript,
        user: conversation.user,
        agent: conversation.agent,
        waiting: conversation.waiting,
        updated_at: time(conversation.updated_at),
        messages: Enum.map(conversation.messages, &message/1)
      }
    end

    def message(%Message{} = message) do
      %{
        id: id(message.id),
        conversation_id: id(message.conversation_id),
        from: message.from,
        author: message.author,
        body: message.body,
        at: time(message.at)
      }
    end

    # Markdown as safe HTML: every piece of text escaped, links only to the
    # host's own pages (Ria.Markdown).
    def html(nil), do: nil

    def html(markdown) when is_binary(markdown) do
      {:safe, html} = Ria.Markdown.to_html(markdown)
      IO.iodata_to_binary(html)
    end

    def id(nil), do: nil
    def id(id) when is_binary(id), do: id
    def id(id) when is_integer(id), do: Integer.to_string(id)
    def id(id), do: inspect(id)

    def time(nil), do: nil
    def time(%DateTime{} = at), do: DateTime.shift_zone!(at, "Etc/UTC")
    def time(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
  end
end
