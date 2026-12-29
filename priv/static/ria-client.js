// R.I.A's HTTP API (Ria.Plug) from a browser, or from Node: for a page that isn't LiveView,
// and for a system written in another language. No dependencies.
//
//   import { RiaClient } from "ria/client";
//
//   // Behind the system's own sign-in, on its own origin (sends the page's CSRF token):
//   const ria = new RiaClient({ url: "/ria/api" });
//
//   // Or with a token the system's backend signs for the person (Ria.Token):
//   const ria = new RiaClient({
//     url: "https://ria.example.com/ria/api",
//     token: async () => (await fetch("/my/ria-token")).text(),
//   });
//
//   const talk = ria.conversation();
//   const { answer } = await talk.ask("How do I write off stock?", {
//     page: location.pathname,
//     onPiece: (text) => { box.textContent += text; }, // plain text, as it is written
//   });
//   box.innerHTML = answer.html; // the checked answer replaces the pieces
//
// Every method returns a promise; a refusal rejects with a RiaError, whose message is in words
// for the person.

export class RiaError extends Error {
  constructor(status, error = {}) {
    super(error.message || "Something went wrong. Please try again.");
    this.name = "RiaError";
    this.status = status;
    this.code = error.code || "failed";
    this.fields = error.fields || {};
  }
}

export class RiaClient {
  // url: where the host mounted Ria.Plug.
  // token: a string, or a function giving one (or a promise of one). A function's token is kept
  //   for the requests that follow; when one is refused as signed out, the function is asked
  //   again, once, with { refresh: true }, so it can fetch a fresh one.
  // csrfToken: sent as x-csrf-token; by default the page's <meta name="csrf-token">, when there
  //   is no token.
  // fetch: the fetch to use (default: the global one).
  constructor({ url = "/ria/api", token = null, csrfToken, fetch: fetchFn } = {}) {
    this.url = url.replace(/\/+$/, "");
    this.token = token;
    this.csrfToken = csrfToken === undefined ? pageCsrfToken() : csrfToken;
    this.fetch = fetchFn || globalThis.fetch.bind(globalThis);
  }

  // -- Asking --

  info() {
    return this.request("GET", "/");
  }

  suggestions(page) {
    return this.request("GET", "/suggestions" + query({ page })).then((r) => r.questions);
  }

  // A conversation keeps its id and its signed turns, and sends them with each question.
  conversation() {
    return new Conversation(this);
  }

  // One question. onPiece streams the answer as plain text; signal (an AbortSignal) stops it,
  // and the model with it. Resolves to { answer, conversation_id, turn }.
  async ask(question, { page, conversationId, history = [], onPiece, signal } = {}) {
    const body = { question, page, conversation_id: conversationId || undefined, history };

    if (!onPiece) return this.request("POST", "/ask", body, { signal });

    const response = await this.send("POST", "/ask", body, {
      signal,
      accept: "text/event-stream",
    });

    if (!response.ok) throw await failure(response);

    let result = null;

    for await (const { event, data } of serverEvents(response)) {
      if (event === "piece") onPiece(data.text);
      else if (event === "answer") result = data;
      else if (event === "error") throw new RiaError(response.status, data.error);
    }

    if (!result) throw new RiaError(0, { code: "interrupted", message: "The answer was cut off. Please ask again." });
    return result;
  }

  // A thumbs up (1) or down (-1) for an answer's turn_id, with what was wrong.
  rate(turnId, rating, comment = null) {
    return this.request("POST", "/rate", { turn_id: turnId, rating, comment });
  }

  // -- Looking after Ria (each needs its area: settings, security, articles, insights) --

  settings() {
    return this.request("GET", "/settings");
  }

  saveSettings(params) {
    return this.request("PUT", "/settings", params);
  }

  testConnection(params = {}) {
    return this.request("POST", "/settings/test", params);
  }

  removeKey() {
    return this.request("DELETE", "/settings/key");
  }

  security() {
    return this.request("GET", "/security");
  }

  saveSecurity(params) {
    return this.request("PUT", "/security", params);
  }

  events() {
    return this.request("GET", "/events").then((r) => r.events);
  }

  articles(search) {
    return this.request("GET", "/articles" + query({ query: search })).then((r) => r.articles);
  }

  article(id) {
    return this.request("GET", "/articles/" + encodeURIComponent(id));
  }

  writeArticle(params) {
    return this.request("POST", "/articles", params);
  }

  saveArticle(id, params) {
    return this.request("PUT", "/articles/" + encodeURIComponent(id), params);
  }

  deleteArticle(id) {
    return this.request("DELETE", "/articles/" + encodeURIComponent(id));
  }

  insights() {
    return this.request("GET", "/insights");
  }

  // -- Talking to a person --

  chats() {
    return this.request("GET", "/chats").then((r) => r.chats);
  }

