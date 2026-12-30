// The help drawer's floating button edge-peek behavior (priv/static/ria.js).
// Run with `node --test test/js/*.test.mjs`; test/ria/plug_test.exs runs it with the
// Elixir suite when Node is installed.
import { test } from "node:test";
import assert from "node:assert/strict";

import { RiaDrawer } from "../../priv/static/ria.js";

function createElement({ id = "", attrs = {}, hidden = false, matchesFn = () => false, closestFn = () => null, containsFn = () => false } = {}) {
  const listeners = new Map();
  const attributes = new Map(Object.entries(attrs));

  const el = {
    id,
    hidden,
    dataset: {},
    style: { removeProperty() {} },
    offsetParent: {},
    isConnected: true,
    children: [],
    setAttribute(name, value) {
      attributes.set(name, String(value));
    },
    getAttribute(name) {
      return attributes.has(name) ? attributes.get(name) : null;
    },
    removeAttribute(name) {
      attributes.delete(name);
    },
    hasAttribute(name) {
      return attributes.has(name);
    },
    addEventListener(type, fn, capture = false) {
      const key = `${type}:${capture ? "capture" : "bubble"}`;
      if (!listeners.has(key)) listeners.set(key, []);
      listeners.get(key).push(fn);
    },
    removeEventListener(type, fn, capture = false) {
      const key = `${type}:${capture ? "capture" : "bubble"}`;
      const list = listeners.get(key);
      if (!list) return;
      listeners.set(key, list.filter((item) => item !== fn));
    },
    dispatchEvent(event) {
      const e = {
        target: el,
        detail: 1,
        defaultPrevented: false,
        propagationStopped: false,
        preventDefault() {
          this.defaultPrevented = true;
        },
        stopPropagation() {
          this.propagationStopped = true;
        },
        ...event,
      };
      for (const fn of listeners.get(`${e.type}:capture`) || []) fn(e);
      if (!e.propagationStopped) {
        for (const fn of listeners.get(`${e.type}:bubble`) || []) fn(e);
      }
      return e;
    },
    matches: matchesFn,
    closest: closestFn,
    contains: containsFn,
    focus() {},
    blur() {},
    querySelectorAll() {
      return [];
    },
  };

  return el;
}

function setupDrawer({ peekAfter = "30" } = {}) {
  const savedWindow = globalThis.window;
  const savedDocument = globalThis.document;
  const savedMutationObserver = globalThis.MutationObserver;

  const panel = createElement({ id: "ria-panel", hidden: true });
  const floatEl = createElement({ id: "ria-float" });
  const launcher = createElement({
    id: "ria-launcher",
    attrs: { title: "Ask R.I.A" },
    closestFn: (sel) => {
      if (sel === "#ria-launcher") return launcher;
      if (sel === "#ria-float") return floatEl;
      return null;
    },
  });
  const hideBtn = createElement({
    id: "ria-launcher-hide",
    closestFn: (sel) => {
      if (sel === "[data-ria-peek-trigger]") return hideBtn;
      if (sel === "#ria-float") return floatEl;
      return null;
    },
  });
  floatEl.contains = (target) => target === floatEl || target === launcher || target === hideBtn;

  const root = createElement({ id: "ria-drawer-root" });
  root.dataset.peekAfter = peekAfter;
  root.querySelector = (selector) => {
    if (selector === "#ria-panel") return panel;
    if (selector === "#ria-float") return floatEl;
    if (selector === "#ria-launcher") return launcher;
    if (selector === "#ria-launcher-hide") return hideBtn;
    return null;
  };

  globalThis.window = {
    location: { pathname: "/" },
    addEventListener() {},
    removeEventListener() {},
  };
  globalThis.document = {
    body: {},
    activeElement: null,
    querySelector: () => null,
    getElementById: () => null,
  };
  globalThis.MutationObserver = class {
    observe() {}
    disconnect() {}
  };

  const serverEvents = new Map();
  const instance = {
    ...RiaDrawer,
    el: root,
    pushEvent() {},
    handleEvent(name, fn) {
      serverEvents.set(name, fn);
    },
  };
  instance.mounted();

  const cleanup = () => {
    instance.destroyed();
    globalThis.window = savedWindow;
    globalThis.document = savedDocument;
    globalThis.MutationObserver = savedMutationObserver;
  };

  return { instance, root, panel, floatEl, launcher, hideBtn, serverEvents, cleanup };
}

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

