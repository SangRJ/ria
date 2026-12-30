# R.I.A

**Try it:** [the sandbox](https://ria-sandbox.onrender.com) is a
make-believe shop with R.I.A built in. Be a cashier, a company's
administrator or the developer adding it to a system: ask it how to do
things, write its help articles and change its settings. If nobody has used
it for a while, its first page takes about a minute to load.

R.I.A (Realtime Intelligent Assistant) is an in-app help assistant; in code
it is `Ria`. A system plugs it in, and its users can ask
how to do things in that system: "How do I write off damaged stock?", "Where
is the trial balance?", "Why can't I approve this count?".

Its purpose is to replace the user manual: someone stuck in a system asks,
and gets the steps for what they are trying to do, on the page they are on,
instead of reading pages of a manual or waiting for a trainer.

Ria:

- answers questions about the host system only, and declines everything else;
- answers from the host's reviewed help articles, not from the model's memory;
- tailors every answer to the user's roles, branches and licensed modules, and
  never gives steps for something their access doesn't allow (it tells them
  to ask their administrator instead);
- works with no AI at all (the articles answer), or with an AI the people
  who look after it choose, with their own provider and key;
- guards itself: attempts to inject instructions or get round the system's
  controls are blocked or flagged to the people who look after security;
- hands over to a person, so it can replace a system's chat widget.

It works with any system: Elixir hosts use it as a library, and systems in
other languages through its HTTP API.

```elixir
{:ria, "~> 0.3"}
```

