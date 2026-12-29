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
      this.atEnd = true;
      this.toEnd();
      this.focusBox();
    });
    this.handleEvent("ria:closed", () => {
      const opener = this.opener?.isConnected && this.opener.offsetParent !== null
        ? this.opener
        : document.querySelector('[aria-controls="ria-panel"]:not([hidden])');
      opener?.focus();
    });
    this.handleEvent("ria:asked", () => {
      this.atEnd = true;
      this.el.querySelector("#ria-question-form")?.reset();
    });
    this.handleEvent("ria:reset", ({ id }) => {
      this.atEnd = true;
      document.getElementById(id)?.reset();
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
    window.removeEventListener("phx:page-loading-stop", this.sendPage);
    this.observer?.disconnect();
  }
};
