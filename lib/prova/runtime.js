(() => {
  if (window.__prova__) return;

  // Keep the harness running when a test freezes page.clock.
  const now = performance.now.bind(performance);
  const entries = performance.getEntriesByType.bind(performance);
  const delay = window.setTimeout.bind(window);
  const clear = window.clearTimeout.bind(window);
  const cancelFrame = window.cancelAnimationFrame.bind(window);
  const tick = (ms = 0) => new Promise((resolve) => delay(resolve, ms));

  const webkit = navigator.vendor.startsWith("Apple");
  if (webkit) {
    // Playwright drops an error that repeats the message before it, even one of an earlier test. Put another in between.
    for (const type of ["error", "unhandledrejection"]) window.addEventListener(type, () => console.debug(""), true);
  }

  // Throw an error that a library caught again, so that Playwright reports it.
  const report = (error) => {
    let thrown = error;
    if (webkit && error.stack) {
      // WebKit reports where this file throws the error, so put the stack in the message.
      const stack = error.stack.split("\n").slice(0, 5).map((frame) => `    at ${frame}`);
      thrown = new Error([error.message, ...stack].join("\n"));
    }
    delay(() => { throw thrown; });
  };

  // Stimulus catches controller errors and passes them here without a location.
  let handling = false;
  window.onerror = (_message, source, line, _column, error) => {
    if (source === "" && line === 0 && error && !handling) report(error);
  };

  // An app can replace window.onerror, or the handler of Stimulus to send errors to a service.
  let stimulus;
  Object.defineProperty(window, "Stimulus", {
    configurable: true,
    enumerable: true,
    get: () => stimulus,
    set(app) {
      stimulus = app;
      if (typeof app?.handleError !== "function") return;

      // The handler of an app can call the one before it.
      const reporting = (handler) => (error, ...details) => {
        if (handling) return handler.call(app, error, ...details);

        handling = true;
        try { handler.call(app, error, ...details); } finally { handling = false; }
        report(error);
      };
      let handleError = reporting(app.handleError);
      Object.defineProperty(app, "handleError", { configurable: true, get: () => handleError, set: (own) => { handleError = reporting(own); } });
    },
  });

  // Turbo only logs the error of a stream, such as one with an unknown action.
  window.addEventListener("turbo:before-stream-render", ({ detail }) => {
    const { render } = detail;
    detail.render = async (stream) => {
      try { await render(stream); } catch (error) { report(error); throw error; }
    };
  });

  const EMPTY = "data:text/javascript,";
  // A file can fail after mount returns. Name those that fail together in one warning.
  const unloaded = [];
  const warnUnloaded = (...urls) => {
    if (window !== window.top || !urls[0]) return;
    if (unloaded.length === 0) {
      delay(() => {
        const files = unloaded.splice(0);
        const rest = files.length > 3 ? ` and ${files.length - 3} more` : "";
        console.warn(`[prova] The page did not load ${files.slice(0, 3).join(", ")}${rest}`);
      }, 10);
    }
    unloaded.push(...urls);
  };
  window.addEventListener("error", ({ target }) => {
    // A page that leaves stops loading its files. A Content Security Policy can refuse the empty module of mount.
    if (leaving || target.src === EMPTY) return;
    if (target.matches?.('script[type="module"]:not([src])')) {
      missingImports().then((urls) => warnUnloaded(...(urls.length > 0 ? urls : ["a file that an inline module imports"])));
    } else if (target.matches?.("script, link")) warnUnloaded(target.src || target.href);
    else if (target.matches?.("img") && target.currentSrc.startsWith(`${location.origin}/`)) {
      const url = target.currentSrc;
      // A component can show another image instead. One from another site may be out of reach on purpose.
      delay(() => { if (target.isConnected && target.currentSrc === url) console.warn(`[prova] The page did not load ${url}`); });
    }
  }, true);

  // The browser does not name the file that a module could not import.
  async function missingImports() {
    // Firefox lists an import of a preloaded module as a link.
    const scripts = entries("resource").filter(({ initiatorType, name }) => ["script", "link"].includes(initiatorType)
      && name.startsWith(`${location.origin}/`) && !name.includes(".css"));
    // WebKit has no responseStatus.
    const status = ({ name, responseStatus }) => responseStatus
      ?? fetch(name, { method: "HEAD", signal: AbortSignal.timeout(1000) }).then((response) => response.status, () => 0);
    const statuses = await Promise.all(scripts.map(status));
    return scripts.map(({ name }) => name).filter((_name, index) => statuses[index] >= 400);
  }

  let pending = 0;
  let leaving = false;
  window.addEventListener("beforeunload", () => { leaving = true; });
  // Turbo clears aria-busy before it renders the response, so the visit itself is the signal.
  let visiting = false;
  document.addEventListener("turbo:visit", () => { visiting = true; });
  document.addEventListener("turbo:load", () => { visiting = false; });
  // After a visit, Turbo loads the page of that visit. Only the response to a form gets lost.
  document.addEventListener("turbo:reload", ({ detail }) => {
    // WebKit fires beforeunload later, and turbo:load in between.
    leaving = true;
    if (visiting || detail?.reason !== "tracked_element_mismatch") return;
    console.warn("[prova] Turbo dropped the response to a form and loaded the page again, because its layout has other data-turbo-track tags than config.layout. Use the same asset tags in both layouts");
  });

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
  // The frame whose error page, such as the one of Rails in the test environment, makes Turbo replace the whole page.
  let replacedBy = null;
  const RELOADS = /<meta name="turbo-visit-control" content="reload"/;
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
        (response) => {
          // Turbo renders a matching frame from an HTML error page and reports a missing one. It ignores other errors.
          if (!response.ok && frameId) {
            const html = response.headers.get("content-type")?.includes("html") ? response.clone().text() : Promise.resolve("");
            html.then((text) => {
              if (!text) failed();
              if (RELOADS.test(text)) replacedBy = `${frameId} ${response.url}. Turbo replaced the component with the error page`;
            }, failed);
          }
          return response;
        },
        (error) => { if (error?.name !== "AbortError") failed(); throw error; }
      ).finally(() => { pending -= 1; });
    };
  }
  // The body can arrive after the response, and the page only changes then.
  for (const name of ["arrayBuffer", "blob", "formData", "json", "text"]) {
    const read = Response.prototype[name];
    Response.prototype[name] = function () {
      pending += 1;
      return read.call(this).finally(() => { pending -= 1; });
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

  // The parser drops these tags outside of their parents.
  const TABLE_PARENTS = {
    __proto__: null,
    tr: "tbody", td: "tr", th: "tr", col: "colgroup",
    tbody: "table", thead: "table", tfoot: "table", caption: "table", colgroup: "table",
  };

  // The parser only attaches these when it loads a page.
  function attachShadowRoots(tree) {
    for (const template of tree.querySelectorAll('template[shadowrootmode="open" i], template[shadowrootmode="closed" i]')) {
      const host = template.parentElement;
      if (!host || host.shadowRoot) continue;
      const shadow = host.attachShadow({
        mode: template.getAttribute("shadowrootmode").toLowerCase(),
        delegatesFocus: template.hasAttribute("shadowrootdelegatesfocus"),
      });
      attachShadowRoots(template.content);
      shadow.append(template.content);
      template.remove();
    }
  }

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

  const UNCONNECTED = "turbo-cable-stream-source:defined:not([connected])";

  function busyReason() {
    const el = root();
    if (pending > 0) return "network";
    if (document.documentElement.hasAttribute("aria-busy")) return "turbo-drive";
    // Turbo keeps a stream here until it applies the stream before the next repaint.
    if (document.querySelector("html > turbo-stream")) return "turbo-stream";
    if (!el) return null;
    if (el.querySelector(LOADING_FRAME)) return "turbo-frame";
    if (!refused && [...el.querySelectorAll(UNCONNECTED)].some((source) => !rejected.has(source.subscription?.identifier))) return "turbo-stream-source";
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
    if (reason?.startsWith("stimulus:")) {
      const missing = await missingImports();
      if (missing.length > 0) return `${reason}. The page did not load ${missing.join(", ")}`;
    }
    if (reason) return reason;

    await tick();
    if (replacedBy) {
      const frame = replacedBy;
      replacedBy = null;
      return `frame:${frame}`;
    }
    const failedFrame = root()?.querySelector("turbo-frame[data-prova-failed]");
    if (failedFrame) return `frame:${failedFrame.id} ${failedFrame.src}`;
    if (!canCheckControllers() && root()?.querySelector("[data-controller]")) return "window.Stimulus";
    return null;
  }

  // An Action Cable connection keeps the user who opened it.
  const sockets = [];
  // Subscriptions that Action Cable rejected, and whether it refused the connection.
  const rejected = new Set();
  let refused = false;
  // Prova answers the visit of a page refresh with what mount rendered.
  let refreshed = false;
  // Turbo ignores a stream without an element to change. An earlier stream in the same response can still add it.
  let lost = [];
  const hasTarget = (stream) => !!(stream.target ? document.getElementById(stream.target) : document.querySelector(stream.targets || "*"));
  document.addEventListener("turbo:before-stream-render", ({ target }) => {
    if (root() && target.getAttribute("action") === "refresh") refreshed = true;
    if (/^(append|prepend|replace|update|remove|before|after)$/.test(target.getAttribute("action")) && !hasTarget(target)) lost.push(target);
  });
  const watchRejections = ({ data }) => {
    if (typeof data !== "string" || !data.includes("reject_subscription") && !data.includes("disconnect")) return;
    try {
      const { type, identifier, reconnect } = JSON.parse(data);
      if (type === "reject_subscription") rejected.add(identifier);
      if (type === "disconnect" && reconnect === false) refused = true;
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

  window.EventSource = new Proxy(window.EventSource, {
    construct(...args) {
      const source = Reflect.construct(...args);
      sockets.push(source);
      return source;
    },
  });

  // Timers and animation frames that the page waits for. One that is left would run in the next test.
  // Remove each with a callback of its own, because wrapping the original shows in the stack of its errors.
  const timers = new Set();
  const frames = new Set();
  const nextFrame = window.requestAnimationFrame.bind(window);
  const watchCalls = (name, called, owner = window) => {
    owner[name] = new Proxy(owner[name], {
      apply(target, self, args) {
        const result = Reflect.apply(target, self, args);
        called(result, args, self);
        return result;
      },
    });
  };
  watchCalls("setTimeout", (id, [, ms]) => { timers.add(id); delay(() => timers.delete(id), ms); });
  watchCalls("setInterval", (id) => timers.add(id));
  // The browser accepts the ID of an interval in clearTimeout too.
  for (const name of ["clearTimeout", "clearInterval"]) watchCalls(name, (_result, [id]) => timers.delete(Number(id)));
  watchCalls("requestAnimationFrame", (id) => { frames.add(id); nextFrame(() => frames.delete(id)); });
  watchCalls("cancelAnimationFrame", (_result, [id]) => frames.delete(Number(id)));
  // WebKit does not have this one.
  const whenIdle = window.requestIdleCallback?.bind(window);
  const cancelIdle = window.cancelIdleCallback?.bind(window);
  const idle = new Set();
  if (whenIdle) {
    // A busy Chromium can run a later callback first, so another one does not tell that this one ran.
    window.requestIdleCallback = new Proxy(window.requestIdleCallback, {
      apply(target, self, [callback, ...options]) {
        const run = (deadline) => { idle.delete(id); return callback(deadline); };
        const id = Reflect.apply(target, self, [typeof callback === "function" ? run : callback, ...options]);
        idle.add(id);
        return id;
      },
    });
    watchCalls("cancelIdleCallback", (_result, [id]) => idle.delete(Number(id)));
  }

  const cancelWork = () => {
    const late = timers.size + frames.size + idle.size > 0;
    timers.forEach(clear);
    frames.forEach(cancelFrame);
    for (const id of idle) cancelIdle(id);
    return late;
  };

  // Code that still looks for the component after the test, such as an observer or a worker, is not at fault.
  let ended = false;
  for (const type of ["error", "unhandledrejection"]) {
    window.addEventListener(type, (event) => { if (ended) event.preventDefault(); });
  }

  // Windows that the page opens. The browser reports them later.
  let opened = 0;
  const activations = [];
  const elsewhere = (target) => target && !/^_(self|parent|top)$/i.test(target);
  watchCalls("open", (_result, [, target = "_blank"]) => { if (elsewhere(target)) opened += 1; });
  window.addEventListener("click", (event) => {
    const link = event.composedPath().find((el) => el.matches?.("a[href], area[href]"));
    if (link && (elsewhere(link.target) || event.ctrlKey || event.metaKey || event.shiftKey)) activations.push(event);
  }, true);
  // These have no event that reaches the window.
  watchCalls("submit", (_result, _args, form) => { if (elsewhere(form.target)) opened += 1; }, HTMLFormElement.prototype);
  watchCalls("click", (_result, _args, el) => {
    if (!el.isConnected && el.href && elsewhere(el.target)) opened += 1;
  }, HTMLElement.prototype);
  window.addEventListener("submit", (event) => {
    if (elsewhere(event.submitter?.formTarget || event.target.target)) activations.push(event);
  }, true);

  // caches and serviceWorker are missing on insecure origins.
  // A page such as about:blank has no storage, and Chromium reports an error there that nobody can catch.
  const hasLeftovers = () => self.origin !== "null" && Promise.all([
    indexedDB.databases(),
    window.caches?.keys() ?? [],
    navigator.serviceWorker?.getRegistrations() ?? [],
  ]).then((lists) => lists.some((list) => list.length > 0), () => false);

  // What a test can change outside the content of #prova-root.
  const fields = () => [...document.querySelectorAll("input, textarea, select")].filter((el) => !root()?.contains(el));
  const attributes = (el) => [...el.attributes].map(({ name, value }) => `${name}=${value}`).join("\n");
  const surroundings = () => [
    document.title, attributes(document.documentElement), attributes(document.body), document.documentElement.childElementCount,
    ...[...document.body.childNodes].map((node) => (node === root() ? attributes(node) : node.outerHTML ?? node.data)),
    ...fields().map((el) => `${el.value} ${el.checked}`),
    ...[document.documentElement, ...document.body.querySelectorAll("*")].filter((el) => el.scrollTop || el.scrollLeft)
      .map((el) => `${el.scrollTop} ${el.scrollLeft}`),
  ].join("\n");
  // Code that waits for a response, the next frame or an idle moment still needs the component.
  // A window in the background has no frames.
  const finishWork = async (deadline) => {
    while (pending > 0 && !leaving && now() < deadline) await tick();
    if (leaving) return false;
    const transition = document.activeViewTransition;
    if (transition) {
      await Promise.race([transition.ready.catch(() => {}), tick(100)]);
      // The animation covers the page.
      transition.skipTransition();
    }
    await tick();
    for (let i = 0; i < 3 && frames.size > 0; i++) await Promise.race([new Promise(nextFrame), tick(50)]);
    if (idle.size > 0) await Promise.race([new Promise(whenIdle), tick(50)]);
    // A counter or an animation never ends, and a busy page may not have an idle moment.
    return cancelWork();
  };
  const focused = () => ![null, document.body].includes(document.activeElement) && !document.activeElement.autofocus;
  // A page runs a script that declares a constant, a class or a custom element only once.
  let scripted = false;
  let missed;
  let original;
  window.addEventListener("load", () => {
    original = surroundings();
    // The app started these itself, and would do it again on a new page.
    timers.clear();
    frames.clear();
  });

  // While it parses a page, the browser waits for style sheets and for each script file before it runs the next script,
  // and runs modules last. In a fragment, it does not.
  const isAsync = ({ attributes }) => !!attributes.async;
  const isLate = ({ src, type, defer }) => type === "module" || (src && defer);
  const waitsFor = (script) => script.src && !isLate(script) && !isAsync(script);
  // An inline module has no event for its end. Modules run in order, so the next one tells. Only Firefox does not keep it.
  const addEnd = (script) => {
    if (script.type !== "module" || script.src || isAsync(script) || !script.text.includes("import")) return [script];
    script.async = false;
    const end = Object.assign(document.createElement("script"), { type: "module", async: false, nonce: script.nonce, src: EMPTY });
    for (const type of ["load", "error"]) end.addEventListener(type, () => end.remove());
    script.after(end);
    return [script, end];
  };
  // Shows the content and runs its scripts. Resolves to a file that takes too long.
  const show = async (el, content, given, timeout) => {
    const scripts = given.flatMap(addEnd);
    const sheets = [...content.querySelectorAll("link[rel~=stylesheet][href]:not([disabled]), style")].filter(({ href, textContent }) => href || textContent.includes("@import"));
    const loading = new Set([...sheets, ...scripts.filter(({ src }) => src)]);
    for (const file of loading) for (const type of ["load", "error"]) file.addEventListener(type, () => loading.delete(file));
    const inOrder = sheets.length > 0 || scripts.some(waitsFor) ? scripts.filter((script) => !isAsync(script)) : [];
    const held = [...inOrder.filter((script) => !isLate(script)), ...inOrder.filter(isLate)].map((script) => {
      const place = document.createComment("");
      script.replaceWith(place);
      return { script, place };
    });
    const deadline = now() + timeout;
    let late;
    const loaded = async (files) => {
      while ((late = leaving ? null : files.find((file) => loading.has(file) && file.isConnected))) {
        if (now() >= deadline) return false;
        await tick(2);
      }
      return !leaving;
    };
    el.replaceChildren(content);
    if (!await loaded(sheets)) return late;
    for (const { script, place } of held) {
      if (place.isConnected) place.replaceWith(script);
      if (waitsFor(script) && !await loaded([script])) return late;
    }
    await loaded([...loading]);
    return late;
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
      rejected.clear();
      refused = refreshed = false;
      lost = [];
      const range = document.createRange();
      const [, first] = html.match(/^(?:\s|<!--[^]*?-->)*<(\w+)/) || [];
      const parent = TABLE_PARENTS[first?.toLowerCase()];
      if (parent) range.selectNodeContents(document.createElement(parent));
      const content = range.createContextualFragment(html);
      const scripts = [...content.querySelectorAll("script")].filter(({ type }) => /^$|javascript|module/.test(type));
      scripted ||= scripts.length > 0;
      missed = scripts.map(({ text }) => !text.includes("readyState") && text.match(/DOMContentLoaded|turbo:load/)?.[0]).find(Boolean);
      attachShadowRoots(content);
      const late = await show(el, content, scripts, options.timeout);
      const unsettled = late ? late.src?.replace(EMPTY, "an inline module") || late.href || "a style sheet" : await settle(options.timeout);
      // The browser only does this once for each page.
      for (const field of el.querySelectorAll("[autofocus]")) {
        if (document.activeElement !== document.body) break;
        field.focus();
      }
      return unsettled;
    },
    animating: () => frames.size > 0,
    opened() {
      const count = opened + activations.splice(0).filter((event) => !event.defaultPrevented).length;
      opened = 0;
      return count;
    },
    // Resolves to "leaving" if the browser can still open another document here,
    // to "leftovers" if the test left data that only a new context removes,
    // or to "changed" if loading the harness again is enough.
    async reset() {
      const deadline = now() + 100;
      // The callback of a request can still start a navigation after the request ends.
      // The server can still run the callbacks of a closed connection.
      let changed = scripted || pending > 0 || sockets.length > 0;
      changed = await finishWork(deadline) || changed;
      const el = root();
      // This page closes if a request is still running. Until then, its callback can need the component.
      if (el && pending === 0) {
        el.replaceChildren();
        ended = true;
      }
      // Stimulus calls disconnect after this. It can write to the storage.
      await null;
      changed ||= focused() || !!document.fullscreenElement || surroundings() !== original;
      window.name = "";
      try { localStorage.clear(); sessionStorage.clear(); } catch (_) { /* 権限のないページ */ }
      const leftovers = hasLeftovers();
      do await tick(); while ((pending > 0 || visiting) && now() < deadline);
      await tick();
      if (leaving || visiting || pending > 0 || document.documentElement.hasAttribute("aria-busy")) return "leaving";
      if (!el && document.readyState !== "complete") return "leaving";
      if (await leftovers) return "leftovers";
      if (!changed && el && timers.size === 0 && frames.size === 0) {
        ended = false;
        return null;
      }

      // A timer that opens a dialog now would block the next page.
      cancelWork();
      return "changed";
    },
    settle,
    // Action Cable closes these without an error on the page.
    notes: () => [
      ...(missed ? [`The script of the component waits for ${missed}, which the page fired before mount. Use mount with navigate: true`] : []),
      ...(refused ? ["The app refused the Action Cable connection. If it needs a user, sign in before mount"] : []),
      ...(refreshed ? ["A page refresh brought back what mount rendered. To see new data, open a page of the app with page.goto"] : []),
      ...lost.filter((stream) => !hasTarget(stream)).slice(0, 3).map(({ action, target, targets }) =>
        `Turbo Stream ${action} found no element with ${target ? `the id ${JSON.stringify(target)}` : `the selector ${JSON.stringify(targets)}`}`),
      ...[...new Set(root() ? pendingControllers(root()) : [])].map((id) =>
        `Stimulus connected no controller named ${JSON.stringify(id)}. Check the name in the HTML and that the app registers it`),
      ...[...rejected].map((identifier) => `Action Cable rejected the subscription to ${JSON.parse(identifier).channel}`),
    ],
    flush: async () => {
      const deadline = now() + 100;
      do await tick(); while (pending > 0 && now() < deadline);
    },
    async renderStream(html, timeout) {
      if (!window.Turbo) throw new Error("prova: window.Turbo is not available");
      window.Turbo.renderStreamMessage(html);
      return settle(timeout);
    },
  };
})();
