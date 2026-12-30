// R.I.A's help drawer (Ria.Phoenix.Drawer): its LiveView hook.
//
//   import { RiaDrawer } from "ria";
//   const liveSocket = new LiveSocket("/live", Socket, { hooks: { RiaDrawer, ...Hooks } });
//
// It tells the drawer which page is showing, keeps the newest message in view unless the
// person has scrolled up to read, sends a message on Enter (Shift+Enter for a new line),
// empties a box once its message is taken, copies an answer, downloads an article, shows
// times in the reader's own zone, and moves the focus as the drawer opens and closes: into
// the box to type in, then back to what opened it (or the Help button, the element with
// aria-controls="ria-panel").
const timeFormat = { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" };
const defaultPeekDelay = 8000;

// Times come in UTC; show them as the reader's clock does. Only text that differs is
// changed, so the observer that calls this doesn't call it again forever.
function localTimes(root) {
  root.querySelectorAll("time[data-ria-time]").forEach((el) => {
    const at = new Date(el.getAttribute("datetime"));
    if (Number.isNaN(at.getTime())) return;

    const text = at.toLocaleString([], timeFormat);
    if (el.textContent !== text) el.textContent = text;
  });
}

// Auto-grow the composer box as the person types, capped so the conversation stays in view.
function resizeBox(box) {
  if (!box) return;

  box.style.height = "auto";
  if (box.value) {
    box.style.height = `${Math.min(box.scrollHeight, 144)}px`;
  } else {
    box.style.removeProperty("height");
  }
}

export const RiaDrawer = {
  mounted() {
    this.path = null;
    this.sendPage = () => {
      const path = window.location.pathname;

      if (path !== this.path) {
        this.path = path;
        this.pushEvent("page", { path });
      }
    };

    window.addEventListener("phx:page-loading-stop", this.sendPage);
    this.sendPage();

    this.panel = this.el.querySelector("#ria-panel");
    this.peeking = false;
    this.peekTimer = null;
    this.hoveringFloat = false;
    this.atEnd = true;
    this.onScroll = (event) => {
      const { scrollHeight, scrollTop, clientHeight } = event.target;
      this.atEnd = scrollHeight - scrollTop - clientHeight < 48;
    };
    this.el.addEventListener("scroll", this.onScroll, true);
    this.observer = new MutationObserver(() => {
      if (this.atEnd) this.toEnd();
      localTimes(this.el);
    });
    this.observer.observe(this.el, { childList: true, subtree: true, characterData: true });
    localTimes(this.el);

    this.onClick = (event) => {
      const hideTrigger = event.target.closest?.("[data-ria-peek-trigger]");
      if (hideTrigger) {
        event.preventDefault();
        event.stopPropagation();
        if (event.detail === 0) {
          this.el.querySelector("#ria-launcher")?.focus();
        } else {
          hideTrigger.blur?.();
        }
        this.hoveringFloat = false;
        this.setPeek(true);
        return;
      }

      if (this.peeking && event.target.closest?.("#ria-launcher")) {
        event.preventDefault();
        event.stopPropagation();
        this.setPeek(false);
        this.schedulePeek();
      }
    };
    this.el.addEventListener("click", this.onClick, true);

    this.onFloatEnter = (event) => {
      if (!event.target.closest?.("#ria-float")) return;
      if (!this.hoveringFloat) {
        this.hoveringFloat = true;
        this.clearPeekTimer();
      }
    };
    this.onFloatLeave = (event) => {
      const floatEl = event.target.closest?.("#ria-float");
      if (!floatEl) return;
      if (event.relatedTarget && floatEl.contains(event.relatedTarget)) return;
      this.hoveringFloat = false;
      if (!this.peeking) this.schedulePeek();
    };
    this.el.addEventListener("pointerover", this.onFloatEnter);
    this.el.addEventListener("pointerout", this.onFloatLeave);
    this.el.addEventListener("focusin", this.onFloatEnter);
    this.el.addEventListener("focusout", this.onFloatLeave);

    this.schedulePeek();

    this.onInput = (event) => {
      if (event.target.matches?.("textarea[data-ria-enter]")) {
        resizeBox(event.target);
      }
    };
    this.el.addEventListener("input", this.onInput);

    this.onKeydown = (event) => {
      const box = event.target;

      if (box.matches?.("textarea[data-ria-enter]") && event.key === "Enter" && !event.shiftKey && !event.isComposing) {
        event.preventDefault();
        box.form?.requestSubmit();
      }
    };
    this.el.addEventListener("keydown", this.onKeydown);

    this.onCopy = (event) => {
      const button = event.target;
      const text = document.querySelector(event.detail?.from)?.innerText;
      if (!text || !navigator.clipboard) return;

      navigator.clipboard.writeText(text).then(() => {
        button.setAttribute("data-copied", "");
        button.setAttribute("title", "Copied");
        setTimeout(() => {
          button.removeAttribute("data-copied");
          button.setAttribute("title", "Copy the answer");
        }, 2000);
      });
    };
    this.el.addEventListener("ria:copy", this.onCopy);

    this.handleEvent("ria:opened", () => {
      const active = document.activeElement;
      this.opener = active && active !== document.body && !this.panel.contains(active) ? active : null;
      this.hoveringFloat = false;
      this.setPeek(false);
      this.atEnd = true;
      this.toEnd();
      this.focusBox();
    });
    this.handleEvent("ria:closed", () => {
      const opener = this.opener?.isConnected && this.opener.offsetParent !== null
        ? this.opener
        : document.querySelector('[aria-controls="ria-panel"]:not([hidden])');
      opener?.focus();
      this.schedulePeek();
    });
    this.handleEvent("ria:asked", () => {
      this.atEnd = true;
      const form = this.el.querySelector("#ria-question-form");
      form?.reset();
      resizeBox(form?.querySelector("textarea[data-ria-enter]"));
    });
    this.handleEvent("ria:reset", ({ id }) => {
      this.atEnd = true;
      const form = document.getElementById(id);
      form?.reset();
      resizeBox(form?.querySelector("textarea[data-ria-enter]"));
    });
    this.handleEvent("ria:download", ({ name, text }) => {
      const url = URL.createObjectURL(new Blob([text], { type: "text/markdown;charset=utf-8" }));
      const link = document.createElement("a");
      link.href = url;
      link.download = name;
      document.body.appendChild(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    });
  },

  updated() {
    this.panel = this.el.querySelector("#ria-panel");
    this.syncPeek();
    if (!this.peeking && this.panel?.hidden && !this.peekTimer) {
      this.schedulePeek();
    }
  },

  peekDelay() {
    const raw = this.el.dataset?.peekAfter;
    if (raw === undefined || raw === "") return defaultPeekDelay;
    if (raw === "never") return null;

    const ms = Number(raw);
    return Number.isFinite(ms) && ms > 0 ? ms : null;
  },

  clearPeekTimer() {
    if (this.peekTimer) {
      clearTimeout(this.peekTimer);
      this.peekTimer = null;
    }
  },

  schedulePeek() {
    this.clearPeekTimer();
    if (this.peeking || this.hoveringFloat || !this.panel?.hidden || !this.el.querySelector("#ria-float")) {
      return;
    }

    const delay = this.peekDelay();
    if (delay === null) return;

    this.peekTimer = setTimeout(() => {
      this.peekTimer = null;
      this.setPeek(true);
    }, delay);
  },

  setPeek(peeking) {
    this.peeking = Boolean(peeking);
    if (this.peeking) this.clearPeekTimer();
    this.syncPeek();
  },

  syncPeek() {
    if (this.peeking) {
      this.el.setAttribute("data-peek", "");
    } else {
      this.el.removeAttribute("data-peek");
    }

    const launcher = this.el.querySelector("#ria-launcher");
    if (!launcher) return;

    if (!launcher.dataset.riaTitle) {
      launcher.dataset.riaTitle = launcher.getAttribute("title") || "";
    }
    const base = launcher.dataset.riaTitle;
    if (base) {
      launcher.setAttribute("title", this.peeking ? `${base} (tap to expand)` : base);
    }
  },

  // The view showing scrolls in its own body.
  toEnd() {
    this.panel.querySelectorAll(".ria-body").forEach((body) => {
      if (body.offsetParent !== null) body.scrollTop = body.scrollHeight;
    });
  },

  focusBox() {
    const box = [...this.panel.querySelectorAll("textarea[data-ria-enter]")].find((el) => el.offsetParent !== null);
    (box || this.el.querySelector("#ria-close"))?.focus();
  },

  destroyed() {
    this.clearPeekTimer();
    window.removeEventListener("phx:page-loading-stop", this.sendPage);
    this.el.removeEventListener("scroll", this.onScroll, true);
    this.el.removeEventListener("click", this.onClick, true);
    this.el.removeEventListener("pointerover", this.onFloatEnter);
    this.el.removeEventListener("pointerout", this.onFloatLeave);
    this.el.removeEventListener("focusin", this.onFloatEnter);
    this.el.removeEventListener("focusout", this.onFloatLeave);
    this.el.removeEventListener("input", this.onInput);
    this.el.removeEventListener("keydown", this.onKeydown);
    this.el.removeEventListener("ria:copy", this.onCopy);
    this.observer?.disconnect();
  }
};
