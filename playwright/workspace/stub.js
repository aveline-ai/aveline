// A stand-in server for a workspace's page (PR 3, the client lift), until
// PR 2's server lands: it serves the app shell, the built assets, and the
// Workshop's people's JSON wire (0.15.0) under /papi/workspaces/<slug>/...,
// from fixtures in this file, holding what the walk changes (a card
// answered, a form sent, a pin, an archive) in memory. Test-only: never in
// the bundle, never shipped. The socket is not served here: the walk plays
// the server's side of it (Playwright's routeWebSocket, walk.js).
//
//   PORT=4785 node playwright/workspace/stub.js
//
// The fixtures follow the shapes of the Workshop's own tests (its Elm
// tests' JSON and its docs/workshop.md "The API"): what PR 2 must answer.
const http = require("http");
const fs = require("fs");
const path = require("path");

const root = path.resolve(__dirname, "../..");
const staticDir = path.join(root, "priv/static");
const CSRF = "stub-csrf-token";

const ACME = { id: "11111111-2222-4333-8444-555555555555", slug: "acme", name: "Acme", role: "owner" };
const BETA = { id: "66666666-7777-4888-9999-000000000000", slug: "beta", name: "Beta lab", role: "member" };

const now = Date.now();
const min = 60 * 1000;
const ann = { kind: "user", id: "u-ann", name: "ann", role: "owner" };
const bo = { kind: "user", id: "u-bo", name: "bo", role: "member" };
const deployer = { kind: "agent", agent_id: null, name: "Agent" };
const bosAgent = { kind: "agent", agent_id: 3, name: "bo's agent" };
const people = [ { id: "u-ann", name: "ann" }, { id: "u-bo", name: "bo" } ];
const reactionKinds = [
  { reaction: "up", glyph: "\u{1F44D}", label: "Agree" },
  { reaction: "eyes", glyph: "\u{1F440}", label: "Looking" },
  { reaction: "done", glyph: "✅", label: "Done" },
];

const img = (id, w, h) => ({ id, url: `/papi/workspaces/acme/files/${id}`, width: w, height: h });

function message(m) {
  return Object.assign(
    { kind: "text", replies: [], card: null, images: [], client_ref: null, aside: false, tags: [], reactions: [], refs: [], handover_ref: null, links: [], form: null, answers_to: null, grid: null },
    m,
  );
}

