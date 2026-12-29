# The HTTP API

`Ria.Plug` serves everything the help drawer does, as JSON: asking (whole
or streamed), ratings, the settings, help articles, insights, security and
conversations with a person. Use it for a frontend that isn't LiveView
(React, Vue, a mobile app) and for systems written in other languages (see
[Other languages](other-languages.md)).

- `priv/openapi.json` describes every request and response (OpenAPI 3.1).
  Generate a typed client from it, or read it in any OpenAPI viewer.
- `priv/static/ria-client.js` calls the API from a browser or Node, with no
  dependencies (`import { RiaClient } from "ria/client"`).

To see it at work, the sandbox's
[HTTP API page](https://ria-sandbox.onrender.com/integrate/api) asks R.I.A
through this API with `ria-client.js`, as a page that isn't LiveView would.

## Mounting it

`Ria.Plug` compiles when the host has `plug` (every Phoenix app has it).
Behind the host's own sign-in, the person's scope is already in an assign:

```elixir
# router.ex
scope "/" do
  pipe_through [:browser, :require_authenticated_user]
  forward "/ria/api", Ria.Plug, host: App.Ria.Host, pubsub: App.PubSub
end
```

| Option | What it does |
|---|---|
| `:host` (required) | The `Ria.Host` module. |
| `:scope` | The assign holding the person's scope (default `:current_scope`). |
| `:token` | The secret that checks signed tokens, as `{module, function, args}`, read on each request. |
| `:secret` | Signs the turns the API hands out. Default: the token secret, else the endpoint's `secret_key_base`. |
| `:origins` | Web origins whose pages may call it from a browser (CORS). Default: none, so only its own origin. |
| `:pubsub` | The host's `Phoenix.PubSub`, so messages written through the API reach open drawers at once. |
| `:max_body` | The largest request body in bytes (default 1 MB). |

## Who is asking

Either:

- **The host's session.** The scope is in `conn.assigns`, as for the drawer.
  Pages send their CSRF token as `x-csrf-token` (the browser pipeline checks
  it); `RiaClient` does this when given no token.
- **A signed token**, for a system that isn't Elixir:
  `Authorization: Bearer <token>`, a JSON Web Token signed with HS256 and a
  secret the two systems share (`Ria.Token`). Its claims become the scope
  `c:Ria.Host.principal/1` gets; `Ria.Principal.from_claims/1` reads the
  usual ones. A missing, wrong or expired token gets `401`.

Whatever a client sends, the server decides what the person may do, on
every request: anyone signed in may ask, rate and talk to support; the rest
needs the matching area in `Ria.Principal`'s `:manages`.

| Request | What it does | Who |
|---|---|---|
| `GET /` | Name, version, mode, placement, what the person may use | Anyone |
| `GET /suggestions?page=` | Questions to offer on a page | Anyone |
| `POST /ask` | Ask a question | Anyone |
| `POST /rate` | Thumbs up or down on an answer | Anyone |
| `GET`, `PUT /settings` | How Ria answers, and the AI connection | `:settings` |
| `POST /settings/test` | Test the AI connection | `:settings` |
| `DELETE /settings/key` | Remove the saved key | `:settings` |
| `GET`, `PUT /security` | What the guard does | `:security` |
| `GET /events` | What the guard stopped, and changes to Ria | `:security` |
| `GET`, `POST /articles` | List and write help articles | `:articles` |
| `GET`, `PUT`, `DELETE /articles/{id}` | Read, correct or delete one | `:articles` |
| `GET /insights` | Unanswered questions and disliked answers | `:insights` |
| `GET`, `POST /chats` | The person's conversations with support; start one | Anyone, when the chat is on |
| `GET /chats/{id}` | One conversation, with its messages | Its person, or support |
| `POST /chats/{id}/messages` | Write in it | Its person, or support |
| `POST /chats/{id}/close` | End it | Its person, or support |
| `GET /inbox` | Conversations waiting for support | `:support` |

A part the host doesn't keep (no `c:Ria.Host.put_settings/2`, say) answers
`501`. Saved keys are never sent back: the settings say only whether one is
saved and its last characters (`has_key`, `key_hint`).

## Asking

```http
POST /ria/api/ask
content-type: application/json

{"question": "How do I write off damaged stock?", "page": "/stock/adjustments"}
```

```json
{
  "conversation_id": "1b4e28ba-2fa1-4d3b-a3f5-ef19b5a7633b",
  "answer": {
    "mode": "ai",
    "text": "Open Stock > Adjustments, ...",
    "html": "<p>Open Stock &gt; Adjustments, ...</p>",
    "sources": ["stock.write-off"],
    "cards": [{"id": "stock.write-off", "title": "Write off damaged stock", "body_html": "...", "access": "ok"}],
    "turn_id": "42"
  },
  "turn": {"question": "...", "answer": "...", "sources": ["stock.write-off"], "signature": "..."}
}
```

Show `answer.html`: Ria has checked it, escaped all text and kept only
links to pages the person can open. A card's `access` is `ok`,
`switch_branch` (with the `branches` to switch to) or `denied`, which has a
title and summary but never steps.

### Conversations

The API keeps nothing between requests. To go on with a conversation, send
its `conversation_id` and the turns so far (`history`, up to 50) with the
next question. Each turn is signed: a turn that was changed, or comes from
another conversation, is refused (`422`, `history`), so nobody can put
words in Ria's mouth. When a conversation is full (`409`,
`conversation_full`), start a new one. `RiaClient`'s `conversation()` does
all of this.

