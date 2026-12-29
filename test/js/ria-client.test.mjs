// The browser client of R.I.A's HTTP API (priv/static/ria-client.js), on a fake fetch: no
// network. Run with `node --test test/js/*.test.mjs`; test/ria/plug_test.exs runs it with the
// Elixir suite when Node is installed.
import { test } from "node:test";
import assert from "node:assert/strict";

import { RiaClient, RiaError } from "../../priv/static/ria-client.js";

// A fetch answering with `respond(call)`, keeping every call.
function fake(respond) {
  const calls = [];

  const fetch = async (url, init) => {
    const call = { url, ...init, body: init.body === undefined ? undefined : JSON.parse(init.body) };
    calls.push(call);
    return respond(call, calls.length);
  };

  return { fetch, calls };
}

const json = (status, data) =>
  new Response(data === undefined ? null : JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json" },
  });

const stream = (...events) =>
  new Response(events.map(([name, data]) => `event: ${name}\ndata: ${JSON.stringify(data)}\n\n`).join(""), {
    status: 200,
    headers: { "content-type": "text/event-stream" },
  });

const answer = { mode: "ai", text: "Open Stock.", html: "<p>Open Stock.</p>", sources: [], cards: [] };

test("asks as JSON, with the token, and never sends cookies across", async () => {
  const { fetch, calls } = fake(() => json(200, { answer, conversation_id: "c-1", turn: { signature: "s" } }));
  const ria = new RiaClient({ url: "https://ria.example.com/ria/api/", token: "t-1", fetch });

  const result = await ria.ask("How do I count stock?", { page: "/stock" });

  assert.equal(result.answer.text, "Open Stock.");
  assert.equal(calls[0].url, "https://ria.example.com/ria/api/ask");
  assert.equal(calls[0].method, "POST");
  assert.equal(calls[0].headers.authorization, "Bearer t-1");
  assert.equal(calls[0].headers["content-type"], "application/json");
  assert.equal(calls[0].credentials, "omit");
  assert.deepEqual(calls[0].body, { question: "How do I count stock?", page: "/stock", history: [] });
});

test("streams the answer in pieces, then resolves to the checked one", async () => {
  const { fetch, calls } = fake(() =>
    stream(["piece", { text: "Open " }], ["piece", { text: "Stock." }], ["answer", { answer, conversation_id: "c-1", turn: {} }]),
  );
  const ria = new RiaClient({ token: "t", fetch });
  const pieces = [];

  const result = await ria.ask("Count?", { onPiece: (text) => pieces.push(text) });

  assert.deepEqual(pieces, ["Open ", "Stock."]);
  assert.equal(result.answer.html, "<p>Open Stock.</p>");
  assert.equal(calls[0].headers.accept, "text/event-stream");
});

test("a conversation sends its id and signed turns back with each question", async () => {
  let n = 0;
  const { fetch, calls } = fake(() => {
    n += 1;
    return json(200, { answer, conversation_id: "c-1", turn: { question: `q${n}`, signature: `s${n}` } });
  });
  const talk = new RiaClient({ token: "t", fetch }).conversation();

  await talk.ask("q1");
  await talk.ask("q2");

  assert.equal(calls[0].body.conversation_id, undefined);
  assert.equal(calls[1].body.conversation_id, "c-1");
  assert.deepEqual(calls[1].body.history, [{ question: "q1", signature: "s1" }]);
  assert.equal(talk.history.length, 2);

  talk.reset();
  assert.equal(talk.id, null);
  assert.deepEqual(talk.history, []);
});

test("a refusal rejects with the API's words, code and fields", async () => {
  const { fetch } = fake(() =>
    json(422, { error: { code: "invalid", message: "Some fields need changing.", fields: { model: "is needed" } } }),
  );
  const ria = new RiaClient({ token: "t", fetch });

  await assert.rejects(ria.saveSettings({ mode: "ai" }), (error) => {
    assert.ok(error instanceof RiaError);
    assert.equal(error.status, 422);
    assert.equal(error.code, "invalid");
    assert.equal(error.message, "Some fields need changing.");
    assert.deepEqual(error.fields, { model: "is needed" });
    return true;
  });
});

test("an error while streaming, or an answer cut off, rejects", async () => {
  const refused = new RiaClient({
    token: "t",
    fetch: fake(() => stream(["error", { error: { code: "blank", message: "Write something first." } }])).fetch,
  });

  await assert.rejects(refused.ask(" ", { onPiece: () => {} }), { code: "blank" });

  const cut = new RiaClient({ token: "t", fetch: fake(() => stream(["piece", { text: "Open" }])).fetch });
  await assert.rejects(cut.ask("Count?", { onPiece: () => {} }), { code: "interrupted" });
});

