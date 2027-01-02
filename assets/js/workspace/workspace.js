// A workspace live (`Workspace.Page`; docs/client.md): its own socket and
// two channels -- `<topic>:lobby` (a line per message anywhere in the
// workspace, for the list's unread counts) and `<topic>:t:<thread>` (the
// open thread's messages, card answers, status, renames, reactions and who
// is typing), where `<topic>` is the workspace's `w:<workspace id>` --
// relayed to Elm on one port, the reader's own typing sent up the thread's
// channel (`workspaceTyping`), plus the thread pane's scrolling and the visual viewport (so the
// composer rides above an iPhone's keyboard).
//
// The bell in the bar (`Workspace.Bell`) listens to the same lobby on the
// same socket (`workspaceBell` with the topic, or null; its lines come back
// on `workspaceBellIn`, with the reader's own `read`); the socket closes
// only when neither the page nor the bell wants it. Another workspace's
// topic leaves the old one's channels first, so a page never hears a
// workspace it has left; signing out closes the page and the bell, and with
// them the socket.
//
// The account's own channel (`me`) is on the same socket while it is open:
// the server says there in which of the reader's workspaces their bell may
// have changed (`look`), and `News` asks; a (re)join says anything may have
// been missed.
//
// Joining is the server's decision: a browser without a role is refused
// as an unknown topic, and nothing here retries a refusal.
//
// The host passes Phoenix's `Socket` class in (`opts.Socket`), so this
// file imports nothing from npm and resolves from any directory.
import { installWorkspacePaste } from "./workspace_camera.js";
import { installWorkspaceViewer } from "./workspace_viewer.js";
import { installWorkspaceCharts } from "./workspace_chart.js";
import "./workspace_board.js";
import { installPersonHover } from "../person/hover.js";
import { backOnline, reconnectAfter } from "./reconnect.js";
import { brings, brought, byHand, caretShift, keyboardOn, returns } from "./workspace_field.js";