### Streaming

With `Accept: text/event-stream` the answer streams as server-sent events:
`piece` events while the model writes, then one `answer` event (the whole
response, as above) or an `error` event.

```text
event: piece
data: {"text":"Open Stock > "}

event: piece
data: {"text":"Adjustments, then"}

event: answer
data: {"conversation_id":"...","answer":{...},"turn":{...}}
```

Show pieces as plain text (`textContent`, never `innerHTML`), then replace
them with the answer's `html`. Closing the connection stops the model.

## Errors

Every error has the same shape, its message written for the person:

```json
{"error": {"code": "invalid", "message": "Some fields need changing.", "fields": {"title": "can't be blank"}}}
```

| Status | Codes |
|---|---|
| 401 | `unauthenticated` |
| 403 | `forbidden` (not their area), `unavailable` (switched off) |
| 404 | `not_found` |
| 409 | `conversation_full`, `closed`, `built_in` (a built-in article is corrected, not deleted) |
| 413, 415 | The body is too large; a change that isn't JSON |
| 422 | `invalid` (with `fields`), `blank`, `too_long`, `history` |
| 501 | `unsupported`: the host doesn't keep that |
| 500 | `failed`: logged on the server, never detailed to the client |

## The JavaScript client

```js
import { RiaClient } from "ria/client";

// Behind the system's sign-in, on its own origin (sends the CSRF token):
const ria = new RiaClient({ url: "/ria/api" });

// Or with a token from the system's backend, fetched again when it runs out:
const ria = new RiaClient({
  url: "https://ria.example.com/ria/api",
  token: async () => (await fetch("/ria-token")).text(),
});

const talk = ria.conversation();
const { answer } = await talk.ask("How do I write off damaged stock?", {
  page: location.pathname,
  onPiece: (text) => { box.textContent += text; },
});
box.innerHTML = answer.html;
```

In a Phoenix host, esbuild finds `ria/client` in `deps/ria` (Phoenix sets
`NODE_PATH` to `deps`). Elsewhere, copy `priv/static/ria-client.js` into the
frontend: it is one file with no dependencies.

| Method | Request |
|---|---|
| `info()`, `suggestions(page)` | `GET /`, `GET /suggestions` |
| `conversation()` | A conversation: `ask(question, options)` and `reset()` |
| `ask(question, {page, conversationId, history, onPiece, signal})` | `POST /ask`, streamed when given `onPiece` |
| `rate(turnId, rating, comment)` | `POST /rate` |
| `settings()`, `saveSettings(params)`, `testConnection(params)`, `removeKey()` | `/settings` |
| `security()`, `saveSecurity(params)`, `events()` | `/security`, `/events` |
| `articles(search)`, `article(id)`, `writeArticle(params)`, `saveArticle(id, params)`, `deleteArticle(id)` | `/articles` |
| `insights()` | `GET /insights` |
| `chats()`, `openChat(body, {page, conversation})`, `chat(id)`, `write(id, body)`, `closeChat(id)`, `inbox()` | `/chats`, `/inbox` |
| `watchChat(id, onChange, {every})` | Polls a conversation until it closes; returns a function that stops it |

A refusal rejects with a `RiaError` carrying `status`, `code`, `fields` and a
message for the person.

## Security

- A request that changes something must be JSON (`415` otherwise), which a
  page on another site can't send without passing the CORS check.
- Only `:origins` may call the API from another site, and requests across
  origins carry a token, never cookies.
- Responses are `cache-control: no-store` and `x-content-type-options:
  nosniff`.
- Every question passes `Ria.Guard` first, as in the drawer.