test("a token that ran out is asked for again, once", async () => {
  const asked = [];
  const { fetch, calls } = fake((call) =>
    call.headers.authorization === "Bearer fresh" ? json(200, { questions: ["Q?"] }) : json(401, { error: { code: "unauthenticated" } }),
  );
  const token = async ({ refresh }) => {
    asked.push(refresh);
    return refresh ? "fresh" : "stale";
  };

  const questions = await new RiaClient({ token, fetch }).suggestions("/stock");

  assert.deepEqual(questions, ["Q?"]);
  assert.deepEqual(asked, [false, true]);
  assert.equal(calls[1].url, "/ria/api/suggestions?page=%2Fstock");

  const never = new RiaClient({ token: async () => "stale", fetch: fake(() => json(401, { error: {} })).fetch });
  await assert.rejects(never.info(), { status: 401 });
});

test("a token is kept for the requests that follow, and fetched again when refused", async () => {
  let tokens = 0;
  let valid = "t-1";
  const { fetch, calls } = fake((call) =>
    call.headers.authorization === "Bearer " + valid ? json(200, { questions: [] }) : json(401, { error: {} }),
  );
  const ria = new RiaClient({ token: async () => "t-" + ++tokens, fetch });

  await Promise.all([ria.suggestions("/a"), ria.suggestions("/b"), ria.info()]);
  assert.equal(tokens, 1);

  valid = "t-2";
  await ria.suggestions("/c");
  await ria.suggestions("/d");

  assert.equal(tokens, 2);
  assert.deepEqual(
    calls.slice(3).map((call) => call.headers.authorization),
    ["Bearer t-1", "Bearer t-2", "Bearer t-2"],
  );
});

test("a token that couldn't be fetched is asked for again on the next request", async () => {
  let attempts = 0;
  const token = async () => {
    attempts += 1;
    if (attempts === 1) throw new Error("offline");
    return "t";
  };
  const ria = new RiaClient({ token, fetch: fake(() => json(200, { questions: ["Q?"] })).fetch });

  await assert.rejects(ria.suggestions("/stock"), /offline/);
  assert.deepEqual(await ria.suggestions("/stock"), ["Q?"]);
  assert.equal(attempts, 2);
});

test("signed in to the page instead, sends its cookies and its CSRF token", async () => {
  const { fetch, calls } = fake(() => json(204));
  const ria = new RiaClient({ csrfToken: "csrf-1", fetch });

  assert.equal(await ria.rate("turn-7", -1, "Wrong page"), null);
  assert.equal(calls[0].credentials, "same-origin");
  assert.equal(calls[0].headers["x-csrf-token"], "csrf-1");
  assert.equal(calls[0].headers.authorization, undefined);
  assert.deepEqual(calls[0].body, { turn_id: "turn-7", rating: -1, comment: "Wrong page" });

  await ria.info();
  assert.equal(calls[1].headers["x-csrf-token"], undefined);
  assert.equal(calls[1].body, undefined);
});

test("articles, conversations and the inbox go where the API serves them", async () => {
  const { fetch, calls } = fake(() => json(200, { articles: [], chats: [] }));
  const ria = new RiaClient({ token: "t", fetch });

  await ria.articles("write off");
  await ria.article("custom.returns/2");
  await ria.deleteArticle("custom.returns");
  await ria.write("chat-1", "Hello");
  await ria.closeChat("chat-1");
  await ria.inbox();

  assert.deepEqual(
    calls.map((call) => `${call.method} ${call.url}`),
    [
      "GET /ria/api/articles?query=write+off",
      "GET /ria/api/articles/custom.returns%2F2",
      "DELETE /ria/api/articles/custom.returns",
      "POST /ria/api/chats/chat-1/messages",
      "POST /ria/api/chats/chat-1/close",
      "GET /ria/api/inbox",
    ],
  );
});

test("watching a conversation calls back on each change, until it ends", async () => {
  const states = [
    { id: "chat-1", status: "open", messages: [1] },
    { id: "chat-1", status: "open", messages: [1] },
    { id: "chat-1", status: "open", messages: [1, 2] },
    { id: "chat-1", status: "closed", messages: [1, 2] },
  ];
  const { fetch, calls } = fake((_call, n) => json(200, states[Math.min(n, states.length) - 1]));
  const seen = [];

  await new Promise((done) => {
    new RiaClient({ token: "t", fetch }).watchChat(
      "chat-1",
      (chat) => {
        seen.push(chat.messages.length);
        if (chat.status === "closed") setTimeout(done, 20);
      },
      { every: 1 },
    );
  });

  assert.deepEqual(seen, [1, 2, 2]);
  assert.equal(calls.length, 4);
});