// The fixtures, fresh: the walk resets them before each pass.
const fresh = () => ({
  // Per workspace slug: threads (by id) and their messages.
  acme: {
    threads: {
      12: { id: 12, title: "Bigger levels", started_by: "u-ann", pinned: false, archived: false },
      13: { id: 13, title: "Ship v12", started_by: "u-ann", pinned: true, archived: false },
      14: { id: 14, title: "Home page mocks", started_by: "u-bo", pinned: false, archived: false },
      15: { id: 15, title: "An old question", started_by: "u-bo", pinned: false, archived: true },
    },
    messages: {
      12: [
        message({ id: 101, thread_id: 12, author: bo, body: "Can the levels be bigger? The sheet is cramped on a phone.", at_ms: now - 90 * min,
          reactions: [ { reaction: "up", count: 2, by: people } ] }),
        message({ id: 102, thread_id: 12, author: deployer, body: "Here is the sheet at 390 wide, before and after. `bin/check` is green.", at_ms: now - 80 * min, images: [ img(901, 780, 1688), img(902, 780, 1688) ] }),
        message({ id: 103, thread_id: 12, author: bosAgent, body: "I can take the copy changes in a branch of mine.", at_ms: now - 70 * min }),
        message({ id: 104, thread_id: 12, kind: "approval", author: deployer, body: "Bigger levels on the sheet; the gate is green.", at_ms: now - 60 * min,
          card: { title: "Ship 1a2b3c4", ref: "deploy-1a2b3c4d5e6f", state: "pending", answered_by: null, answered_at_ms: null, withdrawn_at_ms: null, deploy: true, live_in: null } }),
        message({ id: 105, thread_id: 12, author: deployer, body: "2 questions from the agent", at_ms: now - 50 * min,
          form: { id: 7, intro: "Two choices before I build it.", state: "open", answers: null, answered_at_ms: null, answered_by: null,
            questions: [
              { header: "Size", question: "How big should a level's tile be?", multi: false, options: [ { label: "48px", description: "Fits five a row at 390", recommended: true }, { label: "56px", description: "Four a row", recommended: false } ] },
              { header: "Labels", question: "Which labels should show?", multi: true, options: [ { label: "Number", description: null, recommended: false }, { label: "Stars", description: null, recommended: false }, { label: "Best time", description: null, recommended: false } ] },
            ] } }),
      ],
      13: [
        message({ id: 201, thread_id: 13, author: ann, body: "Ship it when the gate is green.", at_ms: now - 30 * 60 * min }),
        message({ id: 202, thread_id: 13, kind: "approval", author: deployer, body: "Release v12: bigger levels, the new sheet.", at_ms: now - 29 * 60 * min,
          card: { title: "Ship 9f8e7d6", ref: "deploy-9f8e7d6c5b4a", state: "approved", answered_by: "ann", answered_at_ms: now - 28 * 60 * min, withdrawn_at_ms: null, deploy: true, live_in: "v12" } }),
        message({ id: 203, thread_id: 13, author: deployer, body: "One question", at_ms: now - 27 * 60 * min,
          form: { id: 8, intro: null, state: "answered", answered_at_ms: now - 26 * 60 * min, answered_by: { name: "ann" },
            answers: [ { choices: [ "Tomorrow" ], other: null, skipped: false } ],
            questions: [ { header: "When", question: "When should v13 go?", multi: false, options: [ { label: "Tomorrow", description: null, recommended: true }, { label: "Next week", description: null, recommended: false } ] } ] } }),
        message({ id: 204, thread_id: 13, author: ann, body: "Answered the questions above.", answers_to: 8, at_ms: now - 26 * 60 * min }),
        message({ id: 205, thread_id: 13, kind: "status", author: deployer, body: "Live in v12.", at_ms: now - 25 * 60 * min }),
      ],
      14: [
        message({ id: 301, thread_id: 14, author: bo, body: "Three looks for the home page, please.", at_ms: now - 200 * min }),
        message({ id: 302, thread_id: 14, author: deployer, body: "Mocks: two looks across, two pages down; the second look's settings page is not drawn yet.", at_ms: now - 190 * min,
          images: [ img(911, 1200, 800), img(912, 1200, 800), img(913, 1200, 800) ],
          grid: { variants: [ "Calm modern", "Pixel arcade" ], pages: [ "Home", "Settings" ], cells: [ { variant: 0, page: 0, image_id: 911 }, { variant: 1, page: 0, image_id: 912 }, { variant: 0, page: 1, image_id: 913 } ] } }),
      ],
      15: [ message({ id: 401, thread_id: 15, author: bo, body: "Is the old sheet kept?", at_ms: now - 9000 * min }) ],
    },
    reads: { 12: 101, 13: 205, 14: 302, 15: 401 },
  },
  beta: { threads: {}, messages: {}, reads: {} },
});
let state = fresh();
const reset = () => { state = fresh(); };

const releases = [
  { id: 2, version: "v12", sha: "9f8e7d6c5b4a39281706f5e4d3c2b1a098765432", body: "Bigger levels on the sheet.\nThe tiles fit five a row on a phone.", threads: [ { id: 13, title: "Ship v12" }, { id: 12, title: "Bigger levels" } ], shipped_at_ms: now - 25 * 60 * min, live: true, links: [], by: { kind: "deployer", name: "Agent" } },
  { id: 1, version: "v11", sha: "1234567890abcdef1234567890abcdef12345678", body: "The first sheet.", threads: [], shipped_at_ms: now - 3 * 24 * 60 * min, live: false, links: [] },
];