// installWorkspace(app, csrfToken, opts)
//
//   app        the Elm app (its `ports`)
//   csrfToken  the page's CSRF token; a newer one in the meta tag wins
//   opts.Socket        Phoenix's Socket class (required for live updates)
//   opts.socketPath    the socket's path ("/socket")
//   opts.socketParams  () => params for the socket's connect; by default
//                      { _csrf_token: <the current token> }
//   opts.echartsUrl    where the static copy of ECharts is served
//                      ("/vendor/echarts.esm.min.js"; docs/client.md)
//   opts.csrfMeta      where the current token lives
//                      ("meta[name='csrf-token']")
export const installWorkspace = (app, csrfToken, opts = {}) => {
  if (!app || !app.ports || !app.ports.workspaceOpen) return;
  installWorkspaceCharts({ echartsUrl: opts.echartsUrl || "/vendor/echarts.esm.min.js" });

  const {
    Socket,
    socketPath = "/socket",
    csrfMeta = "meta[name='csrf-token']",
  } = opts;

  let socket = null;
  let lobby = null;
  let topic = null;
  let thread = null;
  let threadId = 0;
  const send = (message) => app.ports.workspaceIn?.send(message);
  // A pasted picture the composer would refuse as it is, made into one it
  // takes (`workspace_camera.js`). Only the Workspace's own box: nothing
  // else on the site is listened to.
  installWorkspacePaste(send);
  // The image viewer's history entry: Back closes it (`workspace_viewer.js`).
  installWorkspaceViewer(app, send);
  const csrf = () => document.querySelector(csrfMeta)?.getAttribute("content") || csrfToken;
  const socketParams = opts.socketParams || (() => ({ _csrf_token: csrf() }));

  // A dropped file: a browser opens it and leaves the page. Where nothing
  // takes it (only a thread does, and a file field of its own) it is
  // refused, and the pointer says so.
  for (const type of ["dragover", "drop"])
    document.addEventListener(type, (e) => {
      if (e.defaultPrevented || ![...(e.dataTransfer?.types || [])].includes("Files")) return;
      if (e.target instanceof Element && e.target.closest("input[type=file]")) return;
      e.preventDefault();
      e.dataTransfer.dropEffect = "none";
    });

  // Enter sends on a desktop and is a new line on a touch screen (the
  // button sends there): the composer reads the main pointer from the root.
  const coarse = window.matchMedia ? window.matchMedia("(pointer: coarse)") : null;
  const markPointer = () => {
    document.documentElement.dataset.pointer = coarse && coarse.matches ? "coarse" : "fine";
  };
  markPointer();
  coarse?.addEventListener?.("change", () => { markPointer(); composerSeen(true); });

  // Who reacted, on a touch screen, where a chip's tip (the host's, on
  // hover and focus) never shows: a finger held on a reaction chip for
  // 450 ms tells the page (`react-who`, the chip and where it is), which
  // floats the names over it. Moving the finger first is a scroll and
  // cancels it; the click that follows the hold is swallowed (it never
  // toggles the reaction); the browser's own menu and selection stay off
  // the chip. A press anywhere but the list puts it away (`null`).
  const HOLD_MS = 450;
  const HOLD_SLOP = 10;
  let hold = null;
  let heldChip = null;
  let whoOpen = false;
  const chipOf = (e) => (e.target instanceof Element ? e.target.closest(".av-react[data-message]") : null);
  const letGo = () => {
    if (hold) clearTimeout(hold.timer);
    hold = null;
  };
  document.addEventListener("pointerdown", (e) => {
    if (whoOpen && !(e.target instanceof Element && e.target.closest("#av-who"))) {
      whoOpen = false;
      send({ type: "react-who", payload: null });
    }
    heldChip = null;
    const chip = chipOf(e);
    if (!chip || e.pointerType === "mouse") return;
    letGo();
    hold = {
      x: e.clientX,
      y: e.clientY,
      timer: setTimeout(() => {
        hold = null;
        heldChip = chip;
        whoOpen = true;
        const r = chip.getBoundingClientRect();
        send({
          type: "react-who",
          payload: { message_id: Number(chip.dataset.message), reaction: chip.dataset.reaction, x: r.left, right: r.right, top: r.top, bottom: r.bottom, vw: window.innerWidth },
        });
      }, HOLD_MS),
    };
  }, true);
  document.addEventListener("pointermove", (e) => {
    if (hold && Math.hypot(e.clientX - hold.x, e.clientY - hold.y) > HOLD_SLOP) letGo();
  }, true);
  document.addEventListener("pointerup", letGo, true);
  document.addEventListener("pointercancel", letGo, true);
  document.addEventListener("click", (e) => {
    if (heldChip && e.target instanceof Element && e.target.closest(".av-react") === heldChip) {
      e.preventDefault();
      e.stopPropagation();
    }
    heldChip = null;
  }, true);
  document.addEventListener("contextmenu", (e) => {
    if (chipOf(e)) e.preventDefault();
  }, true);

  // Whose picture or name the mouse is on, for their card.
  installPersonHover((payload) => send({ type: "person", payload }));

  // Whether this page is looked at, or how long ago it last was: what makes
  // its reader online to the people they share a workspace with
  // (docs/client.md, "Who is online"). Said up their own channel as that is
  // joined, or joined again, and as the tab is left or come back to; while
  // it only lies there nothing is sent.
  let account = null;
  const looking = () => document.visibilityState !== "hidden";
  let lookedAt = looking() ? Date.now() : null;
  const here = () => {
    if (account?.state !== "joined") return;
    account.push("here", looking() ? { looking: true } : { looking: false, ago: lookedAt === null ? null : Math.max(0, Date.now() - lookedAt) });
  };
  document.addEventListener("visibilitychange", () => {
    lookedAt = Date.now();
    here();
  });

  // The network is back: not the rest of a wait. Put down first, since
  // Phoenix calls nobody while it waits to.
  window.addEventListener("online", () =>
    setTimeout(() => {
      const waiting = socket;
      if (waiting && !waiting.isConnected()) waiting.disconnect(() => waiting === socket && waiting.connect());
    }, backOnline(Math.random())),
  );

  let warned = false;
  const ensureSocket = () => {
    if (socket) return true;
    if (typeof Socket !== "function") {
      if (!warned) console.error("workspace: pass Phoenix's Socket as opts.Socket to installWorkspace");
      warned = true;
      return false;
    }
    socket = new Socket(socketPath, {
      params: socketParams,
      // Behind another tab too: one whose socket drops there is still
      // online for its ten minutes.
      reconnectWhenHidden: true,
      reconnectAfterMs: (tries) => reconnectAfter(tries, !looking(), Math.random()),
    });
    socket.connect();
    socket.onOpen(() => send({ type: "connection", payload: { up: true } }));
    socket.onClose(() => send({ type: "connection", payload: { up: false } }));
    const me = socket.channel("me", {});
    me.on("look", ({ workspaces }) => app.ports.workspaceNews?.send(workspaces));
    me.join()
      .receive("ok", () => {
        app.ports.workspaceNews?.send([]);
        here();
      })
      .receive("error", () => me.leave());
    account = me;
    return true;
  };

  const joinOnce = (topic, events, onJoined, to = send) => {
    const channel = socket.channel(topic, {});
    // One that was left may still say something until the server has closed
    // it: nothing of it is for the page now.
    const ours = () => channel === lobby || channel === thread;
    for (const name of events) channel.on(name, (payload) => ours() && to({ type: name, payload }));
    channel
      .join()
      .receive("ok", () => {
        channel.avJoined = true;
        if (ours() && onJoined) onJoined();
      })
      .receive("error", () => channel.leave());
    return channel;
  };

  // The lobby, one join for the page and the bell: the page hears
  // `activity`, who is `online`, the reader's own `pinned` and `doc_pinned`, and every (re)join (`lobby`)
  // while it is up, the bell
  // `activity`, `read`, `note` and every
  // (re)join while it is drawn.
  let pageUp = false;
  let bellUp = false;
  const sendBell = (message) => app.ports.workspaceBellIn?.send(message);
  // A workspace's topic is `w:<uuid>`; nothing else is joined.
  const topicOk = (t) => typeof t === "string" && /^w:[0-9A-Za-z-]{1,64}$/.test(t);
  // Another workspace: its old lobby and thread are left before anything
  // of the new one is joined.
  const switchTo = (next) => {
    if (next === topic) return;
    if (thread) thread.leave();
    thread = null;
    threadId = 0;
    if (lobby) lobby.leave();
    lobby = null;
    topic = next;
  };
  const ensureLobby = () => {
    if (lobby || !topic) return;
    const mine = joinOnce(
      `${topic}:lobby`,
      ["activity", "read", "note", "pinned", "doc_pinned", "role", "online"],
      () => {
        if (pageUp) send({ type: "lobby", payload: {} });
        if (bellUp) sendBell({ type: "joined", payload: {} });
      },
      (message) => {
        if (pageUp && ["activity", "pinned", "doc_pinned", "role", "online"].includes(message.type)) send(message);
        if (bellUp && !["role", "online"].includes(message.type)) sendBell(message);
      },
    );
    lobby = mine;
    // The server closed a lobby it had let in (the reader was removed, or
    // left in another tab): the page asks again, and the unknown answer
    // sends it home. A lobby this page left itself is no longer `lobby`.
    mine.onClose(() => {
      if (lobby !== mine || !mine.avJoined) return;
      lobby = null;
      if (thread) thread.leave();
      thread = null;
      threadId = 0;
      if (pageUp) send({ type: "left", payload: {} });
    });
  };
  const closeIfIdle = () => {
    if (pageUp || bellUp) return;
    if (lobby) lobby.leave();
    lobby = null;
    topic = null;
    if (socket) socket.disconnect();
    socket = null;
    account = null;
  };

  app.ports.workspaceBell?.subscribe((on) => {
    bellUp = topicOk(on);
    if (bellUp) {
      if (!ensureSocket()) return;
      switchTo(on);
      ensureLobby();
    } else {
      closeIfIdle();
    }
  });

  app.ports.workspaceOpen.subscribe(({ topic: next, thread: id }) => {
    send({ type: "visible", payload: document.visibilityState !== "hidden" });
    if (!topicOk(next) || !ensureSocket()) return;
    pageUp = true;
    switchTo(next);
    ensureLobby();
    if (id === threadId && thread) return;
    if (thread) thread.leave();
    thread = null;
    threadId = id || 0;
    if (threadId > 0) {
      // A rejoin after a drop asks the thread again (anything missed while
      // away), so the page hears "joined" every time.
      thread = joinOnce(
        `${topic}:t:${threadId}`,
        ["message", "card", "status", "thread", "reactions", "typing", "doc_event", "search_event", "record"],
        () => send({ type: "joined", payload: { thread: threadId } }),
      );
    }
  });

  // The reader is typing in the open thread: said up its channel (the page
  // sends this at most once every 2.5 s; the server relays it to the
  // thread's others, never stores it, and drops a flood).
  app.ports.workspaceTyping?.subscribe(() => {
    if (thread && threadId > 0) thread.push("typing", {});
  });

  app.ports.workspaceClose?.subscribe(() => {
    if (thread) thread.leave();
    thread = null;
    threadId = 0;
    pageUp = false;
    closeIfIdle();
  });

  // ---- A section's rail (Ui.TwoPane): ArrowDown and ArrowUp move between
  // its rows (links marked data-rail-row), focus alone: Enter opens one.
  document.addEventListener("keydown", (e) => {
    if (e.key !== "ArrowDown" && e.key !== "ArrowUp") return;
    const here = e.target instanceof Element ? e.target.closest("[data-rail-row]") : null;
    const rail = here && here.closest(".av-list");
    if (!rail) return;
    const rows = [...rail.querySelectorAll("[data-rail-row]")];
    const next = rows[rows.indexOf(here) + (e.key === "ArrowDown" ? 1 : -1)];
    if (next) {
      e.preventDefault();
      next.focus();
    }
  });

  // ---- The thread pane's scroll ----
  const pane = () => document.getElementById("av-log");
  const nearBottom = (el) => el.scrollHeight - el.scrollTop - el.clientHeight < 48;
  let lastAt = null;
  // How many times the page itself has put the pane on its end (a thread
  // held on its newest message): a scroll of its own, not the reader's.
  let pins = 0;
  // While the page itself scrolls to the newest message (a smooth glide),
  // the frames on the way are not the reader scrolling up: they are not
  // reported, and when the glide ends the pane is set on the bottom again
  // (a message may have landed meanwhile, past where the glide aimed).
  let gliding = 0;
  let glideEnd = null;
  let glideFrom = 0;
  const settle = () => {
    clearTimeout(glideEnd);
    gliding = 0;
    const now = pane();
    if (!now) return;
    // Above where the glide began, the reader went up meanwhile: leave
    // them there, and say where they are.
    if (now.scrollTop + 4 >= glideFrom) { pins += 1; now.scrollTop = now.scrollHeight; }
    const at = nearBottom(now);
    if (at !== lastAt) {
      lastAt = at;
      send({ type: "scrolled", payload: { at_bottom: at } });
    }
  };
  const glide = (el) => {
    if (!gliding) glideFrom = el.scrollTop;
    gliding = Date.now() + 700;
    clearTimeout(glideEnd);
    glideEnd = setTimeout(settle, 720);
  };
  // The page is left in the middle of a glide: it ends now, on what was read.
  // What comes after is under the pane (`Workspace.Reading`), and the glide's
  // end, later, would have gone down past it. `leaves` counts, for a glide
  // asked for but not begun.
  let leaves = 0;
  // Words put in the composer's box (typed, pasted, replaced) change its
  // height, and with it the pane's: a box that shrinks and grows again
  // inside one frame moves the pane off its end without the foot's
  // observer hearing of it. A reader at the end is put back there in the
  // next frame; what the pane scrolls meanwhile is not theirs.
  let boxing = false;
  document.addEventListener("input", (event) => {
    if (!(event.target instanceof Element) || event.target.id !== "av-input" || lastAt === false || boxing) return;
    boxing = true;
    requestAnimationFrame(() => {
      boxing = false;
      const el = pane();
      if (!el || lastAt === false || gliding) return;
      // No further off its end than the box can have moved it (its cap,
      // 160px): otherwise the reader scrolled in that same frame, and
      // their place is theirs.
      if (el.scrollHeight - el.scrollTop - el.clientHeight <= 170) { pins += 1; el.scrollTop = el.scrollHeight; }
      else { lastAt = false; send({ type: "scrolled", payload: { at_bottom: false } }); }
    });
    // In the capture: the page's own handler stops the event going up.
  }, true);
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState !== "hidden") return;
    leaves += 1;
    if (gliding) settle();
  });
  document.addEventListener(
    "scroll",
    (event) => {
      const el = event.target;
      if (!(el instanceof HTMLElement) || el.id !== "av-log") return;
      if (Date.now() < gliding || boxing) return;
      const at = nearBottom(el);
      if (at !== lastAt) {
        lastAt = at;
        send({ type: "scrolled", payload: { at_bottom: at } });
      }
    },
    true,
  );

  let held = null;
  app.ports.workspaceScroll?.subscribe((what) => {
    const el = pane();
    if (!el) return;
    if (what.startsWith("into:")) {
      // Something opened in the thread (a fold of searches): once drawn, it
      // is brought into view by its nearest edge. One already in view does
      // not move the thread.
      // It may not be drawn in the first frame after the click (a busy
      // machine): it is looked for again the next few, as the focus port
      // looks for the Desk's box. And for a second after it is brought it
      // is brought again when the pane's height changes (the list's rows,
      // the window settling) or the page itself puts the pane on its end
      // (`pins`: a thread held on its newest message, which may run long
      // after the click on a busy machine and would leave the list's top
      // above the pane). Only then: any other scroll the hold did not
      // make is the reader's (a wheel, a finger, a key, the scrollbar, a
      // script), and the hold lets go at once.
      const id = what.slice(5);
      let until = 0;
      let let_go = false;
      let size = null;
      let left = 0;
      let settling = 0;
      let pinned = pins;
      const letGo = () => { let_go = true; };
      const mine = ["wheel", "touchstart", "pointerdown", "keydown"];
      const done = () => mine.forEach((e) => document.removeEventListener(e, letGo, true));
      const into = (tries) =>
        requestAnimationFrame(() => {
          const log = pane();
          const opened = document.getElementById(id);
          if (!log || let_go) return void done();
          if (!opened) return void (tries > 0 ? into(tries - 1) : done());
          if (!until) {
            until = Date.now() + 1000;
            // After this frame's own click: only what the reader does next.
            setTimeout(() => mine.forEach((e) => document.addEventListener(e, letGo, { capture: true, passive: true })), 0);
          }
          const now = `${log.scrollHeight}:${log.clientHeight}`;
          // The height changed, or the page pinned the pane, in this
          // frame or the two before (what follows a change runs a frame
          // after it).
          if (now !== size || pins !== pinned) settling = 3;
          pinned = pins;
          if (settling > 0) {
            settling -= 1;
            // All of it; or, taller than the pane, from its top.
            const r = opened.getBoundingClientRect();
            const box = log.getBoundingClientRect();
            if (r.top < box.top || r.height >= box.height) {
              if (Math.abs(r.top - box.top) > 1) log.scrollTop += r.top - box.top;
            } else if (r.bottom > box.bottom) log.scrollTop += r.bottom - box.bottom;
          } else if (Math.abs(log.scrollTop - left) > 1) return void done();
          size = now;
          left = log.scrollTop;
          if (Date.now() < until) into(0);
          else done();
        });
      into(20);
      return;
    }
    if (what === "hold") {
      // Older messages are about to go in above: keep what is on screen.
      held = { height: el.scrollHeight, top: el.scrollTop };
      return;
    }
    if (what === "keep") {
      // Messages here are about to be drawn as they are now, above what is on
      // the screen too: it stays where it is. Browsers do it themselves
      // (`overflow-anchor`), but not Safari.
      if (getComputedStyle(el).overflowAnchor === "auto" || Date.now() < gliding) return;
      const tops = () => new Map([...el.querySelectorAll("[data-msg-id]")].map((m) => [m.dataset.msgId, m.getBoundingClientRect()]));
      const top = el.getBoundingClientRect().top;
      const first = [...tops()].find(([, r]) => r.bottom > top);
      if (first)
        requestAnimationFrame(() =>
          requestAnimationFrame(() => {
            const now = tops().get(first[0]);
            if (now) el.scrollTop += now.top - first[1].top;
          }),
        );
      return;
    }
    const asked = leaves;
    requestAnimationFrame(() =>
      requestAnimationFrame(() => {
        const now = pane();
        if (!now) return;
        if (what === "smooth" && asked !== leaves) {
          // The page was left before this was drawn. Still behind its tab
          // (a browser that draws there): the bottom as it is now, at once.
          // Back already: "return" says where the pane goes.
          if (document.visibilityState === "hidden") { pins += 1; now.scrollTop = now.scrollHeight; }
          return;
        }
        if (what === "release" && held) {
          now.scrollTop = held.top + (now.scrollHeight - held.height);
          held = null;
        } else if (what === "bottom") {
          pins += 1;
          now.scrollTop = now.scrollHeight;
          lastAt = true;
        } else if (what === "top") {
          // An archived thread opens on its record, its head, as a doc does
          // (`Workspace.Archive.opensAt`); the page is told where that is.
          now.scrollTop = 0;
          lastAt = nearBottom(now);
          send({ type: "scrolled", payload: { at_bottom: lastAt } });
        } else if (what === "return") {
          // Looked at again, or read again after a drop: what came meanwhile
          // is under where the pane was left. All of it on the screen with the last of what was seen:
          // the bottom. More than that: the pane stays, so the first that
          // was missed comes next, and the page counts the rest.
          clearTimeout(glideEnd);
          gliding = 0;
          const came = now.scrollHeight - now.scrollTop - now.clientHeight;
          lastAt = came < now.clientHeight - 48;
          if (lastAt) { pins += 1; now.scrollTop = now.scrollHeight; }
          send({ type: "scrolled", payload: { at_bottom: lastAt } });
        } else if (what === "smooth") {
          const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
          lastAt = true;
          if (!calm) glide(now);
          pins += 1;
          now.scrollTo({ top: now.scrollHeight, behavior: calm ? "auto" : "smooth" });
        }
      }),
    );
  });

  // "My agent": the reader's tap on Copy puts the token on the clipboard.
  // It is never logged or kept here; a browser without the clipboard API
  // selects the field instead, for the reader to copy by hand.
  app.ports.workspaceCopy?.subscribe((text) => {
    const field = document.getElementById("av-agent-token");
    const select = () => { if (field) { field.focus(); field.select(); } };
    if (navigator.clipboard?.writeText) navigator.clipboard.writeText(text).catch(select);
    else select();
  });

  // Docs: while a draft has unsaved words the browser warns before the
  // tab closes.
  const unsaved = (event) => { event.preventDefault(); event.returnValue = ""; };
  app.ports.workspaceGuard?.subscribe((on) => {
    window.removeEventListener("beforeunload", unsaved);
    if (on) window.addEventListener("beforeunload", unsaved);
  });
  // A half-answered form, kept in this browser: written as it changes,
  // forgotten once sent, asked back when its thread opens. A browser that
  // keeps nothing (private mode, storage off) just answers nothing.
  // The key names the account and the form: `av-form-<account>-<form>`.
  // A grid's review being written is kept the same way, per account and
  // grid message (`av-review-<account>-<message>`): at most 40,000
  // characters (24 notes of 500 and a comment of 2,000 fit several times
  // over); a longer one is not cut (it would no longer parse) but left
  // unwritten, the copy before it staying.
  // With every answer about a review's key goes `fresh`: a random id
  // (128 bits, hex) for the next draft of that grid's review, which the
  // draft keeps and sends, so a review sent twice is one message
  // (docs/api.md, "A review of a grid"). A review's draft forgotten (sent
  // or discarded) is answered too, with the id of the one after it.
  const freshId = () => {
    try {
      return Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, "0")).join("");
    } catch (_) {
      return "";
    }
  };
  // The words in a thread's composer are kept too, per workspace, person
  // and thread (`av-draft-<workspace>-<person>-<thread>`, 0 for the new
  // thread's box): forgotten when sent, and at log-out (app.js). The
  // words of messages sent and not yet answered are kept apart
  // (`av-unsent-...`, a list), so typing never touches them.
  const stashOk = (key) => typeof key === "string" && (/^av-(form|review)-[A-Za-z0-9-]{1,64}-[0-9]+$/.test(key) || /^av-(searches|draft|unsent)-[A-Za-z0-9-]{1,140}-[0-9]+$/.test(key) || /^av-docdraft-[A-Za-z0-9-]{1,140}-(n|d-[a-z0-9][a-z0-9-]{0,59})$/.test(key));
  // The unanswered list is shared by every tab: a tab's write is its own
  // entries (each with its `client_ref`), merged into what the key holds
  // now; only the entries this tab put there (or took into its boxes as
  // the page started) are replaced, never another tab's.
  const unsentMine = new Map();
  const unsentRead = (key) => {
    try {
      const all = JSON.parse(localStorage.getItem(key) || "[]");
      return Array.isArray(all) ? all.map((e) => (typeof e === "string" ? { ref: "", words: e } : e)).filter((e) => e && typeof e.ref === "string" && typeof e.words === "string") : [];
    } catch (_) {
      return [];
    }
  };
  const unsentWrite = (key, value) => {
    let own = [];
    try { own = value ? JSON.parse(value) : []; } catch (_) {}
    const mine = unsentMine.get(key) || new Set();
    const all = unsentRead(key).filter((e) => !mine.has(e.ref)).concat(own);
    unsentMine.set(key, new Set(own.map((e) => e.ref)));
    const said = JSON.stringify(all);
    try {
      if (all.length === 0) localStorage.removeItem(key);
      else if (said.length <= 40000) localStorage.setItem(key, said);
    } catch (_) {}
  };
  app.ports.workspaceStash?.subscribe(({ key, value }) => {
    // (A doc's draft under a key not let through was not kept: say so.)
    if (!stashOk(key)) return void (typeof key === "string" && key.startsWith("av-docdraft-") && value && send({ type: "stash_wrote", payload: { key, ok: false } }));
    if (key.startsWith("av-unsent-")) return unsentWrite(key, value);
    try {
      if (!value) localStorage.removeItem(key);
      else if (key.startsWith("av-review-")) { if (String(value).length <= 40000) localStorage.setItem(key, String(value)); }
      // A doc's draft (`av-docdraft-<workspace>-<person>-n`, or `-d-<doc>`;
      // `Workspace.DocDraft`): whole or not at all, as a review's; the
      // other tabs are told only when it goes (the `storage` listener
      // below), and a tab never writes on hearing that.
      // The page is told whether it was kept (`stash_wrote`): words the
      // device refused (storage full or blocked) are the only ones the
      // page warns about before it is left.
      else if (key.startsWith("av-docdraft-")) {
        let ok = false;
        try { if (String(value).length <= 400000) { localStorage.setItem(key, String(value)); ok = localStorage.getItem(key) === String(value); } } catch (_) {}
        send({ type: "stash_wrote", payload: { key, ok } });
      }
      else localStorage.setItem(key, String(value).slice(0, 20000));
    } catch (_) {}
    if (!value && key.startsWith("av-review-")) send({ type: "stash", payload: { key, value: null, fresh: freshId() } });
  });
  // A review's draft written or forgotten in another tab of this browser
  // (`storage` fires only in the tabs that did not make the change): the
  // page is told, so a draft sent or discarded there is not sent again
  // from here (docs/client.md, "Two tabs"). The page only ever hears
  // this: it never writes to the device as a result.
  window.addEventListener("storage", (e) => {
    let own = false;
    try { own = e.storageArea === localStorage; } catch (_) {}
    // A doc's draft: only its going is told (saved or discarded in
    // another tab), never its words.
    if (own && stashOk(e.key) && e.key.startsWith("av-docdraft-")) {
      if (e.newValue === null) send({ type: "stash_changed", payload: { key: e.key, value: null } });
      return;
    }
    if (!own || !stashOk(e.key) || !(e.key.startsWith("av-review-") || e.key.startsWith("av-draft-") || e.key.startsWith("av-unsent-"))) return;
    // A thread's words too: a box never typed in here empties when they
    // are sent or taken out in the other tab.
    // The unanswered list too, with what it held before: a message sent
    // there with exactly this box's words empties the box.
    send({ type: "stash_changed", payload: e.key.startsWith("av-unsent-") ? { key: e.key, value: e.newValue, old: e.oldValue } : { key: e.key, value: e.newValue } });
  });
  app.ports.workspaceUnstash?.subscribe((key) => {
    if (!stashOk(key)) return;
    // Unanswered words are asked once, as the page starts, and answered
    // for every thread of that person in that workspace.
    if (key.startsWith("av-unsent-")) {
      const start = key.replace(/[0-9]+$/, "");
      let found = [];
      try {
        for (let i = 0; i < localStorage.length; i++) {
          const k = localStorage.key(i);
          if (k && k.startsWith(start) && stashOk(k)) found.push({ key: k, value: localStorage.getItem(k) });
        }
      } catch (_) {}
      // (What the page takes into its boxes is this tab's from here on.)
      found.forEach((payload) => { unsentMine.set(payload.key, new Set(unsentRead(payload.key).map((e) => e.ref))); send({ type: "stash", payload }); });
      return;
    }
    let value = null;
    try { value = localStorage.getItem(key); } catch (_) {}
    send({ type: "stash", payload: key.startsWith("av-review-") ? { key, value, fresh: freshId() } : { key, value } });
  });

  // Called before the page is drawn again: whatever has the focus now gets
  // it back if the drawing took it.
  app.ports.workspaceKeep?.subscribe(() => {
    const id = document.activeElement?.id;
    if (!id) return;
    requestAnimationFrame(() => {
      if (!document.activeElement || document.activeElement === document.body) document.getElementById(id)?.focus({ preventScroll: true });
    });
  });

  // ---- The Search Desk's keys, and what a search marks ----
  // `/` when nothing is being typed, and Cmd-K on a Mac or Ctrl-K
  // elsewhere, always (in the composer and the doc editor too): the Desk
  // (docs/client.md, "The Search Desk"). Ctrl-K is left alone on a Mac,
  // where a text field takes it to cut to the end of the line. J beside a
  // thread's search strip is its next result. The page decides what each
  // does; the browser's own use of the key is stopped here, which Elm's
  // own key events cannot do.
  const mac = /Mac|iPhone|iPad/.test(navigator.platform || "");
  // The Desk was asked for by a key: what had the focus then gets it back
  // when the Desk goes and the page under it is still the same one
  // (Escape: the composer, the editor); and until the Desk's box has the
  // focus, the letters typed are kept for it, so a word typed in the same
  // instant as the key is not lost.
  let deskReturn = null;
  let deskWaiting = null;
  const deskBox = () => document.getElementById("av-desk-q");
  const deskAsked = () => {
    // Up already, or the photo viewer is over the page (the key is not
    // the page's then): nothing to wait for.
    if (document.getElementById("av-desk") || document.querySelector(".av-viewer")) return;
    const el = document.activeElement;
    deskReturn = el instanceof HTMLElement && el !== document.body && el.id ? { id: el.id, path: location.pathname } : null;
    deskWaiting = { keys: "", until: Date.now() + 1500 };
  };
  // Asked for by an agent's search in a thread (its line, or a row of
  // its fold): that link gets the focus back, as a key's does.
  document.addEventListener(
    "click",
    (e) => {
      const link = e.target instanceof Element && e.target.closest(".av-search-line a[id]");
      if (link) deskReturn = { id: link.id, path: location.pathname };
    },
    true,
  );
  document.addEventListener(
    "keydown",
    (e) => {
      if (!deskWaiting) return;
      if (Date.now() > deskWaiting.until || document.activeElement === deskBox()) return void (deskWaiting = null);
      if (e.metaKey || e.ctrlKey || e.altKey || e.isComposing || ["Escape", "Tab", "Shift"].includes(e.key)) return;
      // Not the page's under the Desk either (Enter would send what is in
      // the composer): a letter waits for the box, anything else is dropped.
      e.preventDefault();
      e.stopPropagation();
      if (e.key.length === 1) deskWaiting.keys += e.key;
    },
    true,
  );
  // The letters that waited, typed into the box now that it has the focus
  // (over the last search, which is selected there).
  const deskTyped = (el) => {
    const keys = deskWaiting?.keys;
    deskWaiting = null;
    if (!keys) return;
    el.setRangeText(keys, el.selectionStart, el.selectionEnd, "end");
    el.dispatchEvent(new Event("input", { bubbles: true }));
  };
  let deskUp = false;
  new MutationObserver(() => {
    const up = !!document.getElementById("av-desk");
    if (up === deskUp) return;
    deskUp = up;
    if (up || !deskReturn) return;
    const { id, path } = deskReturn;
    deskReturn = null;
    if (path !== location.pathname) return;
    requestAnimationFrame(() => {
      const active = document.activeElement;
      if (!active || active === document.body) document.getElementById(id)?.focus({ preventScroll: true });
    });
  }).observe(document.body, { childList: true, subtree: true });
  const typing = (el) => el instanceof HTMLElement && (el.isContentEditable || ["INPUT", "TEXTAREA", "SELECT"].includes(el.tagName));
  document.addEventListener("keydown", (e) => {
    if (e.defaultPrevented || e.isComposing || !document.getElementById("workspace")) return;
    const k = e.key.toLowerCase();
    const chord = k === "k" && !e.altKey && !e.shiftKey && (mac ? e.metaKey && !e.ctrlKey : e.ctrlKey && !e.metaKey);
    const bare = !e.metaKey && !e.ctrlKey && !e.altKey && !typing(e.target);
    if (chord || (bare && e.key === "/")) {
      e.preventDefault();
      deskAsked();
      send({ type: "key", payload: "search" });
    } else if (bare && !e.shiftKey && k === "j" && document.getElementById("av-find-result")) {
      e.preventDefault();
      send({ type: "key", payload: "next" });
    }
  });

  // The words a search found, marked where they are read: the Desk's pane
  // and a thread opened from it. The marks are the browser's own
  // highlights (`::highlight(av-found)`): the text and the page's elements
  // are never changed, so what Elm drew is still what Elm drew. A browser
  // without them shows the message's ring and no marks.
  const finds = new Map();
  let findFrame = 0;
  const wordRe = /[\p{L}\p{N}]+/gu;
  const markAll = () => {
    findFrame = 0;
    if (!window.Highlight || !CSS.highlights) return;
    const ranges = [];
    for (const [root, find] of finds) {
      const el = document.getElementById(root);
      if (!el || !find.words.size) continue;
      const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
      find.first = null;
      for (let node = walker.nextNode(); node; node = walker.nextNode()) {
        for (const m of node.data.matchAll(wordRe)) {
          if (!find.words.has(m[0].toLowerCase())) continue;
          const range = new Range();
          range.setStart(node, m.index);
          range.setEnd(node, m.index + m[0].length);
          ranges.push(range);
          if (!find.first) find.first = range;
        }
      }
    }
    if (ranges.length) CSS.highlights.set("av-found", new Highlight(...ranges));
    else CSS.highlights.delete("av-found");
  };
  const markSoon = () => {
    if (!findFrame) findFrame = requestAnimationFrame(markAll);
  };
  // What is drawn changes under the marks (a page of older messages, a
  // doc read): they are made again, once a frame at most.
  new MutationObserver(() => {
    if ([...finds.values()].some((f) => f.words.size)) markSoon();
  }).observe(document.body, { childList: true, subtree: true, characterData: true });
  // Bring what was asked for into view, once it is drawn: the message in
  // the middle of its pane, else the first mark a little under the top.
  const bring = (root, find, tries) => {
    const el = document.getElementById(root);
    const target = el && (find.message ? el.querySelector(`[data-msg-id="${find.message}"]`) : null);
    const again = () => {
      if (tries > 0) setTimeout(() => finds.get(root) === find && bring(root, find, tries - 1), 50);
    };
    if (!el || (find.message && !target)) return again();
    markAll();
    const box = el.getBoundingClientRect();
    if (target) {
      const r = target.getBoundingClientRect();
      el.scrollTop += r.top - box.top - Math.max(16, (box.height - r.height) / 2);
      find.brought = true;
    } else if (find.first && find.first.startContainer.isConnected) {
      el.scrollTop += find.first.getBoundingClientRect().top - box.top - box.height / 4;
      find.brought = true;
    } else {
      // No mark yet (the text is still being read): from the top, once,
      // and looked for again while it may still come.
      if (!find.topped) el.scrollTop = 0;
      find.topped = true;
      again();
    }
    if (root === "av-log") {
      // The thread was brought to what was found, not to its end: the page
      // is told where the pane is. It took a thread just opened to be at
      // its newest (and would go there when looked at again); one whose
      // unread it counts under the pane reads them when this is the end.
      lastAt = nearBottom(el);
      send({ type: "scrolled", payload: { at_bottom: lastAt } });
    }
  };
  app.ports.workspaceFind?.subscribe(({ root, words, message, n, row }) => {
    const before = finds.get(root);
    // The same asking again (the marks as the server has them, a page of
    // messages more) only marks, once what it asked for was brought into
    // view: one that was still waiting for its message to be drawn goes
    // on waiting, for the same message.
    const same = before && before.n === n && before.message === message;
    const find = { words: new Set(words.flatMap((w) => w.toLowerCase().match(wordRe) || [])), message, n, first: null, brought: same && before.brought, topped: same && before.topped };
    if (find.words.size || message) finds.set(root, find);
    else finds.delete(root);
    markSoon();
    if (row) requestAnimationFrame(() => document.getElementById(row)?.scrollIntoView({ block: "nearest" }));
    if (!find.brought && finds.get(root) === find) requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(() => finds.get(root) === find && bring(root, find, 60))));
  });

  // The Search Desk's pane: scrolled by the keys while the caret stays in
  // the box, and held where it is while older messages are drawn above
  // (browsers do that themselves, `overflow-anchor`, but not Safari).
  app.ports.workspaceDesk?.subscribe((how) => {
    const el = document.getElementById("av-desk-pane");
    if (!el) return;
    if (how === "hold") {
      // Older messages are about to be drawn above. The place is kept by
      // a message on screen: where it stands in the pane now is where it
      // stands after the draw, put right in the same frame (an observer
      // runs after the page's patch and before the paint), so no frame
      // shows the pane somewhere else.
      const box = el.getBoundingClientRect();
      const first = [...el.querySelectorAll("[data-msg-id]")].find((m) => m.getBoundingClientRect().bottom > box.top);
      if (!first) return;
      // By its id, not its element: the page may draw the message again
      // in another element when rows go in above it.
      const id = first.dataset.msgId;
      const was = first.getBoundingClientRect().top - box.top;
      const height = el.scrollHeight;
      const seen = new MutationObserver(() => {
        if (!el.isConnected) return void seen.disconnect();
        if (el.scrollHeight === height) return;
        const anchor = el.querySelector(`[data-msg-id="${id}"]`);
        if (anchor) el.scrollTop += anchor.getBoundingClientRect().top - el.getBoundingClientRect().top - was;
        seen.disconnect();
      });
      seen.observe(el, { childList: true, subtree: true });
      setTimeout(() => seen.disconnect(), 3000);
      return;
    }
    const by = { pageup: -0.85, pagedown: 0.85, halfup: -0.5, halfdown: 0.5 }[how];
    if (by) el.scrollTop += by * el.clientHeight;
  });

  app.ports.workspaceFocus?.subscribe((id) => {
    const focus = (tries) => requestAnimationFrame(() => {
      const el = document.getElementById(id);
      // The Search Desk's box is drawn with the Desk: asked for in the
      // frame before it is there, it is looked for again the next few.
      if (!el) return void (id === "av-desk-q" && tries > 0 && focus(tries - 1));
      // A row of an open fold of searches: brought into its list's view,
      // so the focus the arrows move is always seen.
      if (id.startsWith("av-search-step-")) {
        el.focus({ preventScroll: true });
        return void el.scrollIntoView({ block: "nearest" });
      }
      el.focus({ preventScroll: true });
      // A doc's draft that cannot be saved as it is (the doc moved on):
      // Save asked for the line's way on, so the line comes into view.
      if (id === "av-doc-draft-onto") return void (el.closest("#av-doc-draft-kept") || el).scrollIntoView({ block: "nearest" });
      // The Search Desk's box: the last search is in it, selected, so the
      // next key starts a new one and an arrow keeps it.
      if (id === "av-desk-q" && el.value) el.select();
      if (id === "av-desk-q") deskTyped(el);
      // A form's step: its chip all the way into the chips row's view.
      const chip = el.closest(".av-form")?.querySelector(".av-form-chip.is-on");
      if (chip) chip.scrollIntoView({ block: "nearest", inline: "nearest" });
      // The viewer closed on an image whose thumbnail is out of the
      // thread's view (it moved on past the screen): brought into it. One
      // in view, even in part, is left where it is: the thread never moves.
      const log = pane();
      if (id.startsWith("av-thumb-") && log) {
        const r = el.getBoundingClientRect();
        const v = log.getBoundingClientRect();
        if (r.bottom <= v.top || r.top >= v.bottom) el.scrollIntoView({ block: "nearest" });
      }
    });
    focus(8);
  });

  // ---- The composer's pane, measured ----
  // What `Workspace.Composer` decides from (docs/client.md, "The composer
  // on a phone"): whether the main pointer is a finger, whether the
  // keyboard is up, the height the thread's head, the thread, the foot's
  // line, the chips, the images waiting and the box share, and the head's
  // own height (the last one seen: it
  // gives way on a phone on its side). Told when it changes, and whenever
  // the box takes the focus (a page drawn since may not have heard).
  // The foot is watched for its height: as the box grows the thread
  // stays on its end if the reader was there (their place, from the
  // scroll's own record, is left alone otherwise), and the picker is
  // told how much room there is over the box.
  let footSeen = null;
  let composerTold = "";
  let headWas = 0;
  // ---- Text fields over a keyboard (`Ui.Field`, `Ui.TextArea`;
  // docs/client.md, "Text fields"; the rules: workspace_field.js) ----
  // The text field with the caret, if there is one.
  const fieldAt = () => {
    const at = document.activeElement;
    return at instanceof HTMLElement && at.matches(".av-area, .av-field") ? at : null;
  };
  const fieldInLog = () => !!fieldAt()?.closest("#av-log");
  // The caret's line in the window, for a box of many lines: its words up
  // to the caret, laid out in a copy of the box, say how far down it is.
  const caretLine = (el) => {
    const r = el.getBoundingClientRect();
    const cs = getComputedStyle(el);
    const line = parseFloat(cs.lineHeight) || parseFloat(cs.fontSize) * 1.2;
    if (el.tagName !== "TEXTAREA") return { top: r.top, bottom: r.bottom };
    const copy = document.createElement("div");
    for (const p of ["font", "letterSpacing", "wordSpacing", "tabSize", "textIndent", "textTransform", "paddingTop", "paddingRight", "paddingBottom", "paddingLeft", "boxSizing", "borderTopWidth", "borderRightWidth", "borderBottomWidth", "borderLeftWidth"]) copy.style[p] = cs[p];
    copy.style.cssText += `;position:fixed;left:-9999px;top:0;visibility:hidden;white-space:pre-wrap;overflow-wrap:break-word;border-style:solid;width:${el.offsetWidth}px;line-height:${cs.lineHeight}`;
    copy.textContent = `${el.value.slice(0, el.selectionEnd ?? el.value.length)}\u200b`;
    document.body.appendChild(copy);
    const down = copy.getBoundingClientRect().height - parseFloat(cs.paddingBottom) - parseFloat(cs.borderBottomWidth);
    copy.remove();
    const bottom = r.top + down - el.scrollTop;
    return { top: bottom - line, bottom };
  };
  // The nearest thing that scrolls it up and down.
  // (`any`: whether or not it has anything to scroll yet, for what is
  // watched: it may only come to overflow a frame later.)
  const scrollerOf = (el, any) => {
    for (let p = el.parentElement; p; p = p.parentElement) {
      const o = getComputedStyle(p).overflowY;
      if ((o === "auto" || o === "scroll") && (any || p.scrollHeight > p.clientHeight + 1)) return p;
    }
    return null;
  };
  // The field with the caret is brought into what can be seen of its
  // scroller over the keyboard: whole if it fits, else the line being
  // typed. Only for a cause `brings` allows (workspace_field.js): the
  // caret arriving, a key, and, unless the person has scrolled away by
  // hand, a real change of the visible height or of the layout round the
  // field. Never on a timer, and never on the viewport's `scroll` (on an
  // iPhone that fires while the page pans under a finger): a call that
  // finds the line in view moves nothing, so it cannot loop.
  let fieldAway = false;
  let fieldOwn = null;
  let fieldTouched = -Infinity;
  const fieldBring = (cause) => {
    const el = fieldAt();
    if (!el || !document.documentElement.hasAttribute("data-keyboard")) return;
    if (returns(cause)) fieldAway = false;
    if (!brings(cause, fieldAway)) return;
    // First inside its own box (a box of many lines scrolls itself).
    if (el.tagName === "TEXTAREA") {
      const r = el.getBoundingClientRect();
      const inside = caretShift(caretLine(el), { top: r.top, bottom: r.bottom });
      if (inside) { el.scrollTop += inside; fieldOwn = { el, top: el.scrollTop }; }
    }
    const scroller = scrollerOf(el);
    if (!scroller) return;
    const s = scroller.getBoundingClientRect();
    const band = { top: Math.max(0, s.top), bottom: Math.min(s.bottom, window.visualViewport ? window.visualViewport.height : window.innerHeight) };
    const row = (el.closest("label") || el).getBoundingClientRect();
    const by = caretShift(brought({ top: row.top, bottom: row.bottom }, caretLine(el), band), band);
    if (by) {
      if (scroller.id === "av-log") { lastAt = false; send({ type: "scrolled", payload: { at_bottom: false } }); }
      scroller.scrollTop += by;
      fieldOwn = { el: scroller, top: scroller.scrollTop };
    }
  };
  // The person's hand moving the page (a finger dragging, a wheel: not a
  // tap, which puts the caret there and scrolls nothing itself), and a
  // scroll of the field's scroller (or of the field's own lines) that
  // `fieldBring` did not make.
  for (const e of ["touchmove", "wheel"]) document.addEventListener(e, () => { fieldTouched = performance.now(); }, { capture: true, passive: true });
  document.addEventListener("scroll", (event) => {
    const el = fieldAt();
    const t = event.target;
    if (!el || !(t instanceof Element) || !(t === el || t.contains(el))) return;
    const own = fieldOwn && fieldOwn.el === t ? fieldOwn.top : null;
    if (byHand({ top: t.scrollTop, own, touched: fieldTouched, now: performance.now() })) fieldAway = true;
  }, { capture: true, passive: true });
  const fieldWatch = typeof ResizeObserver === "function" ? new ResizeObserver(() => fieldBring("layout")) : null;
  // And what is put into, or taken out of, the field's scroller (a line
  // drawn above the field a frame later changes no size that is watched):
  // at once, before that frame is painted.
  const fieldDrawn = new MutationObserver(() => fieldBring("layout"));
  let fieldWatched = null;
  let fieldHeight = 0;
  // Whether the sheet's keyboard rules are on, and what is watched. Told
  // by the viewport, by the caret arriving, by its leaving (a keyboard
  // that goes with no event must not leave it on), and when the field
  // itself is taken off the page (no blur is told then, everywhere).
  const fieldSeen = (cause) => {
    const el = fieldAt();
    const vv = window.visualViewport;
    const was = document.documentElement.hasAttribute("data-keyboard");
    const on = keyboardOn({
      coarse: document.documentElement.dataset.pointer === "coarse",
      short: !!vv && !!document.querySelector(".av-chat") && window.innerHeight - vv.height > 1,
      field: !!el,
    });
    document.documentElement.toggleAttribute("data-keyboard", on);
    const fresh = on && (!was || fieldWatched !== el);
    if (!on || fresh) { fieldAway = false; fieldOwn = null; }
    if (fieldWatch && fieldWatched !== (on ? el : null)) {
      fieldWatch.disconnect();
      fieldDrawn.disconnect();
      fieldWatched = on ? el : null;
      if (on) {
        // The field, everything it is inside up to the frame, and what
        // lies beside it in its scroller: when any of them changes size
        // (the frame shrinking to the keyboard, something drawn above the
        // field a frame later), the field may have moved.
        const frame = document.querySelector(".av-chat");
        for (let w = el; w; w = w === frame ? null : w.parentElement) fieldWatch.observe(w);
        const scroller = scrollerOf(el, true);
        for (const w of scroller?.children || []) fieldWatch.observe(w);
        if (scroller) fieldDrawn.observe(scroller, { childList: true, subtree: true });
      }
    }
    if (!fieldWatch) fieldWatched = on ? el : null;
    const height = vv ? Math.round(vv.height) : 0;
    const grew = height !== fieldHeight;
    fieldHeight = height;
    if (on) fieldBring(fresh ? "focus" : cause === "viewport" ? (grew ? "height" : "same") : cause);
  };
  document.addEventListener("focusin", () => fieldSeen("focus"));
  document.addEventListener("focusout", () => { fieldSeen("blur"); requestAnimationFrame(() => fieldSeen("blur")); });
  // A key in the field: the line being typed stays in view (the thread
  // under a form's box may have grown, or the box itself).
  document.addEventListener("input", (event) => { if (event.target === fieldAt()) { fieldBring("key"); requestAnimationFrame(() => fieldBring("key")); } }, true);
  // The field taken off the page with the caret in it (a doc left with
  // the keyboard up): the rules go off and nothing is watched any more.
  new MutationObserver(() => { if (fieldWatched && !fieldWatched.isConnected) fieldSeen("gone"); }).observe(document.body, { childList: true, subtree: true });

  const keyboardShown = () => !!window.visualViewport && !!document.querySelector(".av-chat") && window.innerHeight - window.visualViewport.height > 1;
  const composerSeen = (force) => {
    const foot = document.getElementById("av-foot");
    const input = document.getElementById("av-input");
    const frame = foot?.parentElement;
    if (!foot || !input || !frame || !frame.clientHeight) return;
    const head = frame.querySelector(":scope > .av-head");
    if (head && head.offsetHeight) headWas = head.offsetHeight;
    let others = 0;
    for (const el of frame.children) {
      if (el === foot || el === head || el.id === "av-log") continue;
      const position = getComputedStyle(el).position;
      if (position !== "absolute" && position !== "fixed") others += el.offsetHeight;
    }
    // The rows the rules themselves count (and may take away or make
    // small) are part of the room, so what they decide never changes it.
    const gap = parseFloat(getComputedStyle(foot).rowGap) || 0;
    let rows = 0;
    for (const el of foot.querySelectorAll(":scope > .av-chips, :scope > .av-foot-line, :scope > .av-attachments")) {
      if (el.offsetHeight) rows += el.offsetHeight + gap;
    }
    const room = Math.floor(frame.clientHeight - others - (foot.offsetHeight - input.offsetHeight - rows));
    foot.style.setProperty("--av-above", `${Math.max(0, Math.floor(input.getBoundingClientRect().top - frame.getBoundingClientRect().top))}px`);
    const payload = { coarse: document.documentElement.dataset.pointer === "coarse", keyboard: keyboardShown(), room, head: Math.round(headWas) };
    const said = JSON.stringify(payload);
    if (!force && said === composerTold) return;
    composerTold = said;
    send({ type: "composer", payload });
  };
  const footWatch = typeof ResizeObserver === "function"
    ? new ResizeObserver(() => {
        const el = pane();
        if (el && lastAt !== false && !gliding && !fieldInLog()) { pins += 1; el.scrollTop = el.scrollHeight; }
        composerSeen(false);
      })
    : null;
  const footFound = () => {
    const foot = document.getElementById("av-foot");
    if (foot === footSeen) return;
    if (footSeen) footWatch?.disconnect();
    footSeen = foot;
    if (!foot) return;
    footWatch?.observe(foot);
    if (foot.parentElement) footWatch?.observe(foot.parentElement);
    composerSeen(true);
  };
  new MutationObserver(footFound).observe(document.body, { childList: true, subtree: true });
  footFound();
  document.addEventListener("focusin", (e) => { if (e.target instanceof Element && e.target.id === "av-input") composerSeen(true); });

  // ---- The visual viewport: the keyboard ----
  // iOS (and Chrome on Android) keeps the layout viewport when its keyboard
  // opens and shrinks only the visual one. While that is so on a workspace
  // page, `--av-vh` is the visual viewport's height: the page sizes itself
  // to it and its frame is no taller (05-workspace's `.av-chat`, 03-shell's
  // `.av-shell`), so the composer sits on the keyboard, the newest message
  // stays in view and the document has nothing to scroll. Otherwise the
  // property is taken away and the sheets fall back to 100dvh: a height
  // left over from another page, a keyboard or the other way up never
  // sizes anything.
  const vv = window.visualViewport;
  if (vv) {
    const root = document.documentElement;
    const keyboardUp = () => !!document.querySelector(".av-chat") && window.innerHeight - vv.height > 1;
    // The page back at its top: the browser scrolls a document (or pans
    // the visual viewport inside the layout one: `offsetTop`) to keep the
    // caret in view, which would carry the composer off the keyboard. A
    // scrollTo that moves nothing fires no event, so this cannot loop.
    const settle = () => {
      if (keyboardUp() && (window.scrollY !== 0 || vv.offsetTop !== 0)) window.scrollTo(0, 0);
    };
    const fit = (event) => {
      // Pinned is what the reader last was (the scroll's own record, which
      // a glide keeps), not what the pane measures mid-resize.
      const el = pane();
      const pinned = el && (lastAt !== false || nearBottom(el));
      if (keyboardUp()) root.style.setProperty("--av-vh", `${Math.floor(vv.height)}px`);
      else root.style.removeProperty("--av-vh");
      settle();
      fieldSeen(event && event.type === "resize" ? "viewport" : "pan");
      // Where the visual viewport still starts below the layout one's top
      // (iOS, where the page under the viewer cannot be scrolled back),
      // the viewer over a review starts there too: its dock is on the
      // keyboard, not under it.
      if (keyboardUp() && vv.offsetTop > 0) root.style.setProperty("--av-vo", `${Math.ceil(vv.offsetTop)}px`);
      else root.style.removeProperty("--av-vo");
      // (Not with the caret in a text field of the thread itself, a form's
      // own box: that field is what is kept in view, not the thread's end.)
      if (pinned && !fieldInLog()) requestAnimationFrame(() => { const p = pane(); if (p) { pins += 1; p.scrollTop = p.scrollHeight; } });
      composerSeen(false);
    };
    vv.addEventListener("resize", fit);
    vv.addEventListener("scroll", fit);
    // The document's own scroll moves the layout viewport and tells the
    // visual one nothing. A pane's scroll does not bubble to the window,
    // so the reader's place in the thread is never touched here.
    window.addEventListener("scroll", settle, { passive: true });
  }
};

export { installWorkspaceCamera } from "./workspace_camera.js";
export { installWorkspaceCharts } from "./workspace_chart.js";
