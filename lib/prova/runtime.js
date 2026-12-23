(() => {
  if (window.__prova__) return;

  // Keep the harness running when a test freezes page.clock.
  const now = performance.now.bind(performance);
  const delay = window.setTimeout.bind(window);
  const tick = (ms = 0) => new Promise((resolve) => delay(resolve, ms));

  // Stimulus catches controller errors and passes them here without a location.
  // Throw them again so that Playwright reports them.
  window.onerror = (_message, source, line, _column, error) => {
    if (source === "" && line === 0 && error) delay(() => { throw error; });
  };

  let pending = 0;
  let leaving = false;
  window.addEventListener("beforeunload", () => { leaving = true; });
  // Turbo clears aria-busy before it renders the response, so the visit itself is the signal.
  document.addEventListener("turbo:visit", () => { leaving = true; });

  // 読み込みに失敗した Turbo Frame には印を付け、settle がいつまでも待たないようにする
  const failFrame = (frame) => { if (frame instanceof Element) frame.setAttribute("data-prova-failed", ""); };
  const frameIdOf = (input, init) => {
    try {
      const source = (init && init.headers) || (input instanceof Request ? input.headers : undefined);
      return new Headers(source).get("Turbo-Frame");
    } catch (_) {
      return null;
    }
  };
  document.addEventListener("turbo:frame-render", (event) => event.target.removeAttribute("data-prova-failed"));
  document.addEventListener("turbo:frame-missing", (event) => failFrame(event.target));
  document.addEventListener("turbo:fetch-request-error", (event) => failFrame(event.target));

  // fetch / XHR の実行中の数を数える（settle が使う）
  const nativeFetch = window.fetch;
  if (nativeFetch) {
    window.fetch = function (input, init) {
      const frameId = frameIdOf(input, init);
      const failed = () => { if (frameId) failFrame(document.getElementById(frameId)); };
      pending += 1;
      return nativeFetch.call(this, input, init).then(
        (response) => { if (!response.ok) failed(); return response; },
        (error) => { if (error?.name !== "AbortError") failed(); throw error; }
      ).finally(() => { pending -= 1; });
    };
  }
  const nativeSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function (...args) {
    const finished = () => { pending -= 1; };
    pending += 1;
    this.addEventListener("loadend", finished, { once: true });
    try {
      return nativeSend.apply(this, args);
    } catch (error) {
      this.removeEventListener("loadend", finished);
      finished();
      throw error;
    }
  };

  const root = () => document.getElementById("prova-root");

  const canCheckControllers = () => Boolean(window.Stimulus?.getControllerForElementAndIdentifier);

  // data-controller に書かれた識別子のうち、まだ接続されていないもの
  function pendingControllers(el) {
    if (!canCheckControllers()) return [];
    const app = window.Stimulus;
    const attr = app.schema?.controllerAttribute || "data-controller";
    const missing = [];
    el.querySelectorAll(`[${attr}]`).forEach((node) => {
      (node.getAttribute(attr) || "").split(/\s+/).filter(Boolean).forEach((id) => {
        if (!app.getControllerForElementAndIdentifier(node, id)) missing.push(id);
      });
    });
    return missing;
  }

  const LOADING_FRAME =
    'turbo-frame[busy]:not([data-prova-failed]), turbo-frame[src]:not([complete]):not([loading="lazy"]):not([disabled]):not([data-prova-failed])';

  function busyReason() {
    const el = root();
    if (pending > 0) return "network";
    if (document.documentElement.hasAttribute("aria-busy")) return "turbo-drive";
    if (!el) return null;
    if (el.querySelector(LOADING_FRAME)) return "turbo-frame";
    if (el.querySelectorAll("turbo-cable-stream-source:defined:not([connected])").length > rejected) return "turbo-stream-source";
    const missing = pendingControllers(el);
    if (missing.length) return "stimulus:" + missing.join(",");
    return null;
  }

  // 通信とコントローラーの接続が終わるまで待つ。終わったら null、時間切れなら待っていた対象を返す
  async function settle(timeout = 2000) {
    const deadline = now() + timeout;
    await tick();
    let reason = busyReason();
    while (reason && now() < deadline) {
      await tick(5);
      reason = busyReason();
    }
    if (reason) return reason;

    await tick();
    const failedFrame = root()?.querySelector("turbo-frame[data-prova-failed]");
    if (failedFrame) return `frame:${failedFrame.id} ${failedFrame.src}`;
    if (!canCheckControllers() && root()?.querySelector("[data-controller]")) return "window.Stimulus";
    return null;
  }

  // An Action Cable connection keeps the user who opened it.
  const sockets = [];
  // Subscriptions that Action Cable refused. Refusing the connection refuses all of them.
  let rejected = 0;
  const watchRejections = ({ data }) => {
    if (typeof data !== "string" || !data.includes("reject_subscription") && !data.includes("disconnect")) return;
    try {
      const { type, reconnect } = JSON.parse(data);
      if (type === "reject_subscription") rejected += 1;
      if (type === "disconnect" && reconnect === false) rejected = Infinity;
    } catch (_) { /* Not an Action Cable message. */ }
  };
  window.WebSocket = new Proxy(window.WebSocket, {
    construct(...args) {
      const socket = Reflect.construct(...args);
      sockets.push(socket);
      socket.addEventListener("message", watchRejections);
      return socket;
    },
  });

  // caches and serviceWorker are missing on insecure origins.
  const hasLeftovers = () => Promise.all([
    indexedDB.databases(),
    window.caches?.keys() ?? [],
    navigator.serviceWorker?.getRegistrations() ?? [],
  ]).then((lists) => lists.some((list) => list.length > 0), () => false);

  // What a test can change outside #prova-root.
  const attributes = (el) => [...el.attributes].map(({ name, value }) => `${name}=${value}`).join("\n");
  const surroundings = () => [attributes(document.documentElement), attributes(document.body), ...document.body.children];
  let original;
  const surroundingsChanged = () => {
    if (!original) return false;
    const current = surroundings();
    return current.length !== original.length || current.some((item, index) => item !== original[index]);
  };

  window.__prova__ = {
    // Runs code that needs timers, even if the test holds page.clock.
    async realTime(run) {
      const held = window.setTimeout;
      window.setTimeout = delay;
      try { return await run(); } finally { window.setTimeout = held; }
    },
    async mount(html, options = {}) {
      const el = root();
      if (!el) throw new Error("prova: #prova-root is missing. Check that the layout yields its content");
      // createContextualFragment で作った断片なら <script> も実行される
      original ??= surroundings();
      rejected = 0;
      el.replaceChildren(document.createRange().createContextualFragment(html));
      return settle(options.timeout);
    },
    // Resolves to "leaving" if this document is not the harness or can still change,
    // to "leftovers" if the test left data that only a new context removes,
    // or to "changed" if loading the harness again is enough.
    async reset() {
      const el = root();
      // The callback of a request can still start a navigation after the request ends.
      const changed = pending > 0 || surroundingsChanged() || sockets.some((socket) => socket.readyState < 2);
      if (el) el.replaceChildren();
      try { localStorage.clear(); sessionStorage.clear(); } catch (_) { /* 権限のないページ */ }
      const leftovers = hasLeftovers();
      const deadline = now() + 100;
      do await tick(); while (pending > 0 && now() < deadline);
      await tick();
      if (leaving || pending > 0 || document.documentElement.hasAttribute("aria-busy")) return "leaving";
      if (!el) return "leaving";
      if (await leftovers) return "leftovers";
      return changed ? "changed" : null;
    },
    settle,
    async renderStream(html, timeout) {
      if (!window.Turbo) throw new Error("prova: window.Turbo is not available");
      window.Turbo.renderStreamMessage(html);
      return settle(timeout);
    },
  };
})();
