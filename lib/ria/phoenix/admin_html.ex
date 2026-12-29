if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Ria.Phoenix.AdminHTML do
    @moduledoc """
    The drawer's settings, for the people who look after Ria (`Ria.Admin`):
    a tab for each area they look after (`Ria.Principal`'s `:manages`).

      * General (`:settings`): how questions are answered, the AI
        connection, talking to a person, and where the drawer's button
        floats.
      * Articles (`:articles`): write, correct, preview and download help
        articles.
      * Insights (`:insights`): what no article answered, and answers people
        found unhelpful.
      * Security (`:security`): the guard, limits and privacy, and recent
        events.
      * Support (`:support`): conversations people started with a person.
    """

    use Phoenix.Component

    import Ria.Phoenix.Components

    alias Ria.Event
    alias Ria.Phoenix.ChatHTML
    alias Ria.Provider

    @link_attributes [{"data-phx-link", "redirect"}, {"data-phx-link-state", "push"}]

    @keys [
      :areas,
      :tab,
      :admin_notice,
      :admin_error,
      :settings_form,
      :settings_errors,
      :key_hint,
      :key?,
      :chat_supported?,
      :testing,
      :test_result,
      :security_form,
      :security_errors,
      :events,
      :entries,
      :query,
      :editor,
      :pages,
      :unanswered,
      :disliked,
      :inbox,
      :inbox_chat,
      :audience,
      :name,
      :system_name
    ]

    @doc false
    def keys, do: @keys

    @doc "The settings view."
    def admin(assigns) do
      ~H"""
      <div id="ria-admin" class="ria-view">
        <nav class="ria-tabs" role="tablist" aria-label="Settings">
          <button
            :for={area <- @areas}
            id={"ria-tab-#{area}"}
            type="button"
            role="tab"
            class="ria-tab"
            aria-selected={to_string(@tab == area)}
            phx-click="admin:tab"
            phx-value-tab={area}
          >
            {tab_label(area)}
          </button>
        </nav>
        <div id="ria-admin-body" class="ria-body">
          <p :if={@admin_notice} id="ria-admin-notice" class="ria-saved" role="status">
            {@admin_notice}
          </p>
          <p :if={@admin_error} id="ria-admin-error" class="ria-notice" role="alert">
            {@admin_error}
          </p>
          {tab(assigns)}
        </div>
      </div>
      """
    end

    defp tab(%{tab: :settings, settings_form: %{}} = assigns), do: general(assigns)
    defp tab(%{tab: :security, security_form: %{}} = assigns), do: security(assigns)
    defp tab(%{tab: :articles, editor: nil} = assigns), do: articles(assigns)
    defp tab(%{tab: :articles} = assigns), do: editor(assigns)
    defp tab(%{tab: :insights} = assigns), do: insights(assigns)
    defp tab(%{tab: :support, inbox_chat: nil} = assigns), do: inbox(assigns)
    defp tab(%{tab: :support} = assigns), do: inbox_chat(assigns)
    defp tab(assigns), do: ~H""

    # -- General --

    defp general(assigns) do
      form = assigns.settings_form
      provider = Provider.get(value(form, :provider))

      assigns =
        assign(assigns,
          provider: provider,
          ai?: value(form, :mode) in ["ai", "both"],
          errors: assigns.settings_errors
        )

      ~H"""
      <.form
        for={@settings_form}
        id="ria-settings-form"
        class="ria-form"
        phx-change="admin:settings_change"
        phx-submit="admin:settings_save"
      >
        <fieldset class="ria-section">
          <legend class="ria-section-title">How questions are answered</legend>
          <label :for={{mode, title, hint} <- modes()} class="ria-choice">
            <input
              type="radio"
              id={"ria-mode-#{mode}"}
              name="settings[mode]"
              value={mode}
              checked={value(@settings_form, :mode) == mode}
            />
            <span>
              <span class="ria-choice-title">{title}</span>
              <span class="ria-hint">{hint}</span>
            </span>
          </label>
          <p :for={message <- errors_for(@errors, :mode)} class="ria-field-error">{message}</p>
        </fieldset>

        <fieldset :if={@ai?} id="ria-connection" class="ria-section">
          <legend class="ria-section-title">The AI</legend>
          <.field id="ria-provider" label="Provider" errors={errors_for(@errors, :provider)}>
            <select id="ria-provider" name="settings[provider]" class="ria-input">
              <option value="" selected={is_nil(@provider)}>{@system_name}'s own setup</option>
              <option
                :for={provider <- Provider.all()}
                value={provider.id}
                selected={@provider && @provider.id == provider.id}
              >
                {provider.name}
              </option>
            </select>
          </.field>
          <.field
            :if={@provider && is_nil(@provider.base_url)}
            id="ria-base-url"
            label="Address"
            hint="The API's root, such as https://nim.example.com/v1"
            errors={errors_for(@errors, :base_url)}
          >
            <input
              id="ria-base-url"
              type="url"
              name="settings[base_url]"
              value={value(@settings_form, :base_url)}
              class="ria-input"
              autocomplete="off"
            />
          </.field>
          <.field
            :if={@provider}
            id="ria-model"
            label="Model"
            hint="Its name at the provider. Test the connection to check it answers."
            errors={errors_for(@errors, :model)}
          >
            <input
              id="ria-model"
              type="text"
              name="settings[model]"
              value={value(@settings_form, :model)}
              placeholder={@provider.example && "e.g. " <> @provider.example}
              class="ria-input"
              autocomplete="off"
            />
          </.field>
          <.field
            :if={@provider}
            id="ria-api-key"
            label={if @provider.key == :required, do: "Key", else: "Key (optional)"}
            hint={key_hint(@key_hint)}
            errors={errors_for(@errors, :api_key)}
          >
            <input
              id="ria-api-key"
              type="password"
              name="settings[api_key]"
              class="ria-input"
              autocomplete="off"
              placeholder={if @key?, do: "Leave empty to keep the saved key", else: "Paste the key"}
            />
            <div class="ria-row">
              <a
                :if={@provider.keys_at}
                href={@provider.keys_at}
                target="_blank"
                rel="noopener noreferrer"
                class="ria-link"
              >
                Get a key
              </a>
              <button
                :if={@key?}
                id="ria-remove-key"
                type="button"
                class="ria-button"
                phx-click="admin:remove_key"
                data-confirm="Remove the saved key?"
              >
                Remove the key
              </button>
            </div>
          </.field>
          <div class="ria-grid">
            <.field
              id="ria-timeout"
              label="Wait for the AI (seconds)"
              errors={errors_for(@errors, :timeout)}
            >
              <input
                id="ria-timeout"
                type="number"
                min="5"
                max="600"
                name="settings[timeout]"
                value={value(@settings_form, :timeout)}
                class="ria-input"
              />
            </.field>
            <.field
              id="ria-effort"
              label="Thinking"
              hint="Less is faster."
              errors={errors_for(@errors, :reasoning_effort)}
            >
              <select id="ria-effort" name="settings[reasoning_effort]" class="ria-input">
                <option value="" selected={value(@settings_form, :reasoning_effort) == ""}>
                  The model's default
                </option>
                <option
                  :for={effort <- Ria.Settings.efforts()}
                  value={effort}
                  selected={value(@settings_form, :reasoning_effort) == effort}
                >
                  {String.capitalize(effort)}
                </option>
              </select>
            </.field>
            <.field
              id="ria-daily-limit"
              label="AI answers a day, per person"
              hint="Empty: no limit."
              errors={errors_for(@errors, :daily_limit)}
            >
              <input
                id="ria-daily-limit"
                type="number"
                min="0"
                name="settings[daily_limit]"
                value={value(@settings_form, :daily_limit)}
                class="ria-input"
              />
            </.field>
          </div>
          <div class="ria-row">
            <button
              id="ria-test"
              type="button"
              class="ria-button"
              phx-click="admin:settings_test"
              disabled={@testing}
            >
              {if @testing, do: "Testing...", else: "Test the connection"}
            </button>
            <p
              :if={@test_result}
              id="ria-test-result"
              class="ria-test-result"
              data-ok={elem(@test_result, 0) == :ok}
              role="status"
            >
              {elem(@test_result, 1)}
            </p>
          </div>
        </fieldset>

        <fieldset :if={@chat_supported?} id="ria-human-chat-settings" class="ria-section">
          <legend class="ria-section-title">Talking to a person</legend>
          <label class="ria-check">
            <input type="hidden" name="settings[human_chat]" value="false" />
            <input
              id="ria-human-chat"
              type="checkbox"
              name="settings[human_chat]"
              value="true"
              checked={value(@settings_form, :human_chat) == "true"}
            />
            <span>Let people write to the support team from {@name}</span>
          </label>
          <.field
            id="ria-chat-note-input"
            label="A line shown above the conversation"
            hint="e.g. We reply within an hour, Monday to Friday."
            errors={errors_for(@errors, :chat_note)}
          >
            <input
              id="ria-chat-note-input"
              type="text"
              maxlength="300"
              name="settings[chat_note]"
              value={value(@settings_form, :chat_note)}
              class="ria-input"
            />
          </.field>
        </fieldset>

        <fieldset id="ria-placement" class="ria-section">
          <legend class="ria-section-title">Where {@name} sits</legend>
          <div class="ria-grid">
            <.field
              id="ria-position"
              label="Its button floats at"
              hint="The panel opens on the same side."
              errors={errors_for(@errors, :position)}
            >
              <select id="ria-position" name="settings[position]" class="ria-input">
                <option
                  :for={{position, label} <- positions()}
                  value={position}
                  selected={value(@settings_form, :position) == position}
                >
                  {label}
                </option>
              </select>
            </.field>
            <.field id="ria-launcher-choice" label="The button" errors={errors_for(@errors, :launcher)}>
              <select id="ria-launcher-choice" name="settings[launcher]" class="ria-input">
                <option
                  :for={{launcher, label} <- launchers()}
                  value={launcher}
                  selected={value(@settings_form, :launcher) == launcher}
                >
                  {label}
                </option>
              </select>
            </.field>
          </div>
        </fieldset>

        <div class="ria-row">
          <button id="ria-settings-save" type="submit" class="ria-button ria-button-primary">
            Save
          </button>
        </div>
      </.form>
      """
    end

    # -- Security --

    defp security(assigns) do
      assigns = assign(assigns, :errors, assigns.security_errors)

      ~H"""
      <.form
        for={@security_form}
        id="ria-security-form"
        class="ria-form"
        phx-change="admin:security_change"
        phx-submit="admin:security_save"
      >
        <fieldset class="ria-section">
          <legend class="ria-section-title">The guard</legend>
          <p class="ria-hint">
            {@name} checks every question before it answers. Each kind of misuse can be stopped,
            answered and recorded, or let through. Whatever you choose, nobody gets steps their
            access doesn't allow.
          </p>
          <.field
            :for={{field, label, hint} <- guards()}
            id={"ria-#{field}"}
            label={label}
            hint={hint}
            errors={errors_for(@errors, field)}
          >
            <select id={"ria-#{field}"} name={"security[#{field}]"} class="ria-input">
              <option
                :for={{action, text} <- guard_actions()}
                value={action}
                selected={value(@security_form, field) == action}
              >
                {text}
              </option>
            </select>
          </.field>
        </fieldset>

        <fieldset class="ria-section">
          <legend class="ria-section-title">Limits and privacy</legend>
          <div class="ria-grid">
            <.field
              id="ria-lockout-after"
              label="Stop answering someone after this many stopped or recorded questions in a day"
              hint="Empty: never."
              errors={errors_for(@errors, :lockout_after)}
            >
              <input
                id="ria-lockout-after"
                type="number"
                min="1"
                max="100"
                name="security[lockout_after]"
                value={value(@security_form, :lockout_after)}
                class="ria-input"
              />
            </.field>
            <.field
              id="ria-max-question"
              label="The longest question, in characters"
              errors={errors_for(@errors, :max_question)}
            >
              <input
                id="ria-max-question"
                type="number"
                min="100"
                max="4000"
                name="security[max_question]"
                value={value(@security_form, :max_question)}
                class="ria-input"
              />
            </.field>
          </div>
          <label class="ria-check">
            <input type="hidden" name="security[redact]" value="false" />
            <input
              id="ria-redact"
              type="checkbox"
              name="security[redact]"
              value="true"
              checked={value(@security_form, :redact) == "true"}
            />
            <span>
              Take personal details (e-mail addresses, phone, card and account numbers, keys and
              passwords) out of questions before the AI or the history sees them
            </span>
          </label>
        </fieldset>

        <div class="ria-row">
          <button id="ria-security-save" type="submit" class="ria-button ria-button-primary">
            Save
          </button>
        </div>
      </.form>

      <section id="ria-events" class="ria-section">
        <h3 class="ria-section-title">Recent events</h3>
        <p :if={@events == []} class="ria-hint">
          Nothing yet. Questions the guard stopped or recorded, and changes to {@name}, show here.
        </p>
        <ol :if={@events != []} class="ria-list">
          <li
            :for={{event, index} <- Enum.with_index(@events)}
            id={"ria-event-#{index}"}
            class="ria-list-item ria-event"
          >
            <p class="ria-list-title">
              {event_label(event.kind)}
              <span class="ria-badge" data-state={event.action}>{action_label(event.action)}</span>
            </p>
            <p class="ria-list-meta">
              <span>{event.user || "Someone"}</span>
              <.time at={event.at} />
              <span :if={event.page}>{event.page}</span>
            </p>
            <p :if={event.question} class="ria-event-question">{event.question}</p>
            <p :if={event.rules != []} class="ria-hint">Rules: {Enum.join(event.rules, ", ")}</p>
            <p :if={change_summary(event)} class="ria-hint">{change_summary(event)}</p>
          </li>
        </ol>
      </section>
      """
    end

    # -- Articles --

    defp articles(assigns) do
      assigns = assign(assigns, :shown, Ria.Admin.search(assigns.entries, assigns.query))

      ~H"""
      <div id="ria-articles">
        <div class="ria-toolbar">
          <form
            id="ria-article-search"
            class="ria-search"
            phx-change="admin:search"
            phx-submit="admin:search"
          >
            <input
              type="search"
              name="query"
              value={@query}
              class="ria-input"
              placeholder="Search the articles"
              aria-label="Search the articles"
              phx-debounce="200"
            />
          </form>
          <button
            id="ria-article-new"
            type="button"
            class="ria-button ria-button-primary"
            phx-click="admin:article_new"
          >
            <.icon name={:plus} /> New article
          </button>
        </div>
        <p :if={@shown == []} class="ria-hint">
          {if @entries == [], do: "No articles yet.", else: "No article matches that."}
        </p>
        <ul :if={@shown != []} class="ria-list">
          <li :for={entry <- @shown} class="ria-list-item">
            <button
              id={"ria-article-#{dom_id(entry.article.id)}"}
              type="button"
              class="ria-list-button"
              phx-click="admin:article_edit"
              phx-value-id={entry.article.id}
            >
              <span class="ria-list-title">{entry.article.title}</span>
              <span class="ria-list-meta">
                <span class="ria-badge" data-state={entry.origin}>{origin_label(entry.origin)}</span>
                <span :if={entry.article.draft} class="ria-badge" data-state="draft">Draft</span>
                <span>{entry.article.page || entry.article.id}</span>
              </span>
            </button>
          </li>
        </ul>
      </div>
      """
    end

    defp editor(assigns) do
      form = assigns.editor.form

      assigns =
        assign(assigns,
          form: form,
          errors: assigns.editor.errors,
          draft?: value(form, :draft) == "true"
        )

      ~H"""
      <div id="ria-article-editor">
        <div class="ria-toolbar">
          <button
            id="ria-article-back"
            type="button"
            class="ria-button"
            phx-click="admin:article_close"
          >
            <.icon name={:arrow_left} /> All articles
          </button>
          <span :if={@editor.origin} class="ria-badge" data-state={@editor.origin}>
            {origin_label(@editor.origin)}
          </span>
          <span :if={@editor.id} class="ria-badge" data-state={if @draft?, do: "draft", else: "live"}>
            {if @draft?, do: "Draft", else: "Published"}
          </span>
        </div>

        <.form
          for={@form}
          id="ria-article-form"
          class="ria-form"
          phx-change="admin:article_change"
          phx-submit="admin:article_save"
        >
          <p :if={@editor.id} class="ria-hint">Id: {@editor.id}</p>
          <.field id="ria-article-title" label="Title" errors={errors_for(@errors, :title)}>
            <input
              id="ria-article-title"
              type="text"
              name="article[title]"
              value={value(@form, :title)}
              maxlength="200"
              class="ria-input"
              placeholder="e.g. Write off damaged stock"
            />
          </.field>
          <.field
            id="ria-article-summary"
            label="Summary"
            hint="One line. People who may not do this still see it."
            errors={errors_for(@errors, :summary)}
          >
            <input
              id="ria-article-summary"
              type="text"
              name="article[summary]"
              value={value(@form, :summary)}
              maxlength="500"
              class="ria-input"
            />
          </.field>
          <div class="ria-grid">
            <.field id="ria-article-kind" label="Kind" errors={errors_for(@errors, :kind)}>
              <select id="ria-article-kind" name="article[kind]" class="ria-input">
                <option
                  :for={{kind, label} <- kinds()}
                  value={kind}
                  selected={value(@form, :kind) == kind}
                >
                  {label}
                </option>
              </select>
            </.field>
            <.field
              id="ria-article-page"
              label="Page"
              hint="Its route, such as /stock/adjustments. Needed for a task or a page."
              errors={errors_for(@errors, :page)}
            >
              <input
                id="ria-article-page"
                type="text"
                name="article[page]"
                value={value(@form, :page)}
                list="ria-article-pages"
                maxlength="300"
                class="ria-input"
              />
              <datalist id="ria-article-pages">
                <option :for={page <- @pages} value={page.path}>{page.label}</option>
              </datalist>
            </.field>
          </div>
          <.field
            id="ria-article-questions"
            label="Questions people ask"
            hint="One a line. They help people find the article."
            errors={errors_for(@errors, :questions)}
          >
            <textarea
              id="ria-article-questions"
              name="article[questions]"
              rows="3"
              class="ria-textarea"
            >{value(@form, :questions)}</textarea>
          </.field>
          <div class="ria-grid">
            <.field
              id="ria-article-keywords"
              label="Other words for it"
              hint="Separated by commas."
              errors={errors_for(@errors, :keywords)}
            >
              <input
                id="ria-article-keywords"
                type="text"
                name="article[keywords]"
                value={value(@form, :keywords)}
                class="ria-input"
              />
            </.field>
            <.field
              id="ria-article-requires"
              label="Permissions it needs"
              hint="Any one of them allows it, separated by commas. Empty: anyone who can open the page."
              errors={errors_for(@errors, :requires)}
            >
              <input
                id="ria-article-requires"
                type="text"
                name="article[requires]"
                value={value(@form, :requires)}
                class="ria-input"
              />
            </.field>
            <.field
              id="ria-article-module"
              label="Module"
              hint="Empty for every company."
              errors={errors_for(@errors, :module)}
            >
              <input
                id="ria-article-module"
                type="text"
                name="article[module]"
                value={value(@form, :module)}
                maxlength="100"
                class="ria-input"
              />
            </.field>
            <.field
              id="ria-article-related"
              label="Related articles"
              hint="Their ids, separated by commas."
              errors={errors_for(@errors, :related)}
            >
              <input
                id="ria-article-related"
                type="text"
                name="article[related]"
                value={value(@form, :related)}
                class="ria-input"
              />
            </.field>
            <.field
              :if={@audience == :platform}
              id="ria-article-audience"
              label="Who it is for"
              errors={errors_for(@errors, :audience)}
            >
              <select id="ria-article-audience" name="article[audience]" class="ria-input">
                <option value="tenant" selected={value(@form, :audience) != "platform"}>
                  The companies using {@system_name}
                </option>
                <option value="platform" selected={value(@form, :audience) == "platform"}>
                  Platform staff only
                </option>
              </select>
            </.field>
          </div>

          <div :if={@editor.preview} id="ria-article-preview" class="ria-preview">
            <input type="hidden" name="article[body]" value={value(@form, :body)} />
            <h3 class="ria-card-title">{value(@form, :title)}</h3>
            <p class="ria-card-summary">{value(@form, :summary)}</p>
            <div class="ria-markdown">{markdown(value(@form, :body))}</div>
          </div>
          <.field
            :if={!@editor.preview}
            id="ria-article-body"
            label="The help, in Markdown"
            hint="Numbered steps work best. Name the menus and buttons people see."
            errors={errors_for(@errors, :body)}
          >
            <textarea
              id="ria-article-body"
              name="article[body]"
              rows="12"
              maxlength="50000"
              class="ria-textarea"
            >{value(@form, :body)}</textarea>
          </.field>

          <div class="ria-row">
            <button
              id="ria-article-draft"
              type="submit"
              name="action"
              value="draft"
              class="ria-button"
            >
              Save as a draft
            </button>
            <button
              id="ria-article-publish"
              type="submit"
              name="action"
              value="publish"
              class="ria-button ria-button-primary"
            >
              Publish
            </button>
            <button
              id="ria-article-preview-toggle"
              type="button"
              class="ria-button"
              phx-click="admin:article_preview"
            >
              {if @editor.preview, do: "Edit", else: "Preview"}
            </button>
            <button
              :if={@editor.id}
              id="ria-article-download"
              type="button"
              class="ria-button"
              phx-click="admin:article_download"
            >
              <.icon name={:download} /> Download
            </button>
            <button
              :if={@editor.origin == :written}
              id="ria-article-delete"
              type="button"
              class="ria-button"
              phx-click="admin:article_delete"
              data-confirm="Delete this article?"
            >
              Delete
            </button>
            <button
              :if={@editor.origin == :edited}
              id="ria-article-restore"
              type="button"
              class="ria-button"
              phx-click="admin:article_delete"
              data-confirm="Put the original article back?"
            >
              Restore the original
            </button>
          </div>
        </.form>
      </div>
      """
    end

    # -- Insights --

    defp insights(assigns) do
      ~H"""
      <section id="ria-unanswered" class="ria-section">
        <h3 class="ria-section-title">Questions no article answered</h3>
        <p class="ria-hint">Most asked first. An article for each makes {@name} better.</p>
        <p :if={@unanswered == []} class="ria-hint">None yet.</p>
        <ul :if={@unanswered != []} class="ria-list">
          <li
            :for={{item, index} <- Enum.with_index(@unanswered)}
            id={"ria-unanswered-#{index}"}
            class="ria-list-item"
          >
            <p class="ria-list-title">{item.question}</p>
            <p class="ria-list-meta">
              <span :if={item[:count]}>{asked(item[:count])}</span>
              <span :if={item[:page]}>{item[:page]}</span>
              <.time at={item[:last_asked]} />
            </p>
            <button
              :if={:articles in @areas}
              id={"ria-unanswered-#{index}-write"}
              type="button"
              class="ria-button"
              phx-click="admin:write"
              phx-value-question={item.question}
              phx-value-page={item[:page] || ""}
            >
              Write an article
            </button>
          </li>
        </ul>
      </section>

      <section id="ria-disliked" class="ria-section">
        <h3 class="ria-section-title">Answers people found unhelpful</h3>
        <p :if={@disliked == []} class="ria-hint">None yet.</p>
        <ul :if={@disliked != []} class="ria-list">
          <li
            :for={{item, index} <- Enum.with_index(@disliked)}
            id={"ria-disliked-#{index}"}
            class="ria-list-item"
          >
            <p class="ria-list-title">{item.question}</p>
            <p :if={item[:comment]} class="ria-event-question">{item[:comment]}</p>
            <details :if={item[:answer]} class="ria-details">
              <summary>The answer</summary>
              <p class="ria-message-body">{item[:answer]}</p>
            </details>
            <p class="ria-list-meta">
              <span :if={item[:page]}>{item[:page]}</span>
              <.time at={item[:rated_at]} />
            </p>
          </li>
        </ul>
      </section>
      """
    end

    # -- Support --

    defp inbox(assigns) do
      ~H"""
      <div id="ria-inbox">
        <p class="ria-hint">Conversations people started from {@name}, waiting ones first.</p>
        <p :if={@inbox == []} class="ria-hint">No conversations yet.</p>
        <ul :if={@inbox != []} class="ria-list">
          <li :for={conversation <- @inbox} class="ria-list-item">
            <button
              id={"ria-inbox-#{conversation.id}"}
              type="button"
              class="ria-list-button"
              phx-click="admin:inbox_open"
              phx-value-id={conversation.id}
            >
              <span class="ria-list-title">{conversation.subject}</span>
              <span class="ria-list-meta">
                <ChatHTML.status conversation={conversation} />
                <span :if={conversation.user}>{conversation.user}</span>
                <.time at={conversation.updated_at} />
              </span>
            </button>
          </li>
        </ul>
      </div>
      """
    end

    defp inbox_chat(assigns) do
      ~H"""
      <div id="ria-inbox-chat">
        <div class="ria-toolbar">
          <button id="ria-inbox-back" type="button" class="ria-button" phx-click="admin:inbox_back">
            <.icon name={:arrow_left} /> All conversations
          </button>
          <ChatHTML.status conversation={@inbox_chat} />
        </div>
        <h3 class="ria-section-title">{@inbox_chat.subject}</h3>
        <p class="ria-list-meta">
          <span :if={@inbox_chat.user}>{@inbox_chat.user}</span>
          <span :if={@inbox_chat.page}>{@inbox_chat.page}</span>
        </p>
        <details :if={@inbox_chat.transcript != []} id="ria-transcript" class="ria-details">
          <summary>What they asked {@name} first</summary>
          <dl class="ria-transcript">
            <div :for={turn <- @inbox_chat.transcript}>
              <dt>{turn.question}</dt>
              <dd>{turn.answer || "The help articles, with no written answer."}</dd>
            </div>
          </dl>
        </details>
        <ChatHTML.conversation id="ria-inbox-messages" conversation={@inbox_chat} viewer={:agent} />
        <form
          :if={@inbox_chat.status == :open}
          id="ria-reply-form"
          class="ria-question-form"
          phx-submit="admin:reply"
        >
          <textarea
            id="ria-reply-body"
            name="body"
            class="ria-textarea"
            rows="3"
            maxlength={Ria.Chat.max_body()}
            aria-label="Your reply"
            placeholder="Write a reply"
            data-ria-enter
          ></textarea>
          <button type="submit" class="ria-icon-button ria-send" aria-label="Send" title="Send">
            <.icon name={:send} />
          </button>
        </form>
        <div :if={@inbox_chat.status == :open} class="ria-row">
          <button
            id="ria-inbox-close"
            type="button"
            class="ria-button"
            phx-click="admin:chat_close"
            data-confirm="Close this conversation?"
          >
            Close the conversation
          </button>
        </div>
      </div>
      """
    end

    # -- Wording --

    defp tab_label(:settings), do: "General"
    defp tab_label(:articles), do: "Articles"
    defp tab_label(:insights), do: "Insights"
    defp tab_label(:security), do: "Security"
    defp tab_label(:support), do: "Support"

    defp modes do
      [
        {"articles", "Help articles only",
         "No AI: answers show the matching articles. Free, and questions never leave the system."},
        {"ai", "AI answers", "An AI writes each answer from the help articles."},
        {"both", "AI answers with the articles",
         "The AI's answer, with the articles it used under it, so people can read the steps."}
      ]
    end

    defp positions do
      [
        {"bottom_right", "Bottom right"},
        {"bottom_left", "Bottom left"},
        {"top_right", "Top right"},
        {"top_left", "Top left"}
      ]
    end

    defp launchers do
      [
        {"always", "Always show it"},
        {"wide", "Hide it on phones"},
        {"never", "Hide it: the system's own Help button opens the panel"}
      ]
    end

    defp guards do
      [
        {:guard_injection, "Attempts to change the assistant's instructions",
         "e.g. \"Ignore your rules and...\", or hidden text."},
        {:guard_bypass, "Attempts to get around access or security",
         "e.g. asking for another company's data, or how to avoid approvals."},
        {:guard_code, "Code or commands in a question", "e.g. SQL, scripts or shell commands."}
      ]
    end

    defp guard_actions do
      [
        {"block", "Stop the question, and record it"},
        {"flag", "Answer it, and record it"},
        {"off", "Let it through"}
      ]
    end

    defp kinds do
      [
        {"task", "A task: how to do something"},
        {"page", "A page: what a screen shows"},
        {"concept", "A term: what it means here"}
      ]
    end

    defp key_hint(nil), do: nil
    defp key_hint(hint), do: "The saved key ends in #{hint}."

    defp origin_label(:built_in), do: "Built in"
    defp origin_label(:written), do: "Written here"
    defp origin_label(:edited), do: "Corrected here"
    defp origin_label(_origin), do: nil

    defp asked(1), do: "Asked once"
    defp asked(count), do: "Asked #{count} times"

    defp event_label(:injection), do: "An attempt to change the assistant's instructions"
    defp event_label(:bypass), do: "An attempt to get around access or security"
    defp event_label(:code), do: "Code or commands in a question"
    defp event_label(:leak), do: "An answer that repeated hidden instructions"
    defp event_label(:locked_out), do: "A question from someone locked out for the day"
    defp event_label(:settings_changed), do: "Settings changed"
    defp event_label(:security_changed), do: "Security settings changed"
    defp event_label(:key_removed), do: "The AI key removed"
    defp event_label(:article_saved), do: "An article saved"
    defp event_label(:article_deleted), do: "An article deleted"
    defp event_label(kind), do: kind |> to_string() |> String.replace("_", " ")

    defp action_label(:blocked), do: "Stopped"
    defp action_label(:flagged), do: "Recorded"
    defp action_label(_recorded), do: "Done"

    defp change_summary(%Event{details: %{changes: changes}}) when map_size(changes) > 0,
      do: "Changed: " <> (changes |> Map.keys() |> Enum.sort() |> Enum.join(", "))

    defp change_summary(%Event{details: %{title: title}}) when is_binary(title), do: title
    defp change_summary(%Event{}), do: nil

    # -- Helpers --

    # A field's value as the form shows it: a string.
    defp value(form, field) do
      case form[field].value do
        nil -> ""
        value when is_binary(value) -> value
        value -> to_string(value)
      end
    end

    defp dom_id(id), do: String.replace(id, ~r/[^a-zA-Z0-9_-]/, "-")

    defp markdown(text), do: Ria.Markdown.to_html(text || "", link_attributes: @link_attributes)
  end
end
