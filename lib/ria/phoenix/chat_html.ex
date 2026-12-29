if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.Phoenix.ChatHTML do
    @moduledoc """
    The drawer's conversations with a person (`Ria.Chat`): the person's own
    in the Talk to a person view, and the ones support answers in the
    settings' Support tab (`Ria.Phoenix.AdminHTML`). Messages are plain
    text, shown escaped with their line breaks.
    """

    use Phoenix.Component

    import Ria.Phoenix.Components

    alias Ria.Chat.Conversation
    alias Ria.Chat.Message

    @doc "The Talk to a person view."
    attr(:chat, Conversation, default: nil)
    attr(:chats, :list, required: true)
    attr(:chat_form, Phoenix.HTML.Form, required: true)
    attr(:chat_error, :string, default: nil)
    attr(:chat_note, :string, default: nil)
    attr(:name, :string, required: true)
    attr(:system_name, :string, required: true)
    attr(:count, :integer, required: true, doc: "questions asked of Ria in this conversation")

    def chat(assigns) do
      assigns = assign(assigns, :earlier, earlier(assigns.chats, assigns.chat))

      ~H"""
      <div id="ria-chat" class="ria-view">
        <div id="ria-chat-log" class="ria-body">
          <p :if={@chat_note} id="ria-chat-note" class="ria-chat-note">{@chat_note}</p>

          <div :if={is_nil(@chat)} id="ria-chat-intro" class="ria-intro">
            <p class="ria-text">
              Write to the {@system_name} support team, and someone will answer here.
            </p>
            <p :if={@count > 0} class="ria-label">
              Your questions to {@name} in this conversation go with your message, so you needn't repeat them.
            </p>
          </div>

          <.conversation :if={@chat} id="ria-chat-messages" conversation={@chat} viewer={:user} />

          <p :if={@chat_error} id="ria-chat-error" class="ria-notice" role="alert">{@chat_error}</p>

          <section :if={@earlier != []} id="ria-chat-earlier" class="ria-section">
            <h3 class="ria-section-title">Earlier conversations</h3>
            <ul class="ria-list">
              <li :for={conversation <- @earlier} class="ria-list-item">
                <button
                  id={"ria-chat-show-#{conversation.id}"}
                  type="button"
                  class="ria-list-button"
                  phx-click="chat:show"
                  phx-value-id={conversation.id}
                >
                  <span class="ria-list-title">{conversation.subject}</span>
                  <span class="ria-list-meta">
                    <.status conversation={conversation} />
                    <.time at={conversation.updated_at} />
                  </span>
                </button>
              </li>
            </ul>
          </section>
        </div>

        <footer class="ria-footer">
          <.form
            :if={is_nil(@chat) or @chat.status == :open}
            for={@chat_form}
            id="ria-chat-form"
            class="ria-question-form"
            phx-submit={if @chat, do: "chat:send", else: "chat:start"}
          >
            <textarea
              id="ria-chat-body"
              name="body"
              class="ria-textarea"
              rows="2"
              maxlength={Ria.Chat.max_body()}
              aria-label="Your message"
              placeholder={if @chat, do: "Write a message", else: "What do you need help with?"}
              data-ria-enter
            ></textarea>
            <button
              id="ria-chat-send"
              type="submit"
              class="ria-icon-button ria-send"
              aria-label="Send"
              title="Send"
            >
              <.icon name={:send} />
            </button>
          </.form>
          <div :if={@chat} class="ria-row">
            <button
              :if={@chat.status == :open}
              id="ria-chat-end"
              type="button"
              class="ria-button"
              phx-click="chat:close"
              data-confirm="End this conversation?"
            >
              End the conversation
            </button>
            <button
              :if={@chat.status == :closed}
              id="ria-chat-new"
              type="button"
              class="ria-button"
              phx-click="chat:new"
            >
              Start a new conversation
            </button>
          </div>
        </footer>
      </div>
      """
    end

    @doc false
    attr(:id, :string, required: true)
    attr(:conversation, Conversation, required: true)
    attr(:viewer, :atom, values: [:user, :agent], required: true)

    def conversation(assigns) do
      ~H"""
      <ol id={@id} class="ria-chat-messages" aria-live="polite">
        <li
          :for={{message, index} <- Enum.with_index(@conversation.messages)}
          id={"#{@id}-#{index}"}
          class="ria-message"
          data-from={message.from}
          data-mine={message.from == @viewer}
        >
          <p :if={message.from != :system} class="ria-message-meta">
            <span>{author(message, @viewer, @conversation)}</span>
            <.time at={message.at} />
          </p>
          <p class="ria-message-body">{message.body}</p>
        </li>
      </ol>
      <p :if={@conversation.status == :closed} class="ria-label">This conversation has ended.</p>
      """
    end

    @doc false
    attr(:conversation, Conversation, required: true)

    def status(assigns) do
      assigns = assign(assigns, :state, state(assigns.conversation))

      ~H"""
      <span class="ria-badge" data-state={@state}>{state_label(@state)}</span>
      """
    end

    defp earlier(chats, nil), do: Enum.reject(chats, &(&1.status == :open))
    defp earlier(chats, %Conversation{id: id}), do: Enum.reject(chats, &(&1.id == id))

    defp author(%Message{from: :user}, :user, _conversation), do: "You"

    defp author(%Message{from: :user} = message, :agent, conversation),
      do: message.author || conversation.user || "They"

    defp author(%Message{} = message, _viewer, _conversation), do: message.author || "Support"

    defp state(%Conversation{status: :closed}), do: :closed
    defp state(%Conversation{waiting: true}), do: :waiting
    defp state(%Conversation{}), do: :open

    defp state_label(:closed), do: "Closed"
    defp state_label(:waiting), do: "Waiting"
    defp state_label(:open), do: "Open"
  end
end