  // Starts a conversation with support; with `conversation`, what was asked of Ria goes too.
  openChat(body, { page, conversation } = {}) {
    return this.request("POST", "/chats", {
      body,
      page,
      conversation_id: conversation ? conversation.id : undefined,
      history: conversation ? conversation.history : undefined,
    });
  }

  chat(id) {
    return this.request("GET", "/chats/" + encodeURIComponent(id));
  }

  write(id, body) {
    return this.request("POST", "/chats/" + encodeURIComponent(id) + "/messages", { body });
  }

  closeChat(id) {
    return this.request("POST", "/chats/" + encodeURIComponent(id) + "/close", {});
  }

  inbox() {
    return this.request("GET", "/inbox").then((r) => r.chats);
  }

  // Calls onChange with the conversation whenever it changes, checking every `every` ms until
  // the returned function is called or it ends. onError gets what goes wrong.
  watchChat(id, onChange, { every = 5000, onError = () => {} } = {}) {
    let stopped = false;
    let last = null;
    let timer = null;

    const check = async () => {
      try {
        const chat = await this.chat(id);
        const seen = JSON.stringify(chat);

        if (seen !== last) {
          last = seen;
          onChange(chat);
        }

        if (chat.status === "closed") stopped = true;
      } catch (error) {
        onError(error);
      }

      if (!stopped) timer = setTimeout(check, every);
    };

    check();

    return () => {
      stopped = true;
      clearTimeout(timer);
    };
  }

  // -- Requests --

  async request(method, path, body, { signal } = {}) {
    const response = await this.send(method, path, body, { signal });

    if (!response.ok) throw await failure(response);
    if (response.status === 204) return null;
    return response.json();
  }

  async send(method, path, body, { signal, accept = "application/json" } = {}, refreshed = false) {
    const headers = { accept };

    if (method !== "GET") headers["content-type"] = "application/json";

    const token = await this.currentToken(refreshed);

    if (token) headers.authorization = "Bearer " + token;
    else if (this.csrfToken && method !== "GET") headers["x-csrf-token"] = this.csrfToken;

    const response = await this.fetch(this.url + path, {
      method,
      headers,
      body: method === "GET" ? undefined : JSON.stringify(body === undefined ? {} : body),
      credentials: token ? "omit" : "same-origin",
      signal,
    });

    // A token that ran out: ask for a fresh one, once.
    if (response.status === 401 && typeof this.token === "function" && !refreshed) {
      return this.send(method, path, body, { signal, accept }, true);
    }

    return response;
  }

  // A function's token, kept until it is refused; one that couldn't be had is asked for again.
  currentToken(refresh) {
    if (typeof this.token !== "function") return this.token;

    if (refresh || !this.held) {
      const held = Promise.resolve(this.token({ refresh }));
      this.held = held;
      held.catch(() => {
        if (this.held === held) this.held = null;
      });
    }

    return this.held;
  }
}

class Conversation {
  constructor(client) {
    this.client = client;
    this.reset();
  }

  async ask(question, options = {}) {
    const result = await this.client.ask(question, {
      ...options,
      conversationId: this.id,
      history: this.history,
    });

    this.id = result.conversation_id;
    this.history = [...this.history, result.turn];
    return result;
  }

  // Starts afresh, as when the API says the conversation is full.
  reset() {
    this.id = null;
    this.history = [];
  }
}

// The events of a text/event-stream response: { event, data } with data parsed from JSON.
async function* serverEvents(response) {
  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";

  for (;;) {
    const { done, value } = await reader.read();
    if (value) buffer += decoder.decode(value, { stream: true });

    let end;
    while ((end = buffer.indexOf("\n\n")) >= 0) {
      const block = buffer.slice(0, end);
      buffer = buffer.slice(end + 2);
      const parsed = parseEvent(block);
      if (parsed) yield parsed;
    }

    if (done) return;
  }
}

function parseEvent(block) {
  let event = "message";
  const data = [];

  for (const line of block.split("\n")) {
    if (line.startsWith("event:")) event = line.slice(6).trim();
    else if (line.startsWith("data:")) data.push(line.slice(5).replace(/^ /, ""));
  }

  return data.length ? { event, data: JSON.parse(data.join("\n")) } : null;
}

async function failure(response) {
  try {
    const { error } = await response.json();
    return new RiaError(response.status, error);
  } catch (_notJson) {
    return new RiaError(response.status);
  }
}

function query(params) {
  const pairs = Object.entries(params).filter(([, value]) => value !== undefined && value !== null && value !== "");
  return pairs.length ? "?" + new URLSearchParams(pairs).toString() : "";
}

function pageCsrfToken() {
  if (typeof document === "undefined") return null;
  const meta = document.querySelector("meta[name='csrf-token']");
  return meta ? meta.getAttribute("content") : null;
}
