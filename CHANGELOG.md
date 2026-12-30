# Changelog

## 0.3.1 (2026-12-30)

R.I.A's sandbox is online at
[ria-sandbox.onrender.com](https://ria-sandbox.onrender.com): a
make-believe shop with R.I.A built in, to try it as each kind of person who
uses it or looks after it.

### Added

- **A link to the sandbox** in the drawer's About, at the top of the README,
  in the docs and among the package's links on Hex.

### Changed

- **A new look**: the drawer comes in pastel beige, with light and dark
  modes that follow the system (`prefers-color-scheme`) or the page's
  `data-theme="light"` / `"dark"` (or a `.dark` class). Every colour is
  still a `--ria-*` variable; `--ria-on-accent` is the text on the accent.
- **The floating button tucks against the edge** after 8 seconds unused, or
  at its small close button, and comes back at a tap. The question box
  grows as you type.

## 0.3.0 (2026-12-30)

The first version on Hex. R.I.A is looked after from its own drawer,
guards itself, hands over to a person, and works for systems in any
language.

### Added

- **Settings in the drawer** for the people who look after Ria, apart from
  the people who only ask (`Ria.Principal`'s `:manages`: settings,
  articles, insights, security, support). How it answers: help articles
  only, an AI only, or both (`Ria.Settings`'s `:mode`); the AI's provider,
  model and key (never shown again once saved), timeout, reasoning effort
  and daily limit per person; "Test connection" (`Ria.Model.check/1`).
- **AI providers** to pick from (`Ria.Provider`): OpenAI, Anthropic, Google
  Gemini, NVIDIA, Groq, Mistral, OpenRouter, DeepSeek, Ollama, or any
  other address that speaks the chat-completions format. A connector for
  Anthropic's Messages API (`Ria.Model.Anthropic`).
- **Help articles written in the drawer** (`Ria.Library`, `Ria.Admin`),
  with drafts and a preview. A written article with a built-in one's id
  corrects it without a release; removing it brings the original back.
- **Insights**: the questions no article answered, most asked first, and
  the answers people rated down.
- **Security** (`Ria.Guard`): prompt injection, attempts to get round the
  system's controls and attack code are blocked or flagged, as the
  security settings say; a person can be locked out after repeated
  attempts; personal data and secrets are taken out of questions; a reply
  that leaks the prompt is never shown; an AI address on a private network
  is refused unless the host allows it. Every block, flag and change to Ria
  is recorded (`Ria.Event`) for the Security tab, and handed to the host to
  alert whoever should know.
- **Conversations with a person** (`Ria.Chat`): people can leave Ria for
  the system's support team without leaving the help, with their recent
  questions carried over. Support answers from an inbox in the drawer, or
  from the host's own tool. Turned on or off in the settings, with a note
  shown above it.
- **Placement**: where the drawer's button floats (`:position`) and when it
  shows (`:launcher`: always, not on phones, or never, for a system with
  its own Help button).
- **About**, in the drawer: the version, and who made it.
- **An HTTP API** (`Ria.Plug`, with `plug`) doing everything the drawer
  does, as JSON, described by `priv/openapi.json` (OpenAPI 3.1); answers
  stream as server-sent events. Conversations are kept by the client, with
  each turn signed, so nobody can put words in Ria's mouth.
- **Signed tokens** (`Ria.Token`, HS256) so a system in any language can
  vouch for its signed-in person, and `Ria.Principal.from_claims/1`.
- **A JavaScript client** for the API (`priv/static/ria-client.js`,
  `import { RiaClient } from "ria/client"`), for browsers and Node, with no
  dependencies.
- **Storage helpers** (`Ria.Ecto`) for settings (the key kept apart, in an
  encrypted type of the host's), articles, events, conversations and
  messages, and `Ria.Ecto.Migration.change/2`'s `:for` to create their
  columns. `Ria.Ecto.Turn.unanswered/3` and `disliked/3` for insights.
- `Ria.rate/5`, which checks a rating before the host keeps it, and
  `Ria.Turn.new_conversation_id/0`.
- `local: true` in the options of a host's own model
  (`c:Ria.Host.model/1`) says it runs on the host's own servers, so the
  drawer doesn't warn that questions leave them.
- Guides: the HTTP API, and using Ria from other languages.
- Hex package metadata, and the MIT license.

### Changed

- `Ria.Host` has new optional callbacks for all of the above. A host that
  implements none of them works as before.
- The drawer's default `rate_turn/4` goes through `Ria.rate/5`.

### Fixed

- Search reads initials written with dots as one word: "What is R.I.A?"
  finds the articles about "RIA" instead of losing the name as three
  single letters. "C#", "F#" and "C++" are read as names too, not
  dropped as a single letter.

## 0.2.0 (2026-12-05)

### Added

- A help drawer for Phoenix hosts (`Ria.Phoenix`), with its own stylesheet
  and hook: suggested questions, streamed answers, source cards and
  ratings.
- Storage helpers for turns (`Ria.Ecto.Turn`, `Ria.Ecto.Migration`).

### Changed

- For anything a person may not do, Ria says only to ask their
  administrator, never what access, role or module is missing.
- A conversation left unused is let go, and the next question starts a
  fresh one.

## 0.1.1 (2026-12-05)

### Changed

- People see the assistant as "R.I.A" (`Ria.default_name/0`).

## 0.1.0 (2026-12-05)

The core: help articles (`Ria.Knowledge`, `Ria.Article`), search
(`Ria.Search`), the host behaviour (`Ria.Host`), the prompt and checks
(`Ria.ask/4`), model connectors for the chat-completions format (Ollama,
Groq) and a stub for tests, safe Markdown (`Ria.Markdown`) and suggested
questions (`Ria.suggest/4`).
