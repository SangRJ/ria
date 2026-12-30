# CLAUDE.md

R.I.A (Realtime Intelligent Assistant; `Ria` in code) is an in-app help
assistant packaged as an Elixir library, for any system. A host adds it as
a dependency and implements one behaviour. Read `README.md` first.

R.I.A stands on its own. Never name a particular host system in a file,
example, test, commit message or PR: examples use neutral names such as
"Acme ERP".

**This repo is public** (`SangRJ/ria` on GitHub) and R.I.A is on Hex:
people depend on its releases. Never push, tag or publish to Hex unless
asked.

## Working rules

- **The gate is `mix precommit`**: compile with `--warnings-as-errors`,
  `deps.unlock --unused`, `format --check-formatted`, `credo --strict`, then
  `test`. It must be green.
- Tests mirror `lib/` under `test/`. Every change ships with tests.
- Add a dependency only when code needs it.
- **The sandbox** (`../ria_sandbox`, live at https://ria-sandbox.onrender.com)
  is R.I.A's playground. The README, the `Ria` docs, the HTTP API guide, the
  drawer's About and the package's links point to it: if its address
  changes, change them all.

## Invariants

1. **Access is enforced by code, never by the model.** Steps for an action the
   user may not perform never go into a prompt; the prompt gets only its title
   and summary, marked NO ACCESS. What is missing (the access, the roles that
   have it, a module) reaches neither the model nor a screen: the user is told
   only to ask their administrator. Links in answers are kept only if the user
   can open the page.
2. **Answers come from the host's help articles.** No article, no steps: Ria
   says it has no guidance yet and records the gap.
3. **The core is model-neutral.** Provider details live only in
   `Ria.Model.*` connectors and `Ria.Provider`'s presets. Most providers use
   the chat-completions format (`Ria.Model.OpenAICompatible`); Claude uses
   Anthropic's own Messages API (`Ria.Model.Anthropic`).
4. **Tests never call a real model or network.** They use the stub connector
   and `Req.Test` stubs; a real HTTP call in a test is a failure.
5. **No database and no web types in the core.** Persistence, tenancy and
   the current user come from the host through the behaviour; the core never
   sees a `Plug.Conn` or a socket. Only the optional parts touch them:
   `Ria.Phoenix` (the drawer), `Ria.Plug` (the HTTP API) and `Ria.Ecto`
   (storage), each compiled only when the host has that library
   (`if Code.ensure_loaded?(...)`). Even `Ria.Ecto` never calls a Repo: the
   host runs its queries in its own tenancy.
6. **The assistant's name comes from the host's `Ria.Profile`**, defaulting to
   `Ria.default_name/0`, and is shown alone (not `Ria.full_name/0`). Don't
   hard-code it in prompts or UI text.

## Being a good dependency

Ria is consumed as a Mix dependency: `{:ria, "~> 0.x"}` from Hex,
`{:ria, github: "SangRJ/ria", tag: "v0.x.y"}` from a release's tag, or
`{:ria, path: "../ria"}` while it's tested locally. Systems in other
languages use it through `Ria.Plug` (`guides/other-languages.md`).

- **No application config.** No `config :ria, ...` and no
  `Application.get_env(:ria, ...)`: settings (model URL, key, limits) arrive
  through the host's behaviour module or function options, so two hosts, or
  two setups in one host, never fight over global config.
- **Keep the core free of Phoenix, Plug and Ecto.** They are optional
  dependencies, so a host without them gets the core alone. The drawer
  brings its own stylesheet (`priv/static/ria.css`, `ria-*` classes themed
  by `--ria-*` variables) and hook (`priv/static/ria.js`, `package.json`),
  so it needs no host CSS framework. `test/ria/phoenix_test.exs` checks
  every class the markup uses is styled, and `package.json`'s version
  matches `mix.exs`.
- **The HTTP API is described and has a client.** `priv/openapi.json` is
  kept by hand beside `Ria.Plug`; `test/ria/plug_test.exs` checks it
  documents exactly the routes the plug has, at the library's version.
  `priv/static/ria-client.js` (exported as `ria/client`) has its own tests in
  `test/js`, which `mix test` runs when Node.js is installed.
- **A storage migration version never changes once released**
  (`Ria.Ecto.Migration`); a change is a new version.
- **Few runtime dependencies**, and only ones Phoenix hosts already carry
  (Req, Jason). Dev and test tools stay `only: [:dev, :test]`.
- **Support the hosts' Elixir version** (`~> 1.19`).
- **A release** bumps the version in `mix.exs`, `package.json` and
  `priv/openapi.json` (the tests check they agree) and adds its entry to
  `CHANGELOG.md`; `mix hex.build` checks the package without publishing.
  It is tagged `vX.Y.Z` and pushed before `mix hex.publish`, so the docs'
  source links find the tag.