R.I.A is on [Hex](https://hex.pm/packages/ria), with its documentation on
[HexDocs](https://hexdocs.pm/ria). `CHANGELOG.md` lists what each version
changed.

## How a system plugs in

A host implements `Ria.Host`, one behaviour that tells Ria, on every
question, who the user is, what they may do, which pages they can open, which
model to use, and where to keep the conversation:

```elixir
defmodule App.Ria.Host do
  @behaviour Ria.Host

  @impl true
  def profile do
    {:ok, profile} =
      Ria.Profile.new(
        system_name: "Acme ERP",
        description: "An ERP for small businesses: accounting, inventory and more.",
        out_of_scope: ["General tax or legal advice", "Other software"],
        support: "Ask your company's Acme ERP administrator."
      )

    profile
  end

  @impl true
  def knowledge, do: App.Ria.Knowledge

  # principal/1, access/2, pages/1 and store_turn/2, then the optional parts
end
```

Six callbacks are required; the rest are optional, and Ria does without
what a host leaves out (`Ria.Host` lists them): the host's own model, kept
settings, articles written in the drawer, insights, security events, and
conversations with a person.

Then, for each question:

```elixir
{:ok, %Ria.Answer{} = answer} =
  Ria.ask(App.Ria.Host, scope, "How do I write off damaged stock?",
    page: "/inventory/adjustments",
    history: earlier_turns,
    on_delta: fn piece -> send(drawer, {:piece, piece}) end
  )
```

What happens to a question:

1. **The guard** (`Ria.Guard`) reads it first: injection, attempts to get
   round the system's controls and attack code are blocked or flagged, as
   the security settings say, and personal data is taken out before it
   reaches the AI or storage.
2. **Search** (`Ria.Search`) ranks the help articles: BM25, with questions
   and keywords weighing most. A question with no link to the system is
   declined here, without a model call.
3. **Access** (`c:Ria.Host.access/2`) is asked for each article. The prompt
   gets the steps of up to two articles the user may act on; for anything
   else, only its title and summary, marked NO ACCESS.
4. **One model call** (`Ria.Model`) writes a short answer that ends with a
   `Sources:` line.
5. **Checks** (`Ria.Policy`) keep only sources that were in the prompt and
   links to pages the user can open. The answer carries the articles as
   cards (`Ria.Card`), so the user reads the reviewed steps word for word;
   a card never carries steps the user may not follow.
6. **No model, a used-up quota, a timeout or the user's daily limit:** the
   answer is the best matching articles instead (articles-only mode), so
   help keeps working at no cost.

To show it, the host renders the answer's text and each card's steps with
`Ria.Markdown.to_html/2`: Markdown's formatting only, all text escaped, and
links only to the host's own pages. `Ria.suggest/4` gives the questions to
offer before the user asks anything: from the articles about the page they
are on that they may act on. A Phoenix host can use Ria's drawer instead.

The assistant's name defaults to "R.I.A" (`Ria.default_name/0`), shown on
its own; a host can set another in its profile. For anything a user may not
do, Ria says only to ask their administrator (the profile's `:support`):
never which access, role or module is missing.

## Looking after Ria

The people who look after Ria do it from the drawer itself (or the HTTP
API), apart from the people who only ask. `Ria.Principal`'s `:manages`
says which parts each person looks after, and Ria checks it on every
action (`Ria.Admin`):

| Part | What they do |
|---|---|
| `:settings` | How it answers: help articles only, an AI only, or the AI with the articles under it. The AI's provider (OpenAI, Anthropic, Google Gemini, NVIDIA, Groq, Mistral, OpenRouter, DeepSeek, Ollama or any chat-completions address), model and key, tested before saving; a timeout and a daily limit per person. Where the drawer's button sits and whether it shows. Whether people may talk to a person. |
| `:articles` | Write help articles, or correct a built-in one without a release; drafts and a preview. |
| `:insights` | The questions no article answered, most asked first, and the answers people rated down. |
| `:security` | What the guard blocks or flags, a lockout after repeated attempts, the longest question, whether personal data is taken out; and the record of everything blocked, flagged or changed. |
| `:support` | Answer the conversations people start with a person. |

A saved key is never shown again, and never leaves for another address.
Whatever the settings, the articles answer when the AI can't. A company's
settings, articles and conversations are the host's to keep, in its own
tenancy; `Ria.Ecto` has the storage for a host with Ecto.

The drawer's About says which version is running, and who made it.

## For a Phoenix host: the drawer and storage

Two optional parts, compiled only when the host has the library they need,
so a host without Phoenix or Ecto gets the core alone.

**The help drawer** (`Ria.Phoenix`, with `phoenix_live_view`): a right-hand
panel, the whole screen on a phone, that suggests questions for the page
showing, streams answers in, shows the source cards, keeps the conversation
across pages and asks for a thumbs up or down. The host writes its drawer:

```elixir
defmodule AppWeb.Ria.DrawerLive do
  use Ria.Phoenix.Drawer, host: AppWeb.Ria.Host, router: AppWeb.Router

  on_mount {AppWeb.UserAuth, :mount_current_scope}

  @impl Ria.Phoenix.Drawer
  def enabled?(scope), do: App.Ria.enabled?(scope)

  @impl Ria.Phoenix.Drawer
  def rate_turn(scope, turn_id, rating, comment),
    do: App.Ria.rate_turn(scope, turn_id, rating, comment)
end
```

and wires it up (`Ria.Phoenix` has the details):

```heex
<%!-- root layout --%>
<Ria.Phoenix.drawer :if={App.Ria.enabled?(@current_scope)} conn={@conn} module={AppWeb.Ria.DrawerLive} />

<%!-- the Help button --%>
<button aria-controls="ria-panel" phx-click={Ria.Phoenix.open_drawer()}>Help</button>
```

```js
import { RiaDrawer } from "ria";
const liveSocket = new LiveSocket("/live", Socket, { hooks: { RiaDrawer } });
```

```css
@import "../../deps/ria/priv/static/ria.css";

/* Ships with pastel beige light and dark modes (following prefers-color-scheme
   or [data-theme] / .dark). Override any --ria-* variable to match your host: */
:root {
  --ria-accent: var(--color-primary-600);
  --ria-on-accent: #ffffff;
}
```

The drawer brings its own markup and stylesheet (`ria-*` classes, themed
through the `--ria-*` variables listed at the top of `ria.css`), so it needs
no CSS framework and no icon set. Its wording is English for now.

**Storage** (`Ria.Ecto`, with `ecto` and `ecto_sql`): the columns,
changesets and queries for keeping turns, settings, articles, events and
conversations. The host owns the tables and the Repo, so its own tenancy (a
company column, row-level security) applies. For turns:

```elixir
# The migration: the host's key and owner columns, then Ria's.
create table(:ria_chat_turns, primary_key: false) do
  add :id, :binary_id, primary_key: true
  add :tenant_id, references(:tenants, type: :binary_id), null: false
  add :user_id, references(:users, type: :binary_id), null: false
  timestamps(type: :utc_datetime_usec)
end

Ria.Ecto.Migration.change(:ria_chat_turns, version: 1)

# The schema: `turn_fields()` inside its `schema` block.
# store_turn/2: Ria.Ecto.Turn.changeset(%ChatTurn{tenant_id: ..., user_id: ...}, turn)
# within_limits?/1: Ria.Ecto.Turn.model_answers_since(ChatTurn, a_day_ago), narrowed to the person
# Ratings: Ria.Ecto.Turn.rating_changeset(row, rating, comment)
# Retention: Ria.Ecto.Turn.older_than(ChatTurn, cutoff)
```

The other kinds work the same way:
`Ria.Ecto.Migration.change(:ria_settings, version: 1, for: :settings)`, with
`Ria.Ecto.Settings`, `Ria.Ecto.Article`, `Ria.Ecto.Event` and
`Ria.Ecto.Chat` for their schemas. The settings' key goes in a column of
the host's own encrypted type (a Cloak vault's, say). A migration version
never changes once released; a new one adds only what changed
(`Ria.Ecto.Migration`).

## Other frontends and languages

`Ria.Plug` serves everything the drawer does as JSON, for a frontend that
isn't LiveView and for systems written in other languages:

```elixir
forward "/ria/api", Ria.Plug, host: App.Ria.Host
```

- `priv/openapi.json` describes every request (OpenAPI 3.1).
- `priv/static/ria-client.js` calls it from a browser or Node
  (`import { RiaClient } from "ria/client"`).
- A system in Python, JavaScript, PHP, Ruby, Go, C# or Java runs Ria as a
  small service and signs a token for each signed-in person (`Ria.Token`).

The guides have the details: `guides/http-api.md` and
`guides/other-languages.md`.

## Help articles

A host keeps its help in Markdown files, one per task, page or concept, and
compiles them into a module:

```elixir
defmodule App.Ria.Knowledge do
  use Ria.Knowledge, from: "priv/ria/articles"
end
```

Each file has an Elixir map as its header (plain values only; it is never run
as code), a line holding only `---`, then the body. `Ria.Article` documents
every field. A broken article, a repeated id or a missing `related` id stops
compilation and names the file. In the host's tests, `Ria.Knowledge.check/2`
catches permissions, modules and routes the system doesn't have, and
`Ria.Knowledge.uncovered/2` lists pages with no article.

Articles written in the drawer join these (`Ria.Library`). One with a
built-in article's id replaces it until it is removed.

## Commands

```
mix deps.get
mix test
mix precommit   # compile --warnings-as-errors, deps.unlock --unused, format check, credo --strict, test
mix docs        # the documentation, in doc/
```

`mix test` also runs the browser client's tests (`test/js`) when Node.js is
installed: `node --test test/js/*.test.mjs` runs them alone.

## Testing for free

Nothing in testing costs money:

| Stage | Model |
|---|---|
| Automated tests | A stub; tests never call a real model |
| Dev testing | A local model through Ollama |
| Quality runs | Ollama, plus Groq's free tier in small batches |
| Pilot | Groq's free tier |

### Local model (Ollama)

1. Install Ollama: `winget install --id Ollama.Ollama -e`
2. Pull the dev model: `ollama pull qwen3.5:4b`
3. Build Ria's dev model, which sets the context length (Ollama's default is
   small and cuts long prompts off silently):
   `ollama create ria-dev -f priv/ollama/Modelfile`
4. Check it answers: `ollama run ria-dev "Reply with one short sentence."`

Ollama serves on `http://localhost:11434`; Ria talks to it through its
OpenAI-compatible API (`/v1/chat/completions`), the same one Groq offers.

**Turn thinking off.** qwen3.5 thinks before it answers unless told not to,
and on a CPU that turns a short answer into minutes. Send
`"reasoning_effort": "none"` with each request: it switches thinking off on
the OpenAI-compatible API. Ollama's own `"think": false` field is ignored
there.

Speeds measured with ria-dev on a laptop CPU:

| Run | Time | Where it went |
|---|---|---|
| A 180-token prompt with one short article, thinking off, model not loaded | 31 s | 13 s loading the model, 7 s reading the prompt, 8 s writing 58 tokens |
| The same prompt, thinking on | 381 s | 2,464 tokens written, most of them thinking |
| A one-line question, `reasoning_effort: "none"` | 9 s | 27 tokens written |

The model reads about 25 tokens a second and writes about 7. A full prompt
(rules, user context, two articles, recent turns) is a few thousand tokens,
so expect one to three minutes per answer locally. That is fine for checking the flow now and then,
not for daily development or real users: build and test with the stub
connector, and keep Ollama for spot checks and quality runs.

With thinking off the small model also slips: in one run it invented a
reason that isn't in the article and wrote `Sources: 1` instead of the
article's id. The quality runs measure this; the source cards, which show an
article's own steps, don't depend on it.