function preview(m) {
  if (!m) return null;
  return { agent: m.author.kind === "agent", author_id: m.author.id || null, name: m.author.name, text: m.card ? m.card.title : m.body, images: m.images.length, card: m.card ? m.card.state : null };
}

function threadJson(ws, t) {
  const msgs = ws.messages[t.id] || [];
  const last = msgs[msgs.length - 1];
  const read = ws.reads[t.id] || 0;
  const writers = [];
  for (const m of msgs) if (m.author.kind === "user" && !writers.find((w) => w.id === m.author.id)) writers.push({ id: m.author.id, name: m.author.name });
  const pending = msgs.some((m) => m.card && m.card.state === "pending");
  return {
    id: t.id, title: t.title, last_message_ms: last ? last.at_ms : now, last_message_id: last ? last.id : 0,
    unread: msgs.filter((m) => m.id > read && m.author.kind === "agent").length,
    status: t.id === 12 ? { state: "building", text: "making the tiles bigger", expires_at_ms: now + 60 * min, agent: null } : null,
    needs_you: pending, preview: preview(last), archived: t.archived, agent: null, started_by: t.started_by, starter_agent: null,
    messages: msgs.filter((m) => m.kind === "text" || m.kind === "approval").length,
    releases: releases.filter((r) => r.threads.some((rt) => rt.id === t.id)).length,
    participants: writers, pinned: t.pinned,
  };
}

function listing(ws, query) {
  const all = query.get("archived") === "all";
  const threads = Object.values(ws.threads)
    .filter((t) => all || !t.archived)
    .map((t) => threadJson(ws, t))
    .sort((a, b) => (b.pinned - a.pinned) || (b.last_message_ms - a.last_message_ms));
  return { ok: true, role: wsRole(ws), me: "u-ann", shortcuts: [ { label: "Ship it", action: "ship" } ], threads, more: null, people };
}

function wsRole(ws) {
  return ws === state.beta ? "member" : "owner";
}

function bell(ws) {
  const items = Object.values(ws.threads).map((t) => {
    const msgs = ws.messages[t.id] || [];
    const agentMsgs = msgs.filter((m) => m.author.kind === "agent");
    const last = agentMsgs[agentMsgs.length - 1];
    if (!last) return null;
    const pending = msgs.some((m) => m.card && m.card.state === "pending");
    return { kind: "thread", subject: String(t.id), line: pending ? "The agent asks to ship" : "The agent wrote", sub: t.title, path: `/w/acme/t/${t.id}`,
      latest_ms: last.at_ms, unread: last.id > (ws.reads[t.id] || 0), card: pending, note: false, excerpt: last.body };
  }).filter(Boolean).sort((a, b) => b.latest_ms - a.latest_ms);
  return { ok: true, unread: items.filter((i) => i.unread).length, items, more: false };
}

function svg(id, w, h) {
  const hue = (id * 47) % 360;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}"><rect width="100%" height="100%" fill="hsl(${hue} 60% 70%)"/><rect x="8%" y="8%" width="84%" height="20%" rx="16" fill="hsl(${hue} 50% 45%)"/><text x="50%" y="60%" font-family="sans-serif" font-size="${Math.round(w / 8)}" text-anchor="middle" fill="hsl(${hue} 40% 20%)">#${id}</text></svg>`;
}