test("auto-hides into edge peek mode after data-peek-after ms", async () => {
  const ctx = setupDrawer({ peekAfter: "25" });
  try {
    assert.equal(ctx.root.hasAttribute("data-peek"), false);
    await wait(50);
    assert.equal(ctx.root.hasAttribute("data-peek"), true);
    assert.equal(ctx.launcher.getAttribute("title"), "Ask R.I.A (tap to expand)");
  } finally {
    ctx.cleanup();
  }
});

test("pauses auto-hide while hovering #ria-float and resumes after leaving", async () => {
  const ctx = setupDrawer({ peekAfter: "30" });
  try {
    ctx.root.dispatchEvent({ type: "pointerover", target: ctx.launcher });
    await wait(50);
    assert.equal(ctx.root.hasAttribute("data-peek"), false);

    ctx.root.dispatchEvent({ type: "pointerout", target: ctx.launcher, relatedTarget: null });
    await wait(55);
    assert.equal(ctx.root.hasAttribute("data-peek"), true);
  } finally {
    ctx.cleanup();
  }
});

test("clicking the tiny x dismisses into peek mode immediately and stops propagation", async () => {
  const ctx = setupDrawer({ peekAfter: "never" });
  try {
    const event = ctx.root.dispatchEvent({ type: "click", target: ctx.hideBtn, detail: 1 });
    assert.equal(event.defaultPrevented, true);
    assert.equal(event.propagationStopped, true);
    assert.equal(ctx.root.hasAttribute("data-peek"), true);
  } finally {
    ctx.cleanup();
  }
});

test("tapping the peek calls the button back without opening, then next click opens", async () => {
  const ctx = setupDrawer({ peekAfter: "35" });
  try {
    // Dismiss into peek immediately.
    ctx.root.dispatchEvent({ type: "click", target: ctx.hideBtn, detail: 1 });
    assert.equal(ctx.root.hasAttribute("data-peek"), true);

    // First tap on launcher while peeking restores the pill and blocks open.
    const restoreEvent = ctx.root.dispatchEvent({ type: "click", target: ctx.launcher, detail: 1 });
    assert.equal(restoreEvent.defaultPrevented, true);
    assert.equal(restoreEvent.propagationStopped, true);
    assert.equal(ctx.root.hasAttribute("data-peek"), false);
    assert.equal(ctx.launcher.getAttribute("title"), "Ask R.I.A");

    // Second click while expanded propagates normally to open the drawer.
    const openEvent = ctx.root.dispatchEvent({ type: "click", target: ctx.launcher, detail: 1 });
    assert.equal(openEvent.defaultPrevented, false);
    assert.equal(openEvent.propagationStopped, false);

    // Auto-hide timer restarted after restore.
    await wait(60);
    assert.equal(ctx.root.hasAttribute("data-peek"), true);
  } finally {
    ctx.cleanup();
  }
});

test("updated() preserves data-peek and ria:opened clears it", async () => {
  const ctx = setupDrawer({ peekAfter: "never" });
  try {
    ctx.root.dispatchEvent({ type: "click", target: ctx.hideBtn, detail: 1 });
    assert.equal(ctx.root.hasAttribute("data-peek"), true);

    // Simulate LiveView patch removing data-peek on root, then calling updated().
    ctx.root.removeAttribute("data-peek");
    ctx.instance.updated();
    assert.equal(ctx.root.hasAttribute("data-peek"), true);

    // Opening the drawer clears peek mode.
    ctx.panel.hidden = false;
    ctx.serverEvents.get("ria:opened")();
    assert.equal(ctx.root.hasAttribute("data-peek"), false);
  } finally {
    ctx.cleanup();
  }
});
