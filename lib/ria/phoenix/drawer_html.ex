if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.Phoenix.DrawerHTML do
    @moduledoc """
    The help drawer's markup and wording (`Ria.Phoenix.Drawer`): its
    button, the panel and its header, the help itself and About. The
    conversation with a person is `Ria.Phoenix.ChatHTML`'s, the settings
    `Ria.Phoenix.AdminHTML`'s.

    Its elements carry `ria-*` classes, styled by `priv/static/ria.css`
    through `--ria-*` variables, so the drawer takes a host's colours
    without its CSS framework.
    """

    use Phoenix.Component

    import Ria.Phoenix.Components

    alias Phoenix.LiveView.JS
    alias Ria.Answer
    alias Ria.Card
    alias Ria.Phoenix.AdminHTML
    alias Ria.Phoenix.ChatHTML

    # Links in answers open the page in the page's LiveView, keeping the drawer.
    @link_attributes [{"data-phx-link", "redirect"}, {"data-phx-link-state", "push"}]

    @chat_keys [:chat, :chats, :chat_form, :chat_error, :chat_note, :name, :system_name, :count]

    @doc "The drawer, for `Ria.Phoenix.Drawer`'s `render/1`."
    def drawer(assigns) do
      ~H"""
      <div
        :if={@enabled}
        id="ria-drawer-root"
        class="ria-drawer"
        phx-hook="RiaDrawer"
        data-position={@position}
        data-launcher={@launcher}
      >
        <div :if={@launcher != :never} id="ria-float" class="ria-float" hidden={@open}>
          <button
            id="ria-launcher"
            type="button"
            class="ria-launcher"
            aria-controls="ria-panel"
            aria-expanded={to_string(@open)}
            title={"Ask #{@name}"}
            hidden={@open}
            phx-click="open"
          >
            <.icon name={:question} />
            <span class="ria-launcher-label">Ask {@name}</span>
          </button>
          <button
            id="ria-launcher-hide"
            type="button"
            class="ria-launcher-hide"
            aria-label={"Minimize #{@name}"}
            title="Minimize to edge"
            hidden={@open}
            data-ria-peek-trigger
          >
            <.icon name={:x_mark} />
          </button>
        </div>

        <aside
          id="ria-panel"
          class="ria-panel"
          data-view={@view}
          role="dialog"
          aria-modal="false"
          aria-labelledby="ria-title"
          hidden={!@open}
          phx-window-keydown={@open && "close"}
          phx-key="Escape"
        >
          <header class="ria-header">
            <div class="ria-heading">
              <button
                :if={@view != :help}
                id="ria-back"
                type="button"
                class="ria-icon-button"
                aria-label="Back to the help"
                title="Back to the help"
                phx-click="view"
                phx-value-to="help"
              >
                <.icon name={:arrow_left} />
              </button>
              <h2 id="ria-title" class="ria-title">{title(@view, @name)}</h2>
            </div>
            <div class="ria-actions">
              <button
                :if={@view == :help and @chat?}
                id="ria-open-chat"
                type="button"
                class="ria-icon-button"
                aria-label="Talk to a person"
                title="Talk to a person"
                phx-click="view"
                phx-value-to="chat"
              >
                <.icon name={:people} />
              </button>
              <button
                :if={@view == :help and @areas != []}
                id="ria-open-settings"
                type="button"
                class="ria-icon-button"
                aria-label="Settings"
                title="Settings"
                phx-click="view"
                phx-value-to="admin"
              >
                <.icon name={:cog} />
              </button>
              <button
                :if={@view == :help}
                id="ria-open-about"
                type="button"
                class="ria-icon-button"
                aria-label={"About #{@name}"}
                title={"About #{@name}"}
                phx-click="view"
                phx-value-to="about"
              >
                <.icon name={:info} />
              </button>
              <button
                :if={@view == :help and @count > 0}
                id="ria-new"
                type="button"
                class="ria-icon-button"
                aria-label="New conversation"
                title="New conversation"
                phx-click="new"
                disabled={@pending != nil}
              >
                <.icon name={:plus} />
              </button>
              <button
                id="ria-close"
                type="button"
                class="ria-icon-button"
                aria-label="Close help"
                title="Close help"
                phx-click="close"
              >
                <.icon name={:x_mark} />
              </button>
            </div>
          </header>

          <%!-- Hidden, never removed, while another view shows: its stream lives in the DOM. --%>
          <div id="ria-help" class="ria-view" hidden={@view != :help}>
            <div id="ria-messages" class="ria-body">
              <div :if={@count == 0 and is_nil(@pending)} id="ria-intro" class="ria-intro">
                <p class="ria-text">
                  Ask how to do something in {@system_name}, or what a page or a term means.
                  Answers come from {@system_name}'s help articles.
                </p>
                <div :if={@suggestions != []} id="ria-suggestions" class="ria-suggestions">
                  <p class="ria-label">On this page</p>
                  <button
                    :for={{question, index} <- Enum.with_index(@suggestions)}
                    id={"ria-suggestion-#{index}"}
                    type="button"
                    class="ria-suggestion"
                    phx-click="ask"
                    phx-value-question={question}
                    disabled={@pending != nil}
                  >
                    {question}
                  </button>
                </div>
              </div>

              <div id="ria-turns" class="ria-turns" phx-update="stream">
                <article :for={{dom_id, turn} <- @streams.turns} id={dom_id} class="ria-turn">
                  <.question text={turn.question} />
                  <.answer answer={turn.answer} dom_id={dom_id} support={@support} chat?={@chat?} />
                </article>
              </div>

              <div :if={@pending} id="ria-pending" class="ria-turn" aria-busy="true">
                <.question text={@pending.question} />
                <p :if={streaming_text(@pending.text) == ""} class="ria-waiting">
                  <span class="ria-spinner" aria-hidden="true"></span>
                  Looking through the help articles...
                </p>
                <p :if={streaming_text(@pending.text) != ""} id="ria-streaming" class="ria-streaming">
                  {streaming_text(@pending.text)}
                </p>
                <button id="ria-stop" type="button" class="ria-button" phx-click="stop">
                  <.icon name={:stop} /> Stop
                </button>
              </div>

              <div :if={@notice} id="ria-notice" class="ria-notice" role="alert">
                <p>{@notice}</p>
                <button
                  :if={@full}
                  id="ria-notice-new"
                  type="button"
                  class="ria-button"
                  phx-click="new"
                >
                  Start a new conversation
                </button>
                <button
                  :if={@retry and @last_question != nil}
                  id="ria-retry"
                  type="button"
                  class="ria-button"
                  phx-click="retry"
                >
                  Try again
                </button>
              </div>
            </div>

            <footer class="ria-footer">
              <.form
                for={@form}
                id="ria-question-form"
                class="ria-question-form"
                phx-submit="ask"
              >
                <textarea
                  id="ria-question"
                  name={@form[:question].name}
                  class="ria-textarea"
                  rows="2"
                  maxlength={@max_question}
                  aria-label="Your question"
                  placeholder={placeholder(@example)}
                  data-ria-enter
                ></textarea>
                <button
                  id="ria-send"
                  type="submit"
                  class="ria-icon-button ria-send"
                  aria-label="Send"
                  title="Send"
                  disabled={@pending != nil}
                >
                  <.icon name={:send} />
                </button>
              </.form>
              <p :if={@outside?} id="ria-privacy" class="ria-privacy">
                Questions are answered by an outside AI service. Don't include passwords or customers' details.
              </p>
            </footer>
          </div>

          <ChatHTML.chat :if={@view == :chat} {chat_assigns(assigns)} />
          <AdminHTML.admin :if={@view == :admin} {admin_assigns(assigns)} />
          <.about
            :if={@view == :about}
            name={@name}
            system_name={@system_name}
            chat?={@chat?}
            version={@version}
          />
        </aside>
      </div>
      """
    end

    attr(:text, :string, required: true)

    defp question(assigns) do
      ~H"""
      <p class="ria-question">{@text}</p>
      """
    end

    attr(:answer, Answer, required: true)
    attr(:dom_id, :string, required: true)
    attr(:support, :string, default: nil)
    attr(:chat?, :boolean, default: false)

    defp answer(assigns) do
      assigns = assign(assigns, :offer, assigns.chat? and unhelpful?(assigns.answer))

      ~H"""
      <div class="ria-answer">
        <div :if={@answer.mode == :ai} id={"#{@dom_id}-text"} class="ria-markdown">
          {markdown(@answer.text)}
        </div>
        <p :if={@answer.mode == :declined} class="ria-text">{@answer.text}</p>
        <p :if={@answer.mode == :articles_only} class="ria-text">
          {articles_only_note(@answer, @support)}
        </p>
        <.source
          :for={{card, index} <- Enum.with_index(@answer.cards)}
          id={"#{@dom_id}-card-#{index}"}
          card={card}
          open={@answer.mode == :articles_only and index == 0}
          support={@support}
        />
        <div :if={@answer.mode == :ai or @offer} class="ria-answer-actions">
          <button
            :if={@answer.mode == :ai}
            id={"#{@dom_id}-copy"}
            type="button"
            class="ria-button"
            title="Copy the answer"
            phx-click={JS.dispatch("ria:copy", detail: %{from: "##{@dom_id}-text"})}
          >
            <.icon name={:copy} /> Copy
          </button>
          <button
            :if={@offer}
            id={"#{@dom_id}-talk"}
            type="button"
            class="ria-button"
            phx-click="view"
            phx-value-to="chat"
          >
            <.icon name={:people} /> Talk to a person
          </button>
        </div>
        <.feedback
          :if={@answer.turn_id}
          dom_id={@dom_id}
          turn_id={to_string(@answer.turn_id)}
          chat?={@chat? and not @offer}
        />
      </div>
      """
    end

    attr(:id, :string, required: true)
    attr(:card, Card, required: true)
    attr(:open, :boolean, required: true)
    attr(:support, :string, default: nil)

    defp source(assigns) do
      assigns = assign(assigns, :note, access_note(assigns.card.access, assigns.support))

      ~H"""
      <section id={@id} class="ria-card">
        <h3 class="ria-card-title">{@card.title}</h3>
        <p class="ria-card-summary">{@card.summary}</p>
        <p :if={@note} class="ria-card-note">{@note}</p>
        <details :if={@card.body} class="ria-card-steps" open={@open}>
          <summary>{steps_label(@card.kind)}</summary>
          <div class="ria-markdown">{markdown(@card.body)}</div>
        </details>
        <.link :if={@card.href} id={"#{@id}-open"} navigate={@card.href} class="ria-button">
          Open {@card.page_label || "the page"}
        </.link>
      </section>
      """
    end

    attr(:dom_id, :string, required: true)
    attr(:turn_id, :string, required: true)
    attr(:chat?, :boolean, default: false)

    defp feedback(assigns) do
      ~H"""
      <div class="ria-feedback">
        <div class="ria-rating">
          <span>Was this helpful?</span>
          <button
            id={"#{@dom_id}-up"}
            type="button"
            class="ria-icon-button ria-icon-button-small"
            aria-label="Helpful"
            title="Helpful"
            aria-pressed="false"
            phx-click={rate(@dom_id, @turn_id, 1)}
          >
            <.icon name={:thumb_up} />
          </button>
          <button
            id={"#{@dom_id}-down"}
            type="button"
            class="ria-icon-button ria-icon-button-small"
            aria-label="Not helpful"
            title="Not helpful"
            aria-pressed="false"
            phx-click={rate(@dom_id, @turn_id, -1)}
          >
            <.icon name={:thumb_down} />
          </button>
        </div>
        <.form
          for={to_form(%{"comment" => ""})}
          id={"#{@dom_id}-comment"}
          class="ria-comment ria-hidden"
          phx-submit={
            JS.push("comment")
            |> JS.hide(to: "##{@dom_id}-comment")
            |> JS.show(to: "##{@dom_id}-thanks")
          }
        >
          <input type="hidden" name="turn" value={@turn_id} />
          <label for={"#{@dom_id}-comment-text"} class="ria-label">
            What was wrong? (optional)
          </label>
          <textarea
            id={"#{@dom_id}-comment-text"}
            name="comment"
            class="ria-textarea"
            rows="2"
            maxlength="1000"
            placeholder="e.g. It sent me to the wrong page"
          ></textarea>
          <button type="submit" class="ria-button">Send</button>
        </.form>
        <div id={"#{@dom_id}-thanks"} class="ria-thanks ria-hidden">
          <p>Thanks for telling us.</p>
          <button
            :if={@chat?}
            id={"#{@dom_id}-thanks-talk"}
            type="button"
            class="ria-button"
            phx-click="view"
            phx-value-to="chat"
          >
            <.icon name={:people} /> Talk to a person
          </button>
        </div>
      </div>
      """
    end

    attr(:name, :string, required: true)
    attr(:system_name, :string, required: true)
    attr(:chat?, :boolean, required: true)
    attr(:version, :string, default: nil)

    defp about(assigns) do
      ~H"""
      <div id="ria-about" class="ria-view">
        <div class="ria-body">
          <section class="ria-about">
            <p class="ria-text">
              {@name} helps you get things done in {@system_name}. Ask how to do something,
              or what a page or a term means, and it answers from {@system_name}'s help articles,
              with a link to each page.
            </p>
            <p class="ria-text">
              It only gives steps you're allowed to follow. Where you need access you haven't got,
              it tells you to ask your administrator.
            </p>
            <p :if={@chat?} class="ria-text">
              When it can't help, you can talk to a person from the support team.
            </p>
            <p :if={@version} id="ria-version" class="ria-label">
              {Ria.default_name()} {@version}
            </p>
            <p class="ria-label">
              <a
                id="ria-sandbox"
                href={sandbox_url()}
                class="ria-link"
                target="_blank"
                rel="noopener noreferrer"
              >
                Try {Ria.default_name()} in its sandbox
              </a>
            </p>
          </section>
          <footer id="ria-signoff" class="ria-signoff">
            <p class="ria-signoff-text">Conjured up by SangRogers</p>
            <div class="ria-links">
              <a
                id="ria-author-github"
                href="https://github.com/SangRJ"
                class="ria-icon-button"
                target="_blank"
                rel="noopener noreferrer"
                aria-label="SangRogers on GitHub"
                title="GitHub"
              >
                <.mark name={:github} />
              </a>
              <a
                id="ria-author-email"
                href="mailto:sangalerogers@gmail.com"
                class="ria-icon-button"
                aria-label="E-mail SangRogers"
                title="E-mail"
              >
                <.icon name={:envelope} />
              </a>
              <a
                id="ria-author-linkedin"
                href="https://www.linkedin.com/in/rogers-sangale"
                class="ria-icon-button"
                target="_blank"
                rel="noopener noreferrer"
                aria-label="SangRogers on LinkedIn"
                title="LinkedIn"
              >
                <.mark name={:linkedin} />
              </a>
            </div>
          </footer>
        </div>
      </div>
      """
    end

    # R.I.A's sandbox: a make-believe shop with R.I.A built in, where anyone
    # can try it as each kind of person.
    defp sandbox_url, do: "https://ria-sandbox.onrender.com"

    defp chat_assigns(assigns), do: Map.take(assigns, @chat_keys)
    defp admin_assigns(assigns), do: Map.take(assigns, AdminHTML.keys())

    # -- Wording --

    defp title(:help, name), do: name
    defp title(:chat, _name), do: "Talk to a person"
    defp title(:admin, name), do: "#{name} settings"
    defp title(:about, name), do: "About #{name}"

    defp markdown(text), do: Ria.Markdown.to_html(text || "", link_attributes: @link_attributes)

    defp placeholder(nil), do: "Type your question"
    defp placeholder(example), do: "e.g. " <> example

    @doc """
    `text`, an answer streaming in, as the drawer shows it meanwhile: the
    model ends its answer with a `Sources:` line, which the checked answer
    leaves out, so it is hidden here too.

        iex> Ria.Phoenix.DrawerHTML.streaming_text("Open Stock.\\nSources: stock.view")
        "Open Stock."
    """
    @spec streaming_text(String.t()) :: String.t()
    def streaming_text(text) do
      text
      |> String.replace(~r/(\A|\n)[ \t]*Sources?:.*\z/su, "")
      |> String.trim()
    end

    # Ria couldn't help: it declined, found no article, or answered from none.
    defp unhelpful?(%Answer{mode: :declined}), do: true
    defp unhelpful?(%Answer{mode: :articles_only, cards: []}), do: true
    defp unhelpful?(%Answer{mode: :ai, sources: []}), do: true
    defp unhelpful?(%Answer{}), do: false

    defp articles_only_note(%Answer{cards: []}, support),
      do: with_support("I couldn't find a help article about that. Try other words.", support)

    defp articles_only_note(%Answer{reason: :off}, _support),
      do: "Here is what the help articles say:"

    defp articles_only_note(%Answer{reason: :daily_limit}, _support),
      do: "You've had today's AI answers. Here is what the help articles say:"

    defp articles_only_note(%Answer{}, _support),
      do: "AI answers are unavailable right now. Here is what the help articles say:"

    defp access_note(:ok, _support), do: nil

    defp access_note({:switch_branch, branches}, _support),
      do: "You can do this in #{and_list(branches)} only. Switch branch first."

    # Never what is missing, or who has it: the person asks their administrator.
    defp access_note(:denied, nil), do: "Ask your administrator."
    defp access_note(:denied, support), do: support

    defp with_support(text, nil), do: text
    defp with_support(text, support), do: text <> " " <> support

    defp steps_label(:task), do: "Show the steps"
    defp steps_label(:page), do: "About this page"
    defp steps_label(_kind), do: "Read more"

    defp and_list([one]), do: one

    defp and_list(items),
      do: Enum.join(Enum.drop(items, -1), ", ") <> " and " <> List.last(items)

    defp rate(dom_id, turn_id, 1) do
      JS.push("rate", value: %{turn: turn_id, rating: 1})
      |> JS.set_attribute({"aria-pressed", "true"})
      |> JS.set_attribute({"aria-pressed", "false"}, to: "##{dom_id}-down")
      |> JS.hide(to: "##{dom_id}-comment")
    end

    defp rate(dom_id, turn_id, -1) do
      JS.push("rate", value: %{turn: turn_id, rating: -1})
      |> JS.set_attribute({"aria-pressed", "true"})
      |> JS.set_attribute({"aria-pressed", "false"}, to: "##{dom_id}-up")
      |> JS.show(to: "##{dom_id}-comment")
    end
  end
end