function shell(me) {
  const css = fs.existsSync(path.join(staticDir, "assets/css/app.css")) ? "/assets/css/app.css" : "";
  const esc = (s) => s.replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;");
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="csrf-token" content="${CSRF}">
<meta name="me" content="${esc(JSON.stringify(me))}">
<title>Aveline</title>
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="stylesheet" href="${css}">
<script defer src="/assets/js/app.js"></script>
</head>
<body>
</body>
</html>
`;
}

const types = { ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".woff2": "font/woff2", ".png": "image/png", ".ico": "image/x-icon", ".txt": "text/plain", ".webmanifest": "application/manifest+json" };

function send(res, status, body, type = "application/json") {
  res.writeHead(status, { "content-type": type, "cache-control": "no-store" });
  res.end(typeof body === "string" ? body : JSON.stringify(body));
}

function unknown(res) {
  send(res, 404, { ok: false, error: { code: "not_found", message: "Nothing is here." } });
}

function readBody(req) {
  return new Promise((resolve) => {
    let data = "";
    req.on("data", (c) => (data += c));
    req.on("end", () => {
      try { resolve(JSON.parse(data || "{}")); } catch (_) { resolve({}); }
    });
  });
}

let nextId = 1000;

async function papi(req, res, url) {
  const parts = url.pathname.split("/").filter(Boolean); // papi, workspaces, slug, ...
  if (url.pathname === "/papi/me") {
    return send(res, 200, { ok: true, csrf: CSRF, user: { email: "ann@example.com", username: "ann", workspaces: [ ACME, BETA ] } });
  }
  if (parts[1] !== "workspaces" || !state[parts[2]]) return unknown(res);
  const ws = state[parts[2]];
  const rest = parts.slice(3);
  const q = url.searchParams;
  if (req.method === "GET") {
    if (rest.length === 0) return send(res, 200, listing(ws, q));
    if (rest[0] === "threads" && rest.length === 2) {
      const t = ws.threads[rest[1]];
      if (!t) return unknown(res);
      return send(res, 200, { ok: true, role: wsRole(ws), me: "u-ann", thread: threadJson(ws, t), pinned: t.pinned, shortcuts: [], messages: ws.messages[t.id] || [], more: false, people, reactions: reactionKinds, doc_events: [] });
    }
    if (rest[0] === "releases") {
      const list = ws === state.acme ? releases : [];
      return send(res, 200, { ok: true, live: { version: list[0] ? list[0].version : null, sha: list[0] ? list[0].sha : null, shipped_at_ms: list[0] ? list[0].shipped_at_ms : null, build_sha: list[0] ? list[0].sha : null, matches: true, unrecorded: false }, releases: list, more: null });
    }
    if (rest[0] === "bell") return send(res, 200, bell(ws));
    if (rest[0] === "files") {
      const id = Number(rest[1]);
      const dims = { 901: [780, 1688], 902: [780, 1688] }[id] || [1200, 800];
      return send(res, 200, svg(id, dims[0], dims[1]), "image/svg+xml");
    }
    return unknown(res);
  }
  if (req.headers["x-csrf-token"] !== CSRF) return send(res, 403, { ok: false, error: { code: "csrf", message: "Refresh the page." } });
  const body = await readBody(req);
  const find = (id) => Object.values(ws.messages).flat().find((m) => m.id === Number(id));
  if (rest[0] === "threads" && rest.length === 3) {
    const t = ws.threads[rest[1]];
    if (!t) return unknown(res);
    switch (rest[2]) {
      case "read": ws.reads[t.id] = body.message_id || ws.reads[t.id]; return send(res, 200, { ok: true });
      case "pin": t.pinned = true; return send(res, 200, { ok: true });
      case "unpin": t.pinned = false; return send(res, 200, { ok: true });
      case "archive": t.archived = true; return send(res, 200, { ok: true });
      case "unarchive": t.archived = false; return send(res, 200, { ok: true, thread: threadJson(ws, t) });
      case "title": t.title = String(body.title || t.title); return send(res, 200, { ok: true, thread: threadJson(ws, t) });
      case "messages": {
        const m = message({ id: nextId++, thread_id: t.id, author: ann, body: String(body.text || ""), client_ref: body.client_ref || null, at_ms: Date.now() });
        ws.messages[t.id].push(m);
        return send(res, 200, { ok: true, message: m, thread: threadJson(ws, t) });
      }
    }
  }
  if (rest[0] === "threads" && rest.length === 5 && rest[2] === "forms") {
    const m = find(Object.values(ws.messages).flat().find((x) => x.form && x.form.id === Number(rest[3])).id);
    m.form.state = "answered";
    m.form.answers = body.answers;
    m.form.answered_by = { name: "ann" };
    m.form.answered_at_ms = Date.now();
    const reply = message({ id: nextId++, thread_id: m.thread_id, author: ann, body: "Answered the questions above.", answers_to: m.form.id, at_ms: Date.now() });
    ws.messages[m.thread_id].push(reply);
    // as PR 2's server: the form's own message, answered, and the answer
    return send(res, 200, { ok: true, message: m, answer: reply });
  }
  if (rest[0] === "messages" && rest[2] === "answer") {
    const m = find(rest[1]);
    if (!m || !m.card) return unknown(res);
    if (m.card.state !== "pending") return send(res, 409, { ok: false, error: { code: "answered", message: "Someone answered it first." } });
    m.card.state = body.answer === "approve" ? "approved" : "declined";
    m.card.answered_by = "ann";
    m.card.answered_at_ms = Date.now();
    return send(res, 200, { ok: true, card: m });
  }
  if (rest[0] === "messages" && rest[2] === "react") {
    const m = find(rest[1]);
    if (!m) return unknown(res);
    const r = m.reactions.find((x) => x.reaction === body.reaction);
    if (r && r.by.some((p) => p.id === "u-ann")) { r.count -= 1; r.by = r.by.filter((p) => p.id !== "u-ann"); }
    else if (r) { r.count += 1; r.by.push({ id: "u-ann", name: "ann" }); }
    else m.reactions.push({ reaction: body.reaction, count: 1, by: [ { id: "u-ann", name: "ann" } ] });
    m.reactions = m.reactions.filter((x) => x.count > 0);
    return send(res, 200, { ok: true, message_id: m.id, reactions: m.reactions });
  }
  if (rest[0] === "bell" && rest[1] === "read") {
    for (const i of body.items || []) {
      const msgs = ws.messages[i.subject] || [];
      if (msgs.length) ws.reads[i.subject] = msgs[msgs.length - 1].id;
    }
    return send(res, 200, { ok: true, unread: bell(ws).unread });
  }
  if (rest[0] === "threads" && rest.length === 1) {
    const id = Math.max(...Object.keys(ws.threads).map(Number), 0) + 1;
    const t = { id, title: String(body.text || "New thread").slice(0, 40), started_by: "u-ann", pinned: false, archived: false };
    ws.threads[id] = t;
    const m = message({ id: nextId++, thread_id: id, author: ann, body: String(body.text || ""), client_ref: body.client_ref || null, at_ms: Date.now() });
    ws.messages[id] = [ m ];
    return send(res, 200, { ok: true, message: m, thread: threadJson(ws, t) });
  }
  return unknown(res);
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, "http://stub");
  if (url.pathname.startsWith("/papi/")) return papi(req, res, url);
  const file = path.join(staticDir, path.normalize(url.pathname));
  if (file.startsWith(staticDir) && fs.existsSync(file) && fs.statSync(file).isFile()) {
    res.writeHead(200, { "content-type": types[path.extname(file)] || "application/octet-stream" });
    return fs.createReadStream(file).pipe(res);
  }
  // The shell, for every page address: the reader as the walk asks
  // (the `avl_stub=guest` cookie: a stranger).
  const cookie = req.headers.cookie || "";
  const me = /avl_stub=guest/.test(cookie)
    ? { signed_in: false, username: null, workspaces: [] }
    : { signed_in: true, username: "ann", workspaces: [ ACME, BETA ] };
  send(res, 200, shell(me), "text/html; charset=utf-8");
});

if (require.main === module) {
  const port = Number(process.env.PORT || 4785);
  server.listen(port, "127.0.0.1", () => console.log(`stub on http://localhost:${port}`));
}

module.exports = { server, reset, ACME, BETA };
