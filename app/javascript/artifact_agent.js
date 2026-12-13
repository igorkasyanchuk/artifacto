// Injected at the top of every served artifact. Two things live here:
//
// - The artifact side of the comment channel: it reports where the reader
//   clicked, and it resolves stored anchors back to live elements so the wrapper
//   can draw pins over the frame. It never receives a comment body — text stays
//   on the app origin.
// - window.artifacto, the state SDK: what the reader does on the page is saved
//   beside the artifact and handed back on the next visit. See the state section.
(function () {
  var PARENT_ORIGIN = "__PARENT_ORIGIN__";

  function send(message) {
    if (window.parent === window) return;
    window.parent.postMessage(message, PARENT_ORIGIN);
  }

  // Stable-ish path: nth-of-type chain up to <body>. Paired with a text quote on
  // the server side, so an edit that breaks the selector can still re-anchor.
  function cssPath(el) {
    var parts = [];
    while (el && el.nodeType === 1 && el !== document.body) {
      var name = el.nodeName.toLowerCase();
      var parent = el.parentNode;
      if (parent) {
        var siblings = [];
        for (var i = 0; i < parent.children.length; i++) {
          if (parent.children[i].nodeName === el.nodeName) siblings.push(parent.children[i]);
        }
        if (siblings.length > 1) name += ":nth-of-type(" + (siblings.indexOf(el) + 1) + ")";
      }
      parts.unshift(name);
      el = parent;
    }
    return "body" + (parts.length ? " > " + parts.join(" > ") : "");
  }

  var commentMode = false;
  var anchors = [];

  // The hook runs at the top of <head>, ahead of the page it serves. Parsed means
  // DOMContentLoaded, not readyState "interactive": deferred and inline module
  // scripts run between the two, and that is where an artifact's listeners and
  // late content come from. What waits for it runs in this one listener, so no
  // mutation callback can slip in between.
  var parsed = document.readyState !== "loading";
  var onParsed = [];

  function whenParsed(fn) {
    if (parsed) fn();
    else onParsed.push(fn);
  }

  document.addEventListener("DOMContentLoaded", function () {
    parsed = true;
    var waiting = onParsed;
    onParsed = [];
    for (var i = 0; i < waiting.length; i++) {
      try { waiting[i](); } catch (e) { console.error(e); }
    }
    // Anchors that came while the body was still arriving were left alone:
    // resolved against half a page, one could settle on the wrong element for
    // good, since only a missing anchor is ever looked for again.
    if (anchors.length) {
      resolveAll(false);
      report();
    }
  });

  function onClick(event) {
    if (!commentMode) return;
    event.preventDefault();
    event.stopPropagation();
    var el = event.target;
    // Where in the element the click landed, as a fraction of its box. The
    // selector alone only ever points at a top-left corner, which is the wrong
    // place for anything big — click the middle of a page and the anchor is
    // <body>, whose corner is the corner of the page. Stored as a fraction, not
    // pixels, so it still means the same spot at another window width.
    var rect = el.getBoundingClientRect();
    send({
      type: "artifacto:anchor",
      selector: cssPath(el),
      quote: (el.textContent || "").trim().slice(0, 200),
      fx: rect.width ? (event.clientX - rect.left) / rect.width : 0,
      fy: rect.height ? (event.clientY - rect.top) / rect.height : 0,
      x: event.clientX,
      y: event.clientY
    });
  }

  function norm(text) {
    return (text || "").replace(/\s+/g, " ").trim();
  }

  function needleFor(anchor) {
    return norm(anchor.quote).slice(0, 60);
  }

  // textContent happily returns the source of a <script>, and an artifact whose
  // script builds the page contains the very text the reader quoted from it —
  // so a quote search over textContent finds the script tag, or <body> through
  // it. Neither is where the reader pointed, and a <script> has no box at all.
  var UNRENDERED = { SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, TEMPLATE: 1, TITLE: 1 };

  function renderedText(el) {
    var out = "";
    for (var i = 0; i < el.childNodes.length; i++) {
      var node = el.childNodes[i];
      if (node.nodeType === 3) out += node.nodeValue;
      else if (node.nodeType === 1 && !UNRENDERED[node.nodeName]) out += renderedText(node);
    }
    return out;
  }

  function says(el, needle) {
    return !needle || norm(renderedText(el)).indexOf(needle) !== -1;
  }

  // An anchor is only really placed if it points at something with a box: a
  // resolve that landed on an invisible element has to stay retryable.
  function anchored(anchor) {
    if (!anchor.el || !anchor.el.isConnected) return false;

    var rect = anchor.el.getBoundingClientRect();
    return rect.width > 0 || rect.height > 0;
  }

  // A PUT replaces the whole body, so an nth-of-type chain written against the
  // old markup will usually miss. The quote is the fallback: find the deepest
  // element still containing that text. Document order puts children after
  // their parents, so the last match is the deepest one.
  function findByQuote(needle) {
    if (!needle) return null;
    var all = document.body ? document.body.querySelectorAll("*") : [];
    var found = null;
    for (var i = 0; i < all.length; i++) {
      if (UNRENDERED[all[i].nodeName]) continue;
      if (norm(renderedText(all[i])).indexOf(needle) !== -1) found = all[i];
    }
    return found;
  }

  // Walks the document, so it runs when anchors arrive, when the page finishes
  // loading, or when a cached element has been torn out — never on scroll.
  // Caches its answer on the anchor as .el / .moved.
  function resolve(anchor) {
    var needle = needleFor(anchor);
    var el = null;
    try { el = document.querySelector(anchor.selector); } catch (e) { el = null; }

    // A selector that still resolves is not proof it resolves to the same thing:
    // insert one paragraph and body > p:nth-of-type(2) points at different text.
    // The quote is what decides, so it is checked even on the happy path.
    if (el && says(el, needle)) {
      anchor.el = el;
      anchor.moved = false;
      return;
    }

    var byQuote = findByQuote(needle);
    if (byQuote) {
      anchor.el = byQuote;
      anchor.moved = true;
      return;
    }

    // Selector still hits, but what it said is nowhere in the page any more.
    // Keep the spot, stop claiming it is the same content.
    anchor.el = el || null;
    anchor.moved = true;
  }

  function resolveAll(onlyMissing) {
    for (var i = 0; i < anchors.length; i++) {
      if (!onlyMissing || !anchored(anchors[i])) resolve(anchors[i]);
    }
  }

  // revealed names the anchor a reveal just scrolled to, so the wrapper can tell
  // this report from one a scroll queued before the reveal arrived.
  function report(revealed) {
    var positions = [];
    for (var i = 0; i < anchors.length; i++) {
      var anchor = anchors[i];

      // Scroll drives this every frame, so the common path must not do more than
      // measure. Only an element that has left the document costs a re-resolve.
      if (anchor.el && !anchor.el.isConnected) resolve(anchor);

      if (!anchor.el) {
        positions.push({ key: anchor.key, found: false });
        continue;
      }

      var rect = anchor.el.getBoundingClientRect();
      positions.push({
        key: anchor.key,
        found: true,
        moved: !!anchor.moved,
        x: rect.left,
        y: rect.top,
        width: rect.width,
        height: rect.height
      });
    }
    send({ type: "artifacto:positions", positions: positions, revealed: revealed });
  }

  var retryTimer = null;

  // An anchor that resolved to nothing has no element, so the isConnected check
  // in report() can never bring it back. Content that shows up later — a script
  // that renders after load, a tab panel swapped back in — is a DOM mutation, so
  // that is what schedules the retry. Throttled, and skipped outright once every
  // anchor has an element, so a chatty artifact cannot drag the scan back into
  // the hot path.
  function scheduleRetry() {
    if (retryTimer || !parsed) return;

    var missing = false;
    for (var i = 0; i < anchors.length; i++) {
      if (!anchored(anchors[i])) { missing = true; break; }
    }
    if (!missing) return;

    retryTimer = window.setTimeout(function () {
      retryTimer = null;
      resolveAll(true);
      report();
    }, 500);
  }

  var pending = false;

  function scheduleReport() {
    if (pending || !anchors.length || !parsed) return;
    pending = true;
    window.requestAnimationFrame(function () {
      pending = false;
      report();
    });
  }

  // A speech bubble, because a crosshair says "precision" and this is a comment.
  // Fixed colours and a white outline for the same reason the pins have them: the
  // artifact's own background is not ours to know. Percent-encoded whole, so the
  // url() needs no quotes and this stays one plain string. Hotspot is the tail
  // tip, which is the point the click actually lands on. crosshair is the
  // fallback for a browser that refuses the image.
  var COMMENT_CURSOR = "url(data:image/svg+xml,%3Csvg%20xmlns=%27http://www.w3.org/2000/svg%27" +
    "%20width=%2728%27%20height=%2728%27%3E%3Cpath%20d=%27M3%203h22v16H14l-6%206v-6H3z%27" +
    "%20fill=%27%230a0c0b%27%20stroke=%27%237ee081%27%20stroke-width=%272%27" +
    "%20stroke-linejoin=%27round%27/%3E%3C/svg%3E) 8 25, crosshair";

  // In comment mode the element under the pointer gets an outline, so the reader
  // sees what a click would anchor to before making it. Written to the element's
  // own style and put back exactly as found; attributes are not observed below,
  // so this never counts as a mutation.
  var hovered = null;
  var saved = null;

  function highlight(el) {
    if (hovered) {
      hovered.style.outline = saved[0];
      hovered.style.outlineOffset = saved[1];
    }
    hovered = el && el.style ? el : null;
    if (!hovered) return;

    saved = [hovered.style.outline, hovered.style.outlineOffset];
    hovered.style.outline = "2px dashed #7ee081";
    hovered.style.outlineOffset = "2px";
  }

  document.addEventListener("mouseover", function (event) {
    if (commentMode) highlight(event.target);
  }, true);

  // Leaving the frame for the bar or the thread panel is not a target any more.
  document.documentElement.addEventListener("mouseleave", function () {
    highlight(null);
  });

  window.addEventListener("message", function (event) {
    if (event.source !== window.parent) return;
    var data = event.data;
    if (!data || typeof data.type !== "string") return;

    if (data.type === "artifacto:mode") {
      commentMode = !!data.comment;
      document.documentElement.style.cursor = commentMode ? COMMENT_CURSOR : "";
      if (!commentMode) highlight(null);
    } else if (data.type === "artifacto:anchors") {
      anchors = Array.isArray(data.anchors) ? data.anchors : [];
      // Still parsing: the DOMContentLoaded listener above resolves them.
      if (parsed) {
        resolveAll(false);
        report();
      }
    } else if (data.type === "artifacto:reveal") {
      reveal(data.key, data.fy);
    } else if (data.type === "artifacto:state") {
      receive(data.state);
    }
  });

  // A thread picked from the side panel: bring its spot into view. The recorded
  // point decides, not the element — an element taller than the window, <body>
  // above all, centred on its own middle is nowhere near what was commented on.
  // Instant, so the report right after measures where the pin ends up rather
  // than wherever an artifact's smooth scrolling happens to be mid-way.
  function reveal(key, fy) {
    var anchor = null;
    for (var i = 0; i < anchors.length; i++) {
      if (anchors[i].key === key) anchor = anchors[i];
    }
    if (anchor && !anchored(anchor)) resolve(anchor);

    // A browser that rejects behavior "instant" throws here; the report still
    // has to go out, or the thread never learns where its pin went.
    try {
      if (anchor && anchored(anchor)) bringIntoView(anchor.el, fy);
    } finally {
      report(key);
    }
  }

  function bringIntoView(el, fy) {
    var rect = el.getBoundingClientRect();
    // No recorded point means the pin sits on the element's top corner, so
    // that corner is what has to come into view.
    var point = typeof fy === "number" ? fy : 0;
    if (rect.height > window.innerHeight) {
      window.scrollBy({ top: rect.top + point * rect.height - window.innerHeight / 2, behavior: "instant" });
    } else {
      el.scrollIntoView({ block: "center", inline: "nearest", behavior: "instant" });
    }
  }

  document.addEventListener("click", onClick, true);
  window.addEventListener("scroll", scheduleReport, true);
  window.addEventListener("resize", scheduleReport);

  // Content that only exists once images and deferred scripts have run can turn
  // a missed anchor into a hit.
  window.addEventListener("load", function () {
    if (!anchors.length) return;
    resolveAll(true);
    report();
  });

  // A mutation can do two things to an anchor: turn a miss into a hit (content
  // that renders late), and move one that was already placed. Both need an
  // answer, and both are throttled — the retry to 500ms, the re-measure to a
  // frame — so an artifact that animates its own DOM costs no more than a scroll.
  if (window.MutationObserver) {
    new MutationObserver(function (records) {
      // A <select> filled by script after the restore has only now got the
      // option its stored value names, so it is restored again.
      for (var i = 0; i < records.length; i++) {
        var select = records[i].target.closest && records[i].target.closest("select");
        if (select) applied.delete(select);
      }
      scheduleRetry();
      scheduleReport();
      bind(false);
    }).observe(document.documentElement, { childList: true, subtree: true, characterData: true });
  }
  // ---- State: window.artifacto ----------------------------------------------
  //
  // What the reader does on the page — a ticked box, a picked option, a typed
  // note — saved on the server beside the artifact, so a reload, the next reader
  // and the next PUT of the page all start from it. The frame cannot reach the
  // network, so it all goes through the wrapper: it hands over the stored state
  // when this script says it is ready, and saves each change reported back.
  //
  // Two ways in. Declarative: data-artifacto="key" on an input, select, textarea
  // or <details>, and the control is restored and saved with no script at all.
  // Programmatic: artifacto.get / set / all / onChange / ready, for anything a
  // control does not cover.

  var BOUND = "[data-artifacto]";
  var TYPING_MS = 400;

  var state = {};
  var unsent = {};  // changes not yet handed to the wrapper; null removes a key
  var synced = false;
  var listeners = [];
  var flushTimer = null;
  var applying = false;
  var applied = new WeakSet();
  var echoed = null;  // keys whose restore fired events this turn
  var gaveUp = false;  // ready resolved on the timeout, before the state came
  var guessed = {};  // keys a script set from that stand-in empty state
  var resolveReady;
  var ready = new Promise(function (resolve) { resolveReady = resolve; });

  // Every value crosses as JSON, so what is stored is exactly what a reload
  // hands back, and nothing the artifact holds aliases what is stored.
  function copy(value) {
    return value === undefined ? undefined : JSON.parse(JSON.stringify(value));
  }

  // Postgres cannot store a NUL in jsonb, so the server refuses any batch that
  // carries one — and every other change sent with it.
  function hasNul(value) {
    if (typeof value === "string") return value.indexOf("\u0000") !== -1;
    if (!value || typeof value !== "object") return false;
    for (var k in value) {
      if (hasNul(k) || hasNul(value[k])) return true;
    }
    return false;
  }

  function same(a, b) {
    return JSON.stringify(a) === JSON.stringify(b);
  }

  function has(key) {
    return Object.prototype.hasOwnProperty.call(state, key);
  }

  function hasParent() {
    return window.parent !== window;
  }

  function emit() {
    var snapshot = copy(state);
    // The list as it stands: a listener that unsubscribes replaces it, and
    // walking the new one would skip whichever listener came next.
    var current = listeners;
    for (var i = 0; i < current.length; i++) {
      try { current[i](snapshot); } catch (e) { console.error(e); }
    }
  }

  // source is the control the reader just used, if any.
  function write(key, value, delay, source) {
    key = String(key);
    // The server refuses a whole batch over one bad key, so it stops here.
    if (!key || key.length > 200) {
      console.error("artifacto: a key is 1 to 200 characters, not " + JSON.stringify(key));
      return;
    }
    value = copy(value);
    if (value === undefined) value = null;
    if (hasNul(key) || hasNul(value)) {
      console.error("artifacto: a key or value cannot hold a NUL character, not saved: " + JSON.stringify(key));
      return;
    }
    if (same(has(key) ? state[key] : null, value)) {
      // A tick or a pick fires input and then change, and a text field's change
      // is its blur: either way the wait for a pause is over.
      if (flushTimer && !delay) {
        clearTimeout(flushTimer);
        flushTimer = setTimeout(flush, 0);
      }
      return;
    }

    if (value === null) delete state[key];
    else state[key] = value;
    unsent[key] = value;
    if (gaveUp && !synced && !source) guessed[key] = true;

    clearTimeout(flushTimer);
    flushTimer = setTimeout(flush, delay);
    // Not back into the control being typed in: a number field showing "-0"
    // would be rewritten to "0" under the reader's cursor.
    applyKey(key, source);
    emit();
  }

  // Held until the wrapper has answered: a change made before then is merged
  // over the stored state when it arrives, and sent with it.
  function flush() {
    flushTimer = null;
    if (!synced || !hasParent() || !Object.keys(unsent).length) return;

    send({ type: "artifacto:state:set", patch: unsent });
    unsent = {};
  }

  // Only the first answer counts. The wrapper sends the state more than once to
  // be sure one arrives, and a later copy would undo whatever the reader did in
  // between.
  function receive(stored) {
    if (synced) return;
    synced = true;

    state = stored && typeof stored === "object" && !Array.isArray(stored) ? stored : {};
    for (var key in unsent) {
      // Set by script after ready gave up and resolved empty: a default written
      // over a state it never saw, so what is stored wins.
      if (guessed[key] && has(key)) {
        delete unsent[key];
        continue;
      }
      if (unsent[key] === null) delete state[key];
      else state[key] = unsent[key];
    }
    flush();
    whenParsed(function () {
      bind(true);
      emit();
      resolveReady(copy(state));
    });
  }

  // ---- Controls

  function kind(el) {
    if (el.nodeName === "DETAILS") return "details";
    if (el.nodeName === "SELECT") return el.multiple ? "multiple" : "text";
    var type = (el.type || "").toLowerCase();
    if (type === "checkbox") return el.hasAttribute("value") ? "set" : "checkbox";
    if (type === "radio") return "radio";
    if (type === "number" || type === "range") return "number";
    if (type === "file") return null;
    return "text";
  }

  // What a control says, as the JSON type that fits it. Checkboxes that share a
  // key and carry a value attribute are a set: an array of the ticked values.
  function readControl(el, key) {
    switch (kind(el)) {
      case "details": return el.open;
      case "checkbox": return el.checked;
      case "set":
        var list = (Array.isArray(state[key]) ? state[key] : []).filter(function (v) { return v !== el.value; });
        if (el.checked) list.push(el.value);
        return list;
      case "radio": return el.checked ? el.value : undefined;
      case "multiple": return [].map.call(el.selectedOptions, function (option) { return option.value; });
      case "number": return el.value === "" ? null : Number(el.value);
      case "text": return el.value;
      default: return undefined;
    }
  }

  // What the page itself says for a control, in the shape it is stored in: what
  // a key that has just been removed puts back, as a form reset would.
  function authored(el, mode) {
    if (mode === "details") return el.open;
    if (mode === "checkbox") return el.defaultChecked;
    if (mode === "set") return el.defaultChecked ? [ el.value ] : [];
    if (mode === "radio") return el.defaultChecked ? el.value : null;
    if (el.nodeName !== "SELECT") return el.defaultValue;

    var picked = [].filter.call(el.options, function (option) { return option.defaultSelected; })
      .map(function (option) { return option.value; });
    if (mode === "multiple") return picked;
    return picked.length ? picked[picked.length - 1] : el.options.length ? el.options[0].value : "";
  }

  // Puts a stored value back into a control, and fires the events a reader's
  // own change would have, so the artifact's listeners (a "3 of 10 done"
  // counter) catch up. onControl ignores those events: a stored value the page
  // cannot show — an option a later version dropped — must stay stored, not be
  // overwritten by whatever the control fell back to.
  //
  // reset: the key may just have been removed, and the control goes back to
  // what the page wrote. Without it a key never stored leaves the control alone.
  function applyControl(el, quiet, reset) {
    var key = el.getAttribute("data-artifacto");
    if (!has(key) && !reset) return;

    var mode = kind(el);
    var value = has(key) ? state[key] : authored(el, mode);
    var changed = false;

    if (mode === "details") {
      // Setting open fires toggle on its own.
      el.open = !!value;
      return;
    } else if (mode === "checkbox" || mode === "set" || mode === "radio") {
      var checked = mode === "checkbox" ? !!value
        : mode === "set" ? Array.isArray(value) && value.indexOf(el.value) !== -1
        : value === el.value;
      changed = el.checked !== checked;
      el.checked = checked;
      // A radio that is switched off by another fires nothing natively either.
      if (mode === "radio" && !checked) changed = false;
    } else if (mode === "multiple") {
      var values = Array.isArray(value) ? value.map(String) : [];
      for (var i = 0; i < el.options.length; i++) {
        var selected = values.indexOf(el.options[i].value) !== -1;
        if (el.options[i].selected !== selected) changed = true;
        el.options[i].selected = selected;
      }
    } else if (mode) {
      var text = value == null ? "" : String(value);
      changed = el.value !== text;
      if (changed) el.value = text;
    }

    if (!changed) return;
    // An artifact that redraws its controls on change gets fresh ones, which the
    // observer restores, which fires change again, forever. The first restore of
    // a key in a turn is the catch-up; one the observer brings after it is that
    // echo, and is put back without events. The members of a set or a radio
    // group share a key, so for them it is the key and the value: each member
    // restored is its own catch-up, not an echo of the first.
    var echo = mode === "set" || mode === "radio" ? key + "\u0000" + el.value : key;
    if (quiet && echoed && echoed.has(echo)) return;
    if (!echoed) {
      echoed = new Set();
      setTimeout(function () { echoed = null; }, 0);
    }
    echoed.add(echo);

    // Saved and put back, not cleared: a listener can restore another control
    // while this one is still dispatching.
    var was = applying;
    applying = true;
    try {
      el.dispatchEvent(new Event("input", { bubbles: true }));
      el.dispatchEvent(new Event("change", { bubbles: true }));
    } finally {
      applying = was;
    }
  }

  function applyEach(elements, quiet, reset) {
    for (var i = 0; i < elements.length; i++) {
      applied.add(elements[i]);
      // One odd control must not stop the rest being restored.
      try { applyControl(elements[i], quiet, reset); } catch (e) { console.error(e); }
    }
  }

  function applyKey(key, except) {
    if (!synced) return;
    var elements = document.querySelectorAll("[data-artifacto=\"" + CSS.escape(key) + "\"]");
    applyEach([].filter.call(elements, function (el) { return el !== except; }), false, true);
  }

  // Restores every bound control once, and then any the artifact adds later —
  // the mutation observer above calls this. Not while the document is still
  // parsing: a <select> arrives before its options.
  function bind(all) {
    if (!synced || !parsed) return;
    if (all) applied = new WeakSet();

    var fresh = [];
    var elements = document.querySelectorAll(BOUND);
    for (var i = 0; i < elements.length; i++) {
      if (!applied.has(elements[i])) fresh.push(elements[i]);
    }
    applyEach(fresh, !all);
  }

  // Typing is saved once the reader pauses; a click, a pick or a blur at once.
  function onControl(event) {
    var el = event.target;
    if (applying || !el || !el.hasAttribute || !el.hasAttribute("data-artifacto")) return;
    // The parser fires toggle for a <details open> before its stored state is
    // put back; taken as the reader's, it would reopen the section on every
    // visit. Only a control that has been restored speaks for the reader.
    if (event.type === "toggle" && !applied.has(el)) return;

    var key = el.getAttribute("data-artifacto");
    var value = readControl(el, key);
    if (value === undefined) return;

    write(key, value, event.type === "input" ? TYPING_MS : 0, el);
  }

  document.addEventListener("input", onControl, true);
  document.addEventListener("change", onControl, true);
  // toggle does not bubble; capture still sees it.
  document.addEventListener("toggle", onControl, true);

  // A reader closing the tab right after a click: hand over what is waiting.
  window.addEventListener("pagehide", flush);

  window.artifacto = {
    // Resolves with the stored state once it has arrived and the page has
    // parsed. Unframed (the raw URL opened directly), there is no wrapper to ask:
    // it resolves empty and changes stay in memory.
    ready: ready,
    get: function (key, fallback) {
      key = String(key);
      return has(key) ? copy(state[key]) : fallback;
    },
    // Any JSON value. null or undefined removes the key.
    set: function (key, value) { write(key, value, 0); },
    all: function () { return copy(state); },
    // fn(state) once the stored state arrives, then after every change.
    // Returns a function that unsubscribes.
    onChange: function (fn) {
      listeners.push(fn);
      return function () { listeners = listeners.filter(function (f) { return f !== fn; }); };
    }
  };

  if (!hasParent()) {
    receive({});
  } else {
    // A wrapper that never answers must not leave the page waiting forever on
    // ready. A late answer still lands: onChange hears it again.
    setTimeout(function () {
      whenParsed(function () {
        if (synced) return;
        gaveUp = true;
        emit();
        resolveReady(copy(state));
      });
    }, 3000);
  }

  send({ type: "artifacto:ready" });
})();
