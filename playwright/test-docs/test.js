// The docs smoke (playwright/lanes.txt, lane 1, after test-chat): a
// workspace's Docs and Queries against the real server, on the shared
// two-pane frame. An owner makes a doc and edits it with a why and a
// question; the deployer edits it through its key, with a thread (the
// quiet line); History shows the three versions with who wrote each,
// person or agent; a search by another form of a word finds the question
// first, its words marked; a chat message references the doc (a chip);
// a tag with a position and a saved view drawn as a board; a second
// workspace sees none of it. Then queries: the owner adds a connection in
// Settings (to a scratch database, `<lane database>_q`, read through a
// read-only login of its own, `<lane database>_qr`), tests it, saves a query
// on it, runs it, and a chart of it draws in a doc and in a message: the
// message's bubble spans the column (1280, 390, 320), its **words** bold,
// and the thread's height the same while the chart waits and once drawn.
// At 1280 and 390, dark. Then the rail's filters (`filters`, below), at
// both widths, on 61 docs: two tags picked without the list closing, then
// two of one scope in one chip, how many past a page, what is on still in sight with the list scrolled to
// its end, a view of two of a scope narrowed to one, a view kept while a
// doc of it is read (back and forward, and a reload), Save as view, Manage
// tags and its way back. Then a board's cards moved (`moves`, below), by
// mouse at 1280 and by finger at 390, and a board that follows another
// person and an agent (`live`). Then the reader's own pins (`pins`, below),
// at both widths, on 31 docs: a doc from the second page and one open, two
// views (by key in the menu), as drawn from the first paint after a reload,
// live in a second tab, never to a second person or an agent, and a press
// that fails put back and said. Then answers that come late (`late`, below):
// a board changed between its reading and the lobby's join, a list from
// before a press, and one workspace's in the next. Then what the tab asks before it
// closes for (`guards`, below), and where a file can be dropped (`drops`).
// Then Skills (`skills`, below): an owner at
// 1280, a member at 390 and a stranger; the deployer syncs two skills
// through its key and the open page shows them live; one opened reads as
// Markdown (a heading, a code block) without its frontmatter, with its
// other files listed; the member, through the drawer, presses Sync and
// both pages say who asked, live, nothing moving; a second sync clears it
// live and the open skill's changed words arrive; a skill the sync removed
// is the section's not-found; the stranger gets the unknown page. It
// throws on the first thing that is wrong.
//
// It runs on a server of its own on a fresh lane database
// (playwright/lib/guard.js), whose QUERY_CONNECTION_ALLOW lets a
// connection reach this machine (bin/check sets it):
//
//   bin/check --smokes
//   PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 QUERY_CONNECTION_ALLOW=localhost,127.0.0.1/32 \
//     node playwright/test-docs/test.js        # against a server started with the same
//
// The scratch database and its login are made here with psql, named from
// the lane's (so the guard's refusal of anything else holds), and dropped
// when the smoke ends; a Postgres user that may not create roles skips the
// queries half, and says so. Screenshots go to
// playwright/screenshots/test-docs (or $SHOTS).
const { BASE: base, launch, serverUp, stableBox, stableProp, fieldOk } = require("../lib/browser");
const { frameHolds } = require("../lib/frame");
const { execFileSync } = require("child_process");
const crypto = require("crypto");
const fs = require("fs");
const path = require("path");

const database = process.env.AVELINE_DEV_DATABASE;
const queryDb = `${database}_q`;
// The smoke's own read-only login, named from the lane's database (never a
// fixed cluster-wide name), made here and dropped when the smoke ends.
const ROLE = `${database}_qr`;
const ROLE_PASSWORD = `pw_${Date.now().toString(36)}`;
const shots = process.env.SHOTS || path.join(__dirname, "..", "screenshots", "test-docs");
fs.mkdirSync(shots, { recursive: true });

function check(ok, what) {
  if (!ok) throw new Error(`FAILED: ${what}`);
  console.log(`  ok  ${what}`);
}

function psql(db, statement) {
  return execFileSync("psql", ["-qtA", "-v", "ON_ERROR_STOP=1", "-d", db, "-c", statement], { encoding: "utf8" }).trim();
}

// Polls a condition (no fixed sleep): resolves when it holds, throws after 10 s.
async function until(what, holds) {
  const end = Date.now() + 10000;
  while (Date.now() < end) {
    if (await holds()) return;
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error(`FAILED: waited for ${what}`);
}

// A chart drawn to its end (ECharts animates its first draw): its
// `finished` after one more render, so a still never catches it half-way.
async function chartDrawn(page, selector) {
  await page.waitForSelector(`${selector} canvas`, { timeout: 15000 });
  await page.waitForFunction((sel) => !!document.querySelector(sel)?._chart, selector);
  await page.evaluate(
    (sel) =>
      new Promise((done) => {
        const chart = document.querySelector(sel)._chart;
        chart.on("finished", () => done(true));
        chart.resize({ animation: { duration: 0 } });
      }),
    selector,
  );
}

async function shoot(page, name) {
  await page.screenshot({ path: `${shots}/${name}.png` });
}

async function browserFor(browser, width, email, isMobile = false) {
  const ctx = await browser.newContext({ viewport: { width, height: width < 600 ? 844 : 800 }, colorScheme: "dark", hasTouch: width < 600, isMobile });
  const page = await ctx.newPage();
  const errors = [];
  let echarts = 0;
  page.on("pageerror", (e) => errors.push(e.message));
  page.on("request", (r) => r.url().includes("/vendor/echarts") && (echarts += 1));
  await page.goto(`${base}/dev/login-as/${encodeURIComponent(email)}?to=/`);
  await page.waitForSelector(".av-bar, .av-shell");
  const me = await (await page.request.get(`${base}/papi/me`)).json();
  return { ctx, page, errors, csrf: me.csrf, user: me.user, echarts: () => echarts };
}

async function papi(who, method, pathname, body) {
  const res = await who.page.request.fetch(`${base}${pathname}`, {
    method,
    headers: { "x-csrf-token": who.csrf, "content-type": "application/json" },
    data: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  if (!res.ok()) throw new Error(`${method} ${pathname}: ${res.status()} ${text}`);
  return JSON.parse(text);
}

// Inside a workspace on a phone, the sections are in the drawer.
async function section(page, key) {
  if (await page.locator("#nav-open").isVisible()) await page.click("#nav-open");
  await page.click(`#nav-${key}`);
}

// The queries' scratch database and its read-only login, both named from
// the lane's database: made fresh before the walks, dropped after. A
// Postgres user that may not create roles skips the queries half.
const scratch = { ready: false, why: "" };

function makeScratch() {
  const may = psql("postgres", "SELECT rolsuper OR rolcreaterole FROM pg_roles WHERE rolname = current_user");
  if (may !== "t") {
    scratch.why = "this Postgres user may not create a role for the scratch login";
    return;
  }
  dropScratch();
  psql("postgres", `CREATE ROLE "${ROLE}" LOGIN PASSWORD '${ROLE_PASSWORD}' NOSUPERUSER NOCREATEDB NOCREATEROLE`);
  psql("postgres", `CREATE DATABASE "${queryDb}"`);
  psql(queryDb, `CREATE TABLE signups (day date, n int); INSERT INTO signups VALUES ('2026-12-01', 3), ('2026-12-02', 5), ('2026-12-03', 4); GRANT CONNECT ON DATABASE "${queryDb}" TO "${ROLE}"; GRANT USAGE ON SCHEMA public TO "${ROLE}"; GRANT SELECT ON signups TO "${ROLE}";`);
  scratch.ready = true;
}

function dropScratch() {
  psql("postgres", `DROP DATABASE IF EXISTS "${queryDb}" WITH (FORCE)`);
  psql("postgres", `DROP ROLE IF EXISTS "${ROLE}"`);
}

async function run(browser, width) {
  const tag = `${width}`;
  const id = Date.now().toString(36);
  console.log(`walk ${tag}`);
  const owner = await browserFor(browser, width, `docs-owner-${id}@example.com`);
  const made = [];
  for (const name of [`Docs ${id}`, `Other ${id}`]) {
    made.push((await papi(owner, "POST", "/papi/workspaces", { name, slug: name.toLowerCase().replace(/\s+/g, "-") })).workspace);
  }
  const [wa, wb] = made;
  owner.csrf = (await (await owner.page.request.get(`${base}/papi/me`)).json()).csrf;
  const key = (await papi(owner, "POST", `/papi/workspaces/${wa.slug}/agents/deployer`, {})).key;
  const agent = async (method, pathname, body) => {
    const res = await fetch(`${base}/api/workspaces/${wa.slug}/agent${pathname}`, {
      method,
      headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
      body: body ? JSON.stringify(body) : undefined,
    });
    const text = await res.text();
    if (!res.ok) throw new Error(`agent ${method} ${pathname}: ${res.status} ${text}`);
    const answer = JSON.parse(text);
    // A search with a thread of the agent's own leaves a line there. One
    // that says it left none (the write failed; the server logs why) is
    // said here, at once, not found out thirty seconds later as a line
    // that never comes.
    if (/[?&]thread_id=/.test(pathname) && answer.recorded === false) throw new Error(`agent ${method} ${pathname}: the search was not recorded (recorded: false)${notRecorded()}`);
    return answer;
  };
  // What the server says of searches it did not record, and the thread's
  // lines as the database holds them: for a line that did not come.
  const notRecorded = () => {
    const log = process.env.AVELINE_SMOKE_SERVER_LOG;
    let said = "";
    try {
      if (log) said = fs.readFileSync(log, "utf8").split("\n").filter((l) => /search (was not recorded|is recorded again)/.test(l)).slice(-5).join("\n    ");
    } catch (_) {}
    return `\n  server log: ${log ? said || "nothing of a search not recorded" : "(AVELINE_SMOKE_SERVER_LOG is unset)"}`;
  };
  const searchRows = (threadId) => {
    try {
      return psql(database, `SELECT coalesce(string_agg(s.id || ' ' || s.place || ' "' || s.q || '" ' || s.found || ' ' || s.inserted_at, '; ' ORDER BY s.id), 'none') FROM agent_searches s WHERE s.thread_id = ${Number(threadId)}`);
    } catch (e) {
      return `(not read: ${e.message.split("\n")[0]})`;
    }
  };

  // A doc, made in the page by a person.
  await owner.page.goto(`${base}/w/${wa.slug}`);
  await owner.page.waitForSelector("#av-inbox");
  await section(owner.page, "docs");
  await owner.page.waitForSelector("#av-docs .av-doc-row");
  // The skeleton (playwright/lib/frame.js), at 1280: one line under the
  // rail's head and the content's, one even row of sections.
  const skeleton = async (where, opts) => {
    if (width === 1280) await frameHolds(owner.page, check, where, opts);
  };
  await skeleton("Docs, no doc picked");
  if (width >= 600) check((await owner.page.locator("#nav-docs").getAttribute("class")).includes("is-on"), "Docs is lit in the bar");
  check((await owner.page.locator(".av-doc-first").count()) >= 1, "the orientation leads the list, marked");
  await owner.page.click("#av-doc-new");
  await owner.page.fill("#av-doc-title-input", "Tile sizes");
  await owner.page.fill("#av-doc-body-input", "# Tile sizes\n\nA level's tile is 48px: five a row on a phone.");
  await owner.page.fill("#av-doc-why", "Write down the tile size");
  await owner.page.click("#av-doc-save");
  await owner.page.waitForSelector("#av-doc-page #av-doc-by");
  const slug = owner.page.url().split("/docs/")[1];
  check(slug === "tile-sizes", "the doc lives at /docs/tile-sizes");
  check(/PERSON/.test(await owner.page.textContent("#av-doc-by")), "v1 says a person wrote it");

  // Edited in the page, with a why and a question.
  await owner.page.click("#av-doc-edit");
  await owner.page.waitForSelector("#av-doc-editor");
  await owner.page.fill("#av-doc-body-input", "# Tile sizes\n\nA level's tile is 48px: five a row on a phone. On a tablet, 56px.");
  await owner.page.fill("#av-doc-questions", "How big should a tile be?");
  await owner.page.fill("#av-doc-why", "Add the tablet size");
  await shoot(owner.page, `${tag}-03-editor`);
  await owner.page.click("#av-doc-save");
  await owner.page.waitForSelector("#av-doc-answers");
  check((await owner.page.textContent("#av-doc-answers")).includes("How big should a tile be?"), "the doc answers its question");

  // The deployer edits it through its key, against a thread: the quiet line.
  const msg = await agent("POST", "/messages", { title: "Tiles", text: "I will note the phone size too." });
  const threadId = msg.thread.id;
  const current = await agent("GET", `/docs/${slug}`);
  await agent("POST", `/docs/${slug}`, { base: current.doc.version, why: "Note the phone's width", body: current.doc.body + "\n\nAt 320 wide, four a row.", thread: threadId });
  await owner.page.goto(`${base}/w/${wa.slug}/docs/${slug}/history`);
  await owner.page.waitForSelector("#av-doc-versions");
  const v3 = await owner.page.textContent("#av-doc-ver-3");
  const v1 = await owner.page.textContent("#av-doc-ver-1");
  check(/Note the phone's width/.test(v3) && /AGENT/.test(v3) && /the deployer/i.test(v3), "History: v3 the deployer's, AGENT, its why");
  check(/Write down the tile size/.test(v1) && /PERSON/.test(v1) && /owner/.test(v1) && !/AGENT/.test(v1), "History: v1 a person's, PERSON, owner then, its why");
  await shoot(owner.page, `${tag}-04-history`);
  await owner.page.goto(`${base}/w/${wa.slug}/docs/${slug}`);
  await owner.page.waitForSelector("#av-doc-by");
  await skeleton("Docs, a doc open");
  await shoot(owner.page, `${tag}-02-doc`);

  // A search by another form of a word: the question first, marked.
  await owner.page.goto(`${base}/w/${wa.slug}/docs`);
  // Docs has no search box: its Search button opens the Search Desk set to
  // docs (test-search is the Desk's own smoke).
  await owner.page.waitForSelector("#av-docs-search");
  check((await owner.page.locator("#av-docs-q").count()) === 0, "Docs has no search box");
  await owner.page.click("#av-docs-search");
  await owner.page.waitForSelector("#av-desk-q");
  check((await owner.page.getAttribute("#av-desk-in-docs", "aria-pressed")) === "true", "its Search button opens the Search Desk, set to docs");
  await owner.page.fill("#av-desk-q", "tiles");
  await owner.page.waitForSelector(`#av-desk-r-d-${slug}`);
  check((await owner.page.locator(`#av-desk-r-d-${slug} mark`).count()) >= 1, "a search for \"tiles\" finds the question about a tile, marked");
  await shoot(owner.page, `${tag}-05-search`);
  await owner.page.keyboard.press("Escape");
  await owner.page.waitForSelector("#av-desk", { state: "detached" });

  // The doc in the chat: a chip in a message, and the agent's quiet line.
  await owner.page.goto(`${base}/w/${wa.slug}/t/${threadId}`);
  await owner.page.waitForSelector("#av-log");
  await owner.page.waitForSelector(".av-doc-line");
  check((await owner.page.textContent(".av-doc-line")).includes("Note the phone's width"), "the agent's doc write is a quiet line in its thread");
  await owner.page.fill("#av-input", `See #doc:${slug}`);
  await owner.page.click("#av-send");
  await owner.page.waitForSelector(".av-ref-doc");
  check((await owner.page.textContent(".av-ref-doc")).includes("Tile sizes"), "a #doc: reference is a chip with the doc's title");
  await shoot(owner.page, `${tag}-06-doc-in-chat`);
  // The message is saved (no longer the page's own pending row) before
  // the agent searches: a search recorded in the instant before the
  // message stands before it in the thread, the next one after it, and
  // the two are then two lines with a message between, not one fold.
  await owner.page.waitForFunction(() => !document.querySelector(".is-pending") && !!document.querySelector("[data-msg-id] .av-ref-doc"));

  // The agent's searches for this thread (docs/client.md, "An agent's
  // searches"): each appears while the person watches, as a quiet line
  // and no message; a second folds into the first; the fold opens by
  // the keyboard; a reload reads them back.
  const unreadBefore = await owner.page.locator(".av-item.is-unread").count();
  const said = await owner.page.locator(".av-msg").count();
  await agent("GET", `/docs?q=tiles&thread_id=${threadId}`);
  await owner.page.waitForSelector(".av-search-line");
  const one = await owner.page.textContent(".av-search-line");
  check(/searched docs for “tiles” · \d+ found/.test(one), `an agent's search with the thread is a quiet line as it happens: ${one}`);
  check((await owner.page.getAttribute(".av-search-line", "aria-live")) === "off", "the line is not read out as it arrives");
  // By the keyboard alone: back from the composer, a Tab at a time, to the line.
  await owner.page.focus("#av-input");
  for (let i = 0; i < 60 && !(await owner.page.evaluate(() => document.activeElement.matches(".av-search-line-btn"))); i++) await owner.page.keyboard.press("Shift+Tab");
  check(await owner.page.evaluate(() => document.activeElement.matches(".av-search-line-btn")), "the line is reached by Tab");
  await owner.page.waitForFunction(() => { const t = document.querySelector("#av-tip"); return t && t.getBoundingClientRect().width > 0 && /\d:\d\d/.test(t.textContent); });
  check(true, "the line's time is its tip, by the keyboard's focus");
  await owner.page.evaluate(() => document.activeElement.blur());
  await agent("GET", `/doc-questions?q=nothing-such-here&thread_id=${threadId}`);
  await owner.page.waitForSelector("button.av-search-line-btn").catch(async (e) => {
    // The second search did not fold into the line: what was written,
    // what the server said, and what the page shows.
    const lines = await owner.page.locator(".av-search-line").allInnerTexts().catch(() => []);
    throw new Error(`${e.message.split("\n")[0]}\n  agent_searches of thread ${threadId}: ${searchRows(threadId)}${notRecorded()}\n  the page's lines: ${JSON.stringify(lines)}`);
  });
  check((await owner.page.locator(".av-search-line").count()) === 1, "the next search folds into the same line");
  check((await owner.page.textContent("button.av-search-line-btn")).includes("searched 2 times: tiles, nothing-such-here"), "the fold says how many times and for what");
  check((await owner.page.locator(".av-msg").count()) === said && (await owner.page.locator(".av-item.is-unread").count()) === unreadBefore, "a search is no message: none added, nothing unread");
  await agent("GET", `/docs?q=tiles`);
  await owner.page.focus("button.av-search-line-btn");
  await owner.page.keyboard.press("Enter");
  await owner.page.waitForSelector(".av-search-steps");
  check((await owner.page.locator(".av-search-step").count()) === 2, "Enter opens the fold: one row a search; a search without the thread is no row");
  check((await owner.page.locator(".av-search-step.is-none").count()) === 1, "the search that found nothing is dimmed");
  // Twelve more, each of other words: the open list stays 280px tall at most and scrolls in itself.
  for (let i = 0; i < 12; i++) await agent("GET", `/docs?q=tiles+${i}&thread_id=${threadId}`);
  await owner.page.waitForFunction(() => document.querySelectorAll(".av-search-step").length === 14);
  const box = await owner.page.evaluate(() => { const l = document.querySelector(".av-search-steps"); return { h: l.getBoundingClientRect().height, scroll: l.scrollHeight }; });
  check(box.h <= 280 && box.scroll > box.h, `a long fold is ${box.h}px tall and scrolls in itself (${box.scroll}px of rows)`);
  check((await owner.page.evaluate(() => [...document.querySelectorAll(".av-search-line *")].filter((e) => e.tabIndex >= 0).length)) === 2, "an open fold of fourteen is two stops for the keyboard: its button and its list (its rows, links to the Search Desk, are reached by the arrows)");
  // The open fold is no trap: the wheel over it, at its end, moves the thread.
  const full = owner.page.viewportSize();
  await owner.page.setViewportSize({ width: full.width, height: 440 });
  const over = await owner.page.evaluate(() => {
    const log = document.querySelector("#av-log"), list = document.querySelector(".av-search-steps");
    list.scrollTop = 0;
    log.scrollTop = log.scrollHeight;
    const r = log.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
    return { x, y, top: log.scrollTop, onList: !!document.elementFromPoint(x, y).closest(".av-search-steps") };
  });
  check(over.onList && over.top > 0, `the pointer is over the open fold, the thread scrolled down (${over.top}px)`);
  await owner.page.mouse.move(over.x, over.y);
  await owner.page.mouse.wheel(0, -600);
  await owner.page.waitForFunction((top) => document.querySelector("#av-log").scrollTop < top, over.top);
  check(true, "the wheel over an open fold, past its end, moves the thread");
  await owner.page.setViewportSize(full);
  check((await owner.page.locator(".av-search-line a[href*='/search?q=']").count()) === 14, "each row is a link to the Search Desk");
  await shoot(owner.page, `${tag}-06b-agent-searches`);
  await owner.page.reload();
  await owner.page.waitForSelector("button.av-search-line-btn");
  check((await owner.page.textContent("button.av-search-line-btn")).includes("searched 14 times"), "read again, the searches are still the thread's");
  // The fold is the last thing in the thread, the thread at its end and at rest
  // (read again, nothing gliding): opened,
  // its list would be below the pane, so it is brought into view.
  // (The window is made short, so this short thread is taller than its pane.)
  const tall = owner.page.viewportSize();
  await owner.page.setViewportSize({ width: tall.width, height: 360 });
  const lastThing = await owner.page.evaluate(() => {
    const log = document.querySelector("#av-log"), btn = document.querySelector("button.av-search-line-btn");
    log.scrollTop = log.scrollHeight;
    return log.scrollHeight > log.clientHeight + 40 && [...log.querySelectorAll(".av-msg")].every((m) => m.getBoundingClientRect().top < btn.getBoundingClientRect().top);
  });
  check(lastThing, "the fold is the last thing in a thread taller than its pane");
  await owner.page.click("button.av-search-line-btn");
  await owner.page.waitForSelector(".av-search-steps");
  const shown = await owner.page
    .waitForFunction(() => {
      const log = document.querySelector("#av-log").getBoundingClientRect(), list = document.querySelector(".av-search-steps").getBoundingClientRect();
      // All of it, or (taller than the pane) from its top.
      return list.top >= log.top - 1 && (list.bottom <= log.bottom + 1 || list.top <= log.top + 1);
    }, null, { timeout: 5000 })
    .then(() => true, () => false);
  const where = await owner.page.evaluate(() => {
    const log = document.querySelector("#av-log").getBoundingClientRect(), list = document.querySelector(".av-search-steps").getBoundingClientRect();
    return `pane ${Math.round(log.top)} to ${Math.round(log.bottom)}, list ${Math.round(list.top)} to ${Math.round(list.bottom)}`;
  });
  check(shown, `a fold opened at the end of the thread is brought into view, not left below the pane (${where})`);
  await owner.page.setViewportSize(tall);

  // A tag with a position, a view, the view as a board.
  await papi(owner, "POST", `/papi/workspaces/${wa.slug}/doc-tags`, { slug: "status:draft", description: "Being written", position: 2 });
  await papi(owner, "POST", `/papi/workspaces/${wa.slug}/doc-tags`, { slug: "status:done", description: "Settled", position: 1 });
  const saved = await agent("GET", `/docs/${slug}`);
  await papi(owner, "POST", `/papi/workspaces/${wa.slug}/docs/${slug}`, { base: saved.doc.version, why: "Mark it a draft", tags: ["status:draft"] });
  const view = (await papi(owner, "POST", `/papi/workspaces/${wa.slug}/doc-views`, { name: "Status", group_by: "status", layout: "board" })).view;
  await owner.page.goto(`${base}/w/${wa.slug}/docs?view=${view.slug}`);
  await owner.page.waitForSelector("#av-board");
  check((await owner.page.locator(".av-chat.is-whole").count()) === 1, "a board takes the whole width");
  const cols = await owner.page.locator("#av-board [class*='av-board-col']").allTextContents();
  check(cols.length >= 2 && cols[0].includes("status:done"), "the board's columns follow the tags' positions (done, then draft)");
  check((await owner.page.textContent("#av-board")).includes("Tile sizes"), "the doc sits on the board");
  await shoot(owner.page, `${tag}-07-board`);

  // Another workspace sees none of it.
  await owner.page.goto(`${base}/w/${wb.slug}/docs`);
  await owner.page.waitForSelector("#av-docs .av-doc-row");
  check((await owner.page.locator(`#av-doc-row-${slug}`).count()) === 0, "the second workspace's docs hold none of the first's");

  // Queries' frame, whether or not a scratch database is there to query.
  await section(owner.page, "queries");
  await owner.page.waitForSelector("#av-query-new");
  await skeleton("Queries, no query picked");

  // Queries, on a connection to a scratch database.
  if (!scratch.ready) {
    console.log(`  --  queries skipped: ${scratch.why}`);
  } else {
    await owner.page.goto(`${base}/w/${wa.slug}/settings`);
    await owner.page.waitForSelector("#conn-add");
    await owner.page.click("#conn-add");
    await owner.page.fill("#conn-new-name", "metrics");
    await owner.page.fill("#conn-new-description", "The product's numbers");
    await owner.page.fill("#conn-new-url", `postgres://${ROLE}:<password>@127.0.0.1:5432/${queryDb}?sslmode=disable`);
    await owner.page.fill("#conn-new-password", ROLE_PASSWORD);
    await owner.page.fill("#conn-new-why", "Read the sign-ups");
    await owner.page.click("#conn-add-save");
    await owner.page.waitForSelector("#conn-metrics");
    await owner.page.click("#conn-test-metrics");
    await owner.page.waitForSelector("#conn-test-result-metrics li");
    const said = await owner.page.textContent("#conn-test-result-metrics");
    check(/Reached the database/.test(said), `the test says what the guard found (${said.replace(/\s+/g, " ").slice(0, 120)})`);
    await shoot(owner.page, `${tag}-10-connections`);

    // Edit: a URL that dials elsewhere makes the password required, says
    // why, and the form keeps its height (at the default width and 320).
    await owner.page.click("#conn-edit-metrics");
    await owner.page.waitForSelector("#conn-edit-form-metrics");
    // Measured once the form is drawn and still: right after a resize the
    // page lays itself out again (the frame is Elm's reading of the width).
    const formHeight = async () => (await stableBox(owner.page, "#conn-edit-form-metrics")).height;
    const url0 = await owner.page.inputValue("#conn-edit-url-metrics");
    for (const width of [null, 320]) {
      const size = owner.page.viewportSize();
      const at = width ? ` at ${width}` : "";
      if (width) {
        // The page draws its phone frame for the new width (Elm's reading
        // of it): typing before that lands in a field about to be replaced.
        await owner.page.setViewportSize({ width, height: size.height });
        await owner.page.waitForSelector("#nav-open", { state: "visible" });
        await stableBox(owner.page, "#conn-edit-form-metrics");
      }
      await owner.page.fill("#conn-edit-url-metrics", url0);
      const h0 = await formHeight();
      check(!(await owner.page.locator("#conn-edit-password-metrics").evaluate((e) => e.required)), `an untouched URL needs no password${at}`);
      await owner.page.fill("#conn-edit-url-metrics", url0.replace("127.0.0.1", "db.example.net"));
      check(await owner.page.locator("#conn-edit-password-metrics").evaluate((e) => e.required), `another host makes the password required${at}`);
      check((await owner.page.textContent("#conn-edit-pw-why-metrics .av-conn-pw-line:not(.is-off)")).includes("give the password again"), `and says why${at}`);
      check(await owner.page.locator("#conn-edit-save-metrics").isDisabled(), `Save waits for the password${at}`);
      check(Math.abs((await formHeight()) - h0) < 0.5, `the form keeps its height${at}`);
      if (width) {
        await shoot(owner.page, `${tag}-10b-connection-edit-320`);
        await owner.page.setViewportSize(size);
      }
    }
    await owner.page.click("#conn-edit-form-metrics .av-agent-btn:not(.is-primary)");
    await owner.page.waitForSelector("#conn-edit-metrics");

    await section(owner.page, "queries");
    await owner.page.waitForSelector("#av-query-new");
    await owner.page.click("#av-query-new");
    await owner.page.fill("#av-query-name", "signups-by-day");
    await owner.page.fill("#av-query-description", "Sign-ups a day");
    await owner.page.selectOption("#av-query-connection", "metrics");
    await owner.page.fill("#av-query-sql-input", "SELECT to_char(day, 'Dy DD') AS day, n FROM signups ORDER BY signups.day");
    await owner.page.fill("#av-query-why", "Count the sign-ups");
    await owner.page.click("#av-query-save");
    await owner.page.waitForSelector("#av-query-page #av-query-on");
    check((await owner.page.textContent("#av-query-by")).includes("PERSON"), "the query's version says a person saved it");
    await owner.page.waitForSelector("#av-query-page table");
    check((await owner.page.locator("#av-query-page table tbody tr").count()) === 3, "a run reads its rows, a table");
    await skeleton("Queries, a query open");
    await shoot(owner.page, `${tag}-08-query-run`);

    // A chart of it, in a doc and in a message (ECharts loads with it).
    const before = owner.echarts();
    const doc2 = await agent("POST", "/docs", { title: "Sign-ups", body: "# Sign-ups\n\n```chart\nquery: signups-by-day\ndraw: bar\nx: day\ny: n\n```\n", why: "Chart the sign-ups" });
    await owner.page.goto(`${base}/w/${wa.slug}/docs/${doc2.doc.slug}`);
    await chartDrawn(owner.page, "av-chart");
    check(owner.echarts() > before || before > 0, "ECharts loaded once a chart came on screen");
    await shoot(owner.page, `${tag}-09-chart-in-doc`);
    await agent("POST", "/messages", { thread_id: threadId, text: "The **numbers**:\n\n```chart\nquery: signups-by-day\ndraw: line\nx: day\ny: n\n```" });
    // The rows are held back until the placeholder has been measured, so
    // the thread's height is compared between the two (nothing may move).
    let release;
    const held = new Promise((r) => (release = r));
    await owner.page.route("**/queries/signups-by-day/run", async (route) => {
      await held;
      await route.continue();
    });
    await owner.page.goto(`${base}/w/${wa.slug}/t/${threadId}`);
    await owner.page.waitForSelector(".av-msg.has-chart .av-chart-skel");
    const logHeight = () => stableProp(owner.page, "#av-log", "scrollHeight");
    const waiting = await logHeight();
    release();
    await chartDrawn(owner.page, ".av-msg-chart av-chart");
    await owner.page.unroute("**/queries/signups-by-day/run");
    check(true, "a chart draws in a message");
    const drawnHeight = await logHeight();
    check(drawnHeight === waiting, `the thread's height is the same waiting and drawn (${waiting}, ${drawnHeight})`);
    check((await owner.page.locator(".av-msg.has-chart .av-text strong").textContent()) === "numbers", "a chart message's **words** are bold, not asterisks");
    // The chart's bubble spans the conversation's column (less the avatar's
    // indent and the reactions' room, kept beside every bubble).
    const spans = async (w) => {
      const edges = (b) => ({ left: b.x, right: b.x + b.width, width: b.width });
      const bubble = edges(await stableBox(owner.page, ".av-msg.has-chart"));
      const column = edges(await stableBox(owner.page, "#av-log .av-rows"));
      check(bubble.width >= column.width - 72 && bubble.right >= column.right - 40, `at ${w} the chart's bubble spans the column (${Math.round(bubble.width)} of ${Math.round(column.width)})`);
    };
    await spans(width);
    if (width < 600) {
      await owner.page.setViewportSize({ width: 320, height: 568 });
      await spans(320);
      await owner.page.setViewportSize({ width, height: 844 });
    }
    await shoot(owner.page, `${tag}-11-chart-in-message`);
  }

  check(owner.errors.length === 0, `no page errors (${owner.errors.join(" | ")})`);
  await owner.ctx.close();
}

// ---- The rail's filters (docs/client.md, "Docs"): the views menu, the
// Filter list and what is on, on more docs than a page.
async function filters(browser, width) {
  const tag = `${width}`;
  const id = Date.now().toString(36);
  console.log(`walk filters ${tag}`);
  const { ctx, page, errors, ...who } = await browserFor(browser, width, `docs-filter-${width}-${id}@example.com`);
  const owner = { page, ...who };
  const ws = (await papi(owner, "POST", "/papi/workspaces", { name: `Filter ${id}`, slug: `filter-${id}` })).workspace;
  owner.csrf = (await (await page.request.get(`${base}/papi/me`)).json()).csrf;
  const W = `/papi/workspaces/${ws.slug}`;
  for (const [slug, color] of [["area:web", "blue"], ["area:data", "green"], ["status:open", "amber"], ["status:done", "green"], ["decision", "violet"], ["runbook", "grey"]])
    await papi(owner, "POST", `${W}/doc-tags`, { slug, color, description: `About ${slug}` });
  // 60 docs: half of them web, a third open and a third done, three in five
  // decisions. (Straight into the lane's database: a person's day has fewer.)
  psql(
    database,
    `INSERT INTO docs (id, workspace_id, base_id, version, slug, title, body, tags, why, actor_kind, inserted_at)
     SELECT nextval('docs_id_seq'), '${ws.id}', currval('docs_id_seq'), 1, 'note-' || i, 'Note ' || i || ' on tiles', 'Words about tiles.',
       array_remove(ARRAY[CASE i % 2 WHEN 0 THEN 'area:web' ELSE 'area:data' END, CASE i % 3 WHEN 0 THEN 'status:open' WHEN 1 THEN 'status:done' END,
         CASE WHEN i % 5 < 3 THEN 'decision' END], NULL), 'First version', 'library', now() AT TIME ZONE 'UTC' - make_interval(hours => i)
     FROM generate_series(1, 60) i`,
  );
  await papi(owner, "POST", `${W}/doc-views`, { name: "Web", tags: ["area:web"], group_by: "status", layout: "list" });
  await papi(owner, "POST", `${W}/doc-views`, { name: "Web board", tags: ["area:web"], group_by: "status", layout: "board" });

  const docs = `${base}/w/${ws.slug}/docs`;
  const title = () => page.locator("#av-views-button").textContent();
  const chips = () => page.locator(".av-on-chip, .av-on-one").evaluateAll((els) => els.map((e) => e.id.replace("av-on-", "")).join(" "));
  const count = () => page.textContent("#av-on-count");
  const focused = () => page.evaluate(() => document.activeElement.id);
  const option = (slug) => page.locator(`[id="av-tag-opt-${slug}"]`);
  const settled = () => page.waitForSelector("#av-docs-rows:not(.is-settling)");
  const pick = async (slug) => {
    await option(slug).click();
    await page.locator(`[id="av-on-${slug}"]`).waitFor();
    await settled();
  };

  await page.goto(docs);
  await page.waitForSelector("#av-docs .av-doc-row");
  check((await title()) === "All docs", "the rail is titled by what it shows: All docs");

  // Two tags, the list open all the while; nothing moves as it opens.
  const bar = await stableBox(page, ".av-docs-bar");
  const first = await stableBox(page, "#av-docs-rows");
  if (width < 600) {
    await page.tap("#av-filter");
    await until("the focus in the list", async () => (await focused()) === "av-tagpick");
    check(true, "a finger opens Filter without raising the keyboard");
  } else {
    await page.click("#av-filter");
    await until("the focus in its box", async () => (await focused()) === "av-tag-find");
    check(true, "Filter opens on its box");
  }
  const bar1 = await stableBox(page, ".av-docs-bar");
  const first1 = await stableBox(page, "#av-docs-rows");
  check(bar.y === bar1.y && bar.width === bar1.width && first.y === first1.y, "opening it moves nothing");
  await pick("decision");
  await pick("status:open");
  check((await chips()) === "decision status:open" && (await page.locator("#av-tagpick").isVisible()), "two tags picked, the list still open");
  check((await count()) === "12 of 61 docs", `the line says how many of every doc (${await count()})`);
  check((await page.locator("#av-filter .av-filter-n").textContent()) === "2", "Filter says two are on");
  await pick("status:done");
  const any = page.locator(".av-on-any");
  check((await any.textContent()) === "status: open or done" && (await chips()) === "decision status:open status:done", "a second status stacks: one chip, any of the two");
  check((await count()) === "24 of 61 docs", `and it widens the list (${await count()})`);
  check((await page.locator('#av-tagpick [aria-selected="true"]').count()) === 3, "the list has all three ticked");
  check((await page.locator("#av-tagpick .av-rail-count").count()) === 0, "and no number");
  await shoot(page, `${tag}-12-filter-open`);
  await pick("runbook");
  await page.locator("#av-docs-none").waitFor();
  check((await count()) === "0 of 61 docs" && (await page.textContent("#av-docs-none")) === "No doc matches.", "a tag that leaves no doc can be picked, and the list says so");
  await option("runbook").click();
  await page.locator('[id="av-on-runbook"]').waitFor({ state: "detached" });
  await settled();
  // Each value is its own button, and what a press there hits: 44px of it
  // under a finger.
  await page.keyboard.press("Escape");
  await page.locator("#av-tagpick").waitFor({ state: "detached" });
  const misses = await any.locator("button").evaluateAll((els, want) =>
    els.filter((e) => {
      const r = e.getBoundingClientRect();
      const [x, y] = [r.x + r.width / 2, r.y + r.height / 2];
      return r.width < want || [-want / 2 + 1, 0, want / 2 - 1].some((d) => !e.contains(document.elementFromPoint(x, y + d)));
    }).length, width < 1024 ? 44 : 24);
  check(misses === 0, "each of its two has room for a finger");
  await page.locator('[id="av-on-status:open"]').click();
  await any.waitFor({ state: "detached" });
  await settled();
  check((await chips()) === "decision status:done" && (await count()) === "12 of 61 docs", "one taken off leaves the other, a chip by itself");
  await page.click("#av-filter");

  // By the keyboard: find one, Enter, Escape; the focus goes back.
  await page.fill("#av-tag-find", "data");
  await page.keyboard.press("Enter");
  await page.locator('[id="av-on-area:data"]').waitFor();
  await settled();
  check((await chips()) === "decision status:done area:data", "a tag found by its name, picked with Enter");
  await page.keyboard.press("Escape");
  await page.locator("#av-tagpick").waitFor({ state: "detached" });
  check((await focused()) === "av-filter", "Escape closes it, the focus back on Filter");
  await page.locator('[id="av-on-area:data"]').click();
  await page.locator('[id="av-on-area:data"]').waitFor({ state: "detached" });
  await page.locator('[id="av-on-status:done"]').click();
  await page.locator('[id="av-on-status:done"]').waitFor({ state: "detached" });
  await settled();

  // What is on stays in sight with the list at its end.
  check((await count()) === "36 of 61 docs", `one tag left: ${await count()}`);
  await page.locator("#av-docs").evaluate((e) => e.scrollTo(0, e.scrollHeight));
  await until("the list at its end", () => page.locator("#av-docs").evaluate((e) => e.scrollTop > 0 && e.scrollTop + e.clientHeight >= e.scrollHeight - 1));
  const shown = await page.locator('[id="av-on-decision"]').evaluate((e) => {
    const r = e.getBoundingClientRect();
    return e.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2));
  });
  check(shown, "the tag that is on is in sight with the list scrolled to its end");
  check(await page.locator("#av-on").evaluate((e) => [e, ...e.querySelectorAll("*")].every((x) => x.scrollWidth <= x.clientWidth + 1 || getComputedStyle(x).overflowX !== "auto")), "and nothing there scrolls sideways");
  await shoot(page, `${tag}-13-filter-on-scrolled`);

  // A search inside the filter: the Search Desk, opened from here, is
  // within the tag (a chip there), and one tap takes the tag off.
  await page.click("#av-docs-search");
  await page.waitForSelector(".av-desk-tag");
  check((await page.locator(".av-desk-tag").allInnerTexts()).map((t) => t.trim()).join() === "decision" && (await page.getAttribute("#av-desk-in-docs", "aria-pressed")) === "true", "the Desk opened from a filtered list carries the tag, as a chip");
  await page.fill("#av-desk-q", "tiles");
  const deskFound = async () => Number(((await page.locator("#av-desk-count").innerText().catch(() => "")).match(/(\d+) results?/) || [])[1] || 0);
  await until("the search inside the tag", async () => (await deskFound()) === 36);
  check(/[?&]tag=decision/.test(page.url()), `a search inside the filter: the docs with the tag alone (${await page.locator("#av-desk-count").innerText()})`);
  await page.click('[id="av-desk-tag-decision"]');
  await page.locator(".av-desk-tag").waitFor({ state: "detached" });
  await until("every doc with the words", async () => (await deskFound()) > 36);
  check(!/[?&]tag=/.test(page.url()), `the chip pressed takes the tag off the search (${await page.locator("#av-desk-count").innerText()})`);
  // Two tags filter the search as they filter the list (12 of the 61 docs).
  await page.fill("#av-desk-q", "tiles tag:decision tag:status:open");
  await until("the search inside two tags", async () => (await deskFound()) === 12);
  check(true, "two tags typed: the docs the list shows with both");
  await until("the focus in the box, the chip gone", () => page.evaluate(() => document.activeElement.id === "av-desk-q"));
  await page.keyboard.press("Escape");
  await page.waitForSelector("#av-desk", { state: "detached" });
  check((await chips()) === "decision", "the keys are still the Desk's (the focus went to the box), and back on Docs the list's own filter is as it was");

  // Clear takes the tag off.
  await page.click("#av-on-clear");
  await page.locator("#av-on").waitFor({ state: "detached" });
  check((await focused()) === "av-filter", "Clear takes the tag off");
  await page.waitForSelector("#av-docs-more");

  // The views, by the keyboard; a doc opened from one keeps it.
  await page.click("#av-views-button");
  await page.waitForSelector("#av-views-menu");
  await until("the focus on All docs", async () => (await focused()) === "av-views-all");
  await page.keyboard.press("ArrowDown");
  await until("the focus on the next view", async () => (await focused()) === "av-views-view-web");
  check((await page.textContent("#av-views-view-web .av-rail-count")) === "30", "a view says how many docs it shows");
  check((await page.locator("#av-views-view-web-board .av-rail-board").count()) === 1 && (await page.locator("#av-views-view-web .av-rail-board").count()) === 0, "a board is marked as one");
  await shoot(page, `${tag}-14-views`);
  await page.keyboard.press("Enter");
  await page.waitForURL(`${docs}?view=web`);
  await until("the view's docs", async () => (await count()) === "30 docs");
  check((await title()) === "Web" && (await page.locator("#av-views-menu").count()) === 0, "picking a view names the rail by it");
  await until("the focus back on the title", async () => (await focused()) === "av-views-button");
  check(true, "picked by the keyboard, the focus is back on the title");
  const back = async (to) => {
    // A phone reads one pane at a time: the rail again by the doc's arrow.
    if (width < 1024) {
      await page.click("#av-doc-back");
      await page.waitForURL(to);
    }
  };
  await page.click("#av-doc-row-note-2");
  await page.waitForSelector("#av-doc-page");
  if (width >= 1024) check((await title()) === "Web" && (await count()) === "30 docs", "a doc opened from a view: the rail still says the view");
  await back(`${docs}?view=web`);
  check((await title()) === "Web" && (await page.locator("#av-docs-rows").count()) === 1, "the doc's way back is the view");
  await page.click("#av-views-button");
  check((await page.locator("#av-view-edit").getAttribute("href")).endsWith("/docs/views/web/edit"), "and its menu has Edit view");
  await page.keyboard.press("Escape");
  await until("the focus back on the title", async () => (await focused()) === "av-views-button");

  // Back and forward, then a reload on a doc's own address.
  await page.goto(docs);
  await page.waitForSelector("#av-docs-more");
  await page.click("#av-views-button");
  await page.click("#av-views-view-web");
  await until("the view", async () => (await title()) === "Web");
  await page.goBack();
  await until("All docs again", async () => (await title()) === "All docs" && (await page.locator("#av-on").count()) === 0);
  await page.goForward();
  await until("the view again", async () => (await title()) === "Web" && (await count()) === "30 docs");
  check(true, "back and forward: the title and the docs go together");

  // A tag on top of the view, saved as a view of its own.
  await page.click("#av-filter");
  check((await option("area:web").getAttribute("aria-selected")) === "true" && (await option("area:web").getAttribute("aria-disabled")) === "true", "the view's own tag is on, and stays on");
  await pick("decision");
  await page.keyboard.press("Escape");
  check((await count()) === "18 of 30 docs", `a tag on a view narrows it (${await count()})`);
  const chipsRow = page.locator("#av-on .av-on-chips");
  check((await chipsRow.locator(".av-doc-tag").allTextContents()).join() === "area:web" && (await chips()) === "decision", "the view's own tag stays in sight beside it, plain");
  await shoot(page, `${tag}-14b-on-a-view`);
  await page.click("#av-on-save");
  await page.waitForSelector("#av-view-name");
  const on = await page.locator(".av-view-tags .is-on").allTextContents();
  check(on.sort().join(" ") === "area:web decision", `Save as view starts with the view's tags and the one added (${on.join(", ")})`);
  await until("the focus on its name", async () => (await focused()) === "av-view-name");
  await page.fill("#av-view-name", "Web decisions");
  await page.click("#av-view-save");
  await until("the new view", async () => (await title()) === "Web decisions" && (await count()) === "18 docs");
  check((await chips()) === "", "the new view is on, nothing over it");

  // A view of two of one scope reads the same, plain; one of them picked
  // narrows it.
  await papi(owner, "POST", `${W}/doc-views`, { name: "Moving", tags: ["status:open", "status:done"] });
  await page.goto(`${docs}?view=moving`);
  await until("its docs", async () => (await count()) === "40 docs");
  check((await page.textContent(".av-on-any.is-own")) === "status: open or done" && (await page.locator("#av-on button").count()) === 0, "a view of two of a scope says any of them, with nothing to press");
  await page.click("#av-filter");
  await option("status:open").waitFor();
  const inView = await page.locator("#av-tagpick .av-tagpick-opt").evaluateAll((els) => els.filter((e) => e.textContent.endsWith(" in this view")).map((e) => `${e.id.replace("av-tag-opt-", "")} ${e.getAttribute("aria-selected")}`).join());
  check(inView === "status:done false,status:open false" || inView === "status:open false,status:done false", `the list says which two are in the view, neither ticked (${inView})`);
  await shoot(page, `${tag}-14c-in-this-view`);
  await pick("status:done");
  await page.keyboard.press("Escape");
  check((await count()) === "20 of 40 docs", `one of them picked narrows it (${await count()})`);

  // While the page is open: a tag used for the first time, then the view
  // changed, then deleted, each from elsewhere.
  await page.click("#av-views-button");
  await page.click("#av-views-view-web");
  await until("the view", async () => (await title()) === "Web" && (await count()) === "30 docs");
  await papi(owner, "POST", `${W}/docs`, { title: "How to", body: "Words.", tags: ["area:web", "runbook"], why: "First version" });
  await page.click("#av-filter");
  await pick("runbook");
  check((await count()) === "1 of 31 docs", `a tag first used since can be picked (${await count()})`);
  await page.click("#av-tagpick-clear");
  await settled();
  await page.keyboard.press("Escape");
  await papi(owner, "POST", `${W}/doc-views/web`, { tags: ["area:data"] });
  await page.click("#av-views-button");
  await until("the docs of the view as it is now", async () => (await count()) === "30 docs" && (await page.locator(".av-on-view .av-doc-tag").textContent()) === "area:data");
  const tagged = await page.locator("#av-docs-rows .av-doc-row").evaluateAll((els) => els.every((e) => e.textContent.includes("area:data")));
  check(tagged, "a view changed elsewhere: its new tag over its new docs");
  await page.keyboard.press("Escape");
  await papi(owner, "POST", `${W}/doc-views/web/delete`, {});
  await page.click("#av-views-button");
  await page.waitForSelector("#av-docs-none");
  check((await title()) === "No such view" && (await page.locator("#av-docs-rows").count()) === 0, "a view deleted elsewhere: No such view, and no docs under it");

  // From the menu by the keyboard: a board, then a new view's form. What
  // is typed there outlives a doc.
  await until("the focus in the menu", async () => (await focused()).startsWith("av-views-"));
  await page.keyboard.press("w");
  while ((await focused()) !== "av-views-view-web-board") {
    const from = await focused();
    await page.keyboard.press("ArrowDown");
    await until("the next row", async () => (await focused()) !== from);
  }
  await page.keyboard.press("Enter");
  await page.waitForSelector("#av-board");
  await until("the focus on the board's title", async () => (await focused()) === "av-views-button");
  check(true, "a board picked by the keyboard: the focus on its title");
  await page.keyboard.press("Enter");
  await page.waitForSelector("#av-views-menu");
  await page.click("#av-view-new");
  await until("the focus on the form", async () => (await focused()) === "av-view-name");
  await page.keyboard.type("Half typed");
  await page.goBack();
  await page.waitForSelector("#av-board");
  await page.click("#av-views-button");
  await page.click("#av-view-new");
  await page.waitForSelector("#av-view-name");
  check((await page.inputValue("#av-view-name")) === "Half typed", "a new view half typed is there again");
  await page.goto(docs);
  await page.waitForSelector("#av-docs-more");
  await page.click("#av-views-button");
  await page.click("#av-views-view-web-decisions");
  await until("the view", async () => (await title()) === "Web decisions" && (await count()) === "18 docs");

  // A list that does not come has Retry; the number over the rows is theirs.
  await page.route(/\/docs\?.*counts=1/, (r) => r.fulfill({ status: 503, contentType: "application/json", body: "{}" }));
  await page.click("#av-views-button");
  await page.click("#av-views-all");
  await page.waitForSelector("#av-docs-retry");
  await page.unroute(/\/docs\?.*counts=1/);
  await page.click("#av-docs-retry");
  await page.waitForSelector("#av-docs-more");
  check((await focused()) === "av-filter", "a list that failed, asked again by its Retry");
  await page.click("#av-views-button");
  await page.click("#av-views-view-web-decisions");
  await until("the view", async () => (await title()) === "Web decisions" && (await count()) === "18 docs");

  // Manage tags, and the way back to the same docs.
  await page.click("#av-filter");
  await page.click("#av-tags-manage");
  await page.waitForSelector("#av-tags-rows");
  check(page.url() === `${docs}/tags`, "Manage tags is the tags' own page");
  await shoot(page, `${tag}-15-tags`);
  await page.click("#av-tags-back");
  await until("the view again", async () => (await title()) === "Web decisions" && (await count()) === "18 docs");
  check(true, "its way back is the view it was opened from");

  // Sixteen tags at most: the list says so and takes no other. (Straight
  // into the lane's database: a person's minute has fewer.)
  psql(
    database,
    `INSERT INTO doc_tags (workspace_id, slug, description, color, created_by, updated_kind, updated_by, inserted_at, updated_at)
     SELECT workspace_id, 'kind:' || i, 'Kind ' || i, 'grey', created_by, updated_kind, updated_by, inserted_at, updated_at
     FROM doc_tags, generate_series(1, 17) i WHERE workspace_id = '${ws.id}' AND slug = 'decision'`,
  );
  await page.goto(docs);
  await page.waitForSelector("#av-docs-more");
  await page.click("#av-filter");
  await option("kind:1").waitFor();
  for (let i = 1; i <= 16; i++) await pick(`kind:${i}`);
  check((await page.textContent("#av-tagpick-full")) === "Sixteen tags at most." && (await option("kind:17").getAttribute("aria-disabled")) === "true", "sixteen on: the list says no more fit");
  await page.fill("#av-tag-find", "kind:17");
  await page.keyboard.press("Enter");
  check((await page.locator("#av-filter .av-filter-n").textContent()) === "16" && (await page.locator("#av-docs-error").count()) === 0, "a seventeenth is not taken, by a key either");
  await page.fill("#av-tag-find", "");
  await shoot(page, `${tag}-14d-sixteen-on`);
  await option("kind:16").click();
  await page.locator('[id="av-on-kind:16"]').waitFor({ state: "detached" });
  check((await page.textContent("#av-tagpick-full")) === "" && (await option("kind:17").getAttribute("aria-disabled")) === "false", "one taken off makes room");

  // A doc's own address, loaded: it names no view, and the rail says so.
  await page.goto(`${docs}/note-2`);
  await page.waitForSelector("#av-doc-page");
  await back(docs);
  await page.waitForSelector("#av-docs-more");
  check((await title()) === "All docs", "a doc's address loaded afresh: All docs, and every doc");

  check(errors.length === 0, `no page errors (${errors.join(" | ")})`);
  await ctx.close();
}

// ---- Skills (docs/api.md, "Skills"): what the repository holds under
// .claude/skills, sent by the deployer through its key (the CLI's `aveline
// skills sync` does the same over these doors), read in the page.
const sha256 = (text) => crypto.createHash("sha256").update(Buffer.from(text, "utf8")).digest("hex");
const skillEntry = (name, text, files) => ({ name, sha256: sha256(text), body: text, ...(files ? { files } : {}) });
const MIGRATIONS = (line) =>
  `---\nname: db-migrations\ndescription: Write and review a database migration, expand-only.\n---\n\n# Database migrations\n\n${line}\n\n\`\`\`sql\nALTER TABLE threads ADD COLUMN archived_at timestamptz;\n\`\`\`\n\n<b id="skill-html">not markup</b>\n`;
const NOTES = "---\nname: release-notes\ndescription: Write a release's notes from the merged pull requests.\n---\n\n# Release notes\n\nOne line each, in the reader's words.\n";

// A board's cards moved (docs/client.md, "Moving a card"), by mouse at 1280
// and by finger at 390 (emulated touch): a drag and a reload, the drags
// that put the card back, a save that fails and one somebody else was
// ahead of, two quick moves of one card, a click that is still a click, a
// view a move takes the doc out of, a column of more than a page, and Move
// to by the keyboard.
async function moves(browser, width) {
  console.log(`walk moves ${width}`);
  const touch = width < 600;
  const id = `${Date.now().toString(36)}${width}`;
  const owner = await browserFor(browser, width, `drag-${id}@example.test`, touch);
  const { page } = owner;
  const W = `/papi/workspaces/${(await papi(owner, "POST", "/papi/workspaces", { name: `Board ${id}` })).workspace.slug}`;
  const slug = W.split("/").pop();
  owner.csrf = (await (await page.request.get(`${base}/papi/me`)).json()).csrf;
  for (const [i, v] of ["todo", "doing", "review", "done"].entries()) await papi(owner, "POST", `${W}/doc-tags`, { slug: `stage:${v}`, description: v, position: i + 1 });
  await papi(owner, "POST", `${W}/doc-tags`, { slug: "ops", description: "Ops" });
  // Oldest first: the newest change is on top.
  for (const [title, stage] of [["Third", "todo"], ["Second", "todo"], ["First", "todo"], ["Busy", "doing"]])
    await papi(owner, "POST", `${W}/docs`, { title, body: `The words of ${title}.`, why: "Opened.", tags: ["ops", `stage:${stage}`] });
  psql(
    database,
    `INSERT INTO docs (id, workspace_id, base_id, version, slug, title, body, tags, why, actor_kind, inserted_at)
     SELECT nextval('docs_id_seq'), w.id, currval('docs_id_seq'), 1, 'old-' || g, 'Old ' || g, 'b', '{stage:done}', 'w', 'library', now() AT TIME ZONE 'UTC' - make_interval(hours => g)
     FROM workspaces w, generate_series(1, 25) g WHERE w.slug = '${slug}'`,
  );
  await papi(owner, "POST", `${W}/doc-views`, { name: "Stages", tags: [], group_by: "stage", layout: "board" });
  await papi(owner, "POST", `${W}/doc-views`, { name: "Open", tags: ["stage:todo", "stage:doing", "stage:review"], group_by: "stage", layout: "board" });

  const open = async (view) => {
    await page.goto(`${base}/w/${slug}/docs?view=${view}`);
    await page.waitForSelector(".av-board-card");
  };
  const column = (v) => page.locator(`[data-column="${v === "none" ? v : `stage:${v}`}"]`);
  const cards = async (v) => (await column(v).locator("[data-card]").evaluateAll((els) => els.map((el) => el.dataset.card))).join(",");
  const count = async (v) => Number(await column(v).locator(".av-board-count").textContent());
  const now = (doc) => psql(database, `SELECT version, array_to_string(tags, ' '), why FROM docs d JOIN workspaces w ON w.id = d.workspace_id WHERE w.slug = '${slug}' AND d.slug = '${doc}' AND NOT superseded`);
  const said = () => page.locator("#av-board-said p").innerText();
  const quiet = () => page.waitForLoadState("networkidle");

  // The pointer, a mouse or a finger.
  const cdp = await owner.ctx.newCDPSession(page);
  const finger = (type, at) => cdp.send("Input.dispatchTouchEvent", { type, touchPoints: at ? [at] : [] });
  const down = async (x, y) => (touch ? finger("touchStart", { x, y }) : (await page.mouse.move(x, y), page.mouse.down()));
  const to = (x, y) => (touch ? finger("touchMove", { x, y }) : page.mouse.move(x, y));
  const up = () => (touch ? finger("touchEnd") : page.mouse.up());
  const middle = async (locator) => {
    const b = await locator.boundingBox();
    return [b.x + Math.min(60, b.width / 2), b.y + Math.min(24, b.height / 2)];
  };
  const lift = async (doc) => {
    const card = page.locator(`[data-card="${doc}"]`);
    // Not while it glides from where it was.
    await until("the cards at rest", () => page.evaluate(() => !document.getAnimations().some((a) => a.effect.target?.dataset?.card && a.effect.getTiming().duration < 1000)));
    await card.scrollIntoViewIfNeeded();
    const [x, y] = await middle(card);
    await down(x, y);
    if (!touch) await to(x + 8, y + 2);
    await page.waitForSelector(".av-board-ghost");
    return [x, y];
  };
  const over = async (v) => {
    // A column further down a phone's page: the edge scrolls to it.
    const height = page.viewportSize().height;
    if (touch)
      await until(`${v} scrolled to`, async () => {
        const box = await column(v).boundingBox();
        if (box.y > 120 && box.y < height - 160) return true;
        await to(180, box.y <= 120 ? 108 : height - 6);
        return false;
      });
    const [x, y] = await middle(column(v));
    await to(x - 4, y);
    await to(x, y);
    await until(`the hand over ${v}`, () => column(v).evaluate((el) => el.classList.contains("is-over")));
  };
  const drag = async (doc, v) => {
    await lift(doc);
    await over(v);
    await up();
    await page.waitForSelector(".av-board-ghost, .is-gap", { state: "detached" });
  };

  await open("stages");
  const address = page.url();
  check((await cards("todo")) === "first,second,third" && (await count("todo")) === 3, "the newest change is on top");
  await lift("second");
  check(await page.locator('[data-card="second"]').evaluate((el) => el.classList.contains("is-gap")), "lifted, a card leaves a gap");
  await over("doing");
  check((await page.locator(".av-board-ghost").getAttribute("data-over")) === "stage:doing", "in the hand, it names the column it is over");
  check((await page.evaluate(() => getSelection().toString())) === "", "dragging selects nothing");
  await shoot(page, `${width}-30-board-drag`);
  await up();
  await until("the card in its column", async () => (await cards("doing")) === "second,busy");
  check((await cards("todo")) === "first,third" && (await count("todo")) === 2 && (await count("doing")) === 2, "dropped, it is on top of the other column, the counts with it");
  await until("the move saved", async () => now("second") === "2|ops stage:doing|Moved to stage:doing");
  check(page.url() === address, "a drag opens nothing");
  await quiet();
  await page.reload();
  await page.waitForSelector(".av-board-card");
  check((await cards("doing")) === "second,busy", "loaded again, it is still there; its version says why, its other tag stays");

  // Put back: let go outside, and Escape.
  await lift("first");
  await to(touch ? 200 : 640, 20);
  await up();
  await page.waitForSelector(".av-board-ghost", { state: "detached" });
  check((await cards("todo")) === "first,third" && (await page.locator(".is-gap").count()) === 0, "let go outside the board, it is back");
  await lift("first");
  await over("doing");
  await page.keyboard.press("Escape");
  await page.waitForSelector(".av-board-ghost, .is-gap", { state: "detached" });
  await up();
  check((await cards("todo")) === "first,third" && page.url() === address, "Escape puts it back, and letting go after opens nothing");
  if (touch) {
    // A finger that moves at once scrolls.
    await page.evaluate(() => (document.querySelector("#av-board-page").scrollTop = 0));
    const [x, y] = await middle(column("doing"));
    await down(x, y);
    for (let i = 1; i <= 8; i++) await to(x, y - i * 15);
    check((await page.locator(".av-board-ghost").count()) === 0, "a finger that moves at once lifts nothing");
    await up();
    await until("the page to scroll", () => page.evaluate(() => document.querySelector("#av-board-page").scrollTop > 20));
    check(true, "it scrolls the page");
  }
  check(now("first").startsWith("1|"), "nothing was saved of those");

  // A save that fails.
  await page.route("**/docs/*/move", (r) => r.abort());
  await drag("first", "review");
  await until("the card back", async () => (await cards("todo")) === "first,third" && (await cards("review")) === "");
  check((await said()).includes("First") && (await said()).includes("was not moved. Lost the connection."), "a move that cannot be saved is put back, and says why");
  await shoot(page, `${width}-31-board-failed`);
  await page.unroute("**/docs/*/move");
  await page.locator("#av-board-said-close").click();
  await page.waitForSelector("#av-board-said-close", { state: "detached" });

  // Somebody was there first, while it was in the hand (the board follows
  // what others move, but not then).
  await lift("first");
  await papi(owner, "POST", `${W}/docs/first/move`, { from: "stage:todo", to: "stage:doing" });
  await over("review");
  await up();
  await page.waitForSelector(".av-board-ghost, .is-gap", { state: "detached" });
  await until("the card where it is", async () => (await cards("doing")) === "first,second,busy");
  check((await said()).includes("Someone moved it to stage:doing meanwhile.") && now("first").startsWith("2|"), "one moved by somebody else meanwhile is not moved over them, and is shown where it is");

  // Two moves of one card before the first is answered, and one of another.
  await page.route("**/docs/*/move", async (r) => {
    await new Promise((done) => setTimeout(done, 700));
    await r.continue();
  });
  await drag("first", "review");
  await drag("first", "todo");
  await drag("second", "review");
  check((await cards("todo")) === "first,third" && (await cards("review")) === "second", "each shows at once");
  await until("all of them saved", async () => now("first").startsWith("4|ops stage:todo|") && now("second").startsWith("3|ops stage:review|"));
  await quiet();
  await page.unroute("**/docs/*/move");
  check((await cards("todo")) === "first,third" && (await cards("review")) === "second" && (await cards("doing")) === "busy", "and saved, each after the last");

  // The same card again on another view's board, before the first answer.
  let held = [];
  let holding = true;
  const hold = (r) => (holding ? void held.push(r) : r.continue());
  const holdAll = async (what) => {
    [held, holding] = [[], true];
    await page.route(what, hold);
  };
  await holdAll("**/docs/*/move");
  const viaMenu = async (doc, v) => {
    await page.locator(`#av-move-${doc}`).click();
    await page.waitForSelector("#av-board-menu");
    await page.locator("#av-board-menu .av-menu-row", { hasText: `stage:${v}` }).click();
    await page.waitForSelector("#av-board-menu", { state: "detached" });
  };
  const version = Number(now("third").split("|")[0]);
  await viaMenu("third", "doing");
  await until("the move asked for", async () => held.length === 1);
  await page.locator("#av-views-button").click();
  await page.locator("#av-views-view-open").click();
  await page.waitForURL("**view=open*");
  await until("the other board, the move on it", async () => (await cards("doing")) === "third,busy");
  await viaMenu("third", "review");
  check(held.length === 1, "the second move waits for the first's answer");
  holding = false;
  await held[0].continue();
  await until("both saved", async () => now("third").startsWith(`${version + 2}|ops stage:review|`));
  await page.unroute("**/docs/*/move");
  check((await page.locator(".av-board-said.is-loud").count()) === 0, "one card moved on two views' boards goes on from where it is");
  await papi(owner, "POST", `${W}/docs/third/move`, { from: "stage:review", to: "stage:todo" });
  await papi(owner, "POST", `${W}/docs/first/move`, { from: "stage:todo", to: "stage:doing" });
  await papi(owner, "POST", `${W}/docs/first/move`, { from: "stage:doing", to: "stage:todo" });
  await quiet();
  await open("stages");
  const firstVersion = now("first").split("|")[0];

  // A failed move by the menu, with another card's menu open by then.
  const focused = () => page.evaluate(() => document.activeElement.id || document.activeElement.closest("[data-card]")?.dataset.card);
  await holdAll("**/docs/*/move");
  await viaMenu("first", "doing");
  await until("the move asked for", async () => held.length === 1);
  await page.locator("#av-move-third").click();
  await until("the menu's focus", async () => (await focused()) === "av-move-to-0");
  await held[0].abort();
  await page.waitForSelector("#av-board-said-close");
  check((await focused()) === "av-move-to-0", "a move that fails leaves another card's open menu its focus");
  await page.unroute("**/docs/*/move");
  await page.keyboard.press("Escape");
  await page.waitForSelector("#av-board-menu", { state: "detached" });
  await page.locator("#av-board-said-close").focus();
  await page.keyboard.press("Enter");
  await until("the focus on the card", async () => (await focused()) === "first");
  check(true, "the line closed by a key, the focus is on its card");

  // A drag the window took away: the next key still presses.
  await lift("first");
  await page.evaluate(() => window.dispatchEvent(new Event("blur")));
  await page.waitForSelector(".av-board-ghost, .is-gap", { state: "detached" });
  await page.locator("#av-move-first").focus();
  await page.keyboard.press("Enter");
  await page.waitForSelector("#av-board-menu");
  await page.keyboard.press("Escape");
  await page.waitForSelector("#av-board-menu", { state: "detached" });
  await up();
  check(now("first").startsWith(`${firstVersion}|`), "a drag the window took away swallows no key after it");

  // Cards moved out of a column while its next page is on its way.
  const paging = /\/docs\?view=stages&column=/;
  await holdAll(paging);
  await column("done").locator(touch ? ".av-board-all" : ".av-board-more").click();
  await until("the page asked for", async () => held.length === 1);
  await drag("old-1", "review");
  await until("it saved", async () => now("old-1").startsWith("2|"));
  holding = false;
  await held[0].continue();
  await until("the rest of the column", async () => (await column("done").locator("[data-card]").count()) === 24);
  check((await count("done")) === 24 && (await cards("done")).split(",").includes("old-21"), "a card moved while a page is on its way hides none");
  await page.unroute(paging);
  await papi(owner, "POST", `${W}/docs/old-1/move`, { from: "stage:review", to: "stage:done" });
  await open("stages");

  // A column of more than a page, one taken out of it.
  if (touch) await column("done").locator(".av-board-all").click();
  else await column("done").locator(".av-board-more").click();
  await until("every card of the column", async () => (await column("done").locator("[data-card]").count()) === 25);
  await page.reload();
  await page.waitForSelector(".av-board-card");
  await drag("old-2", "review");
  await until("the count", async () => (await count("done")) === 24);
  await quiet();
  if (touch) await column("done").locator(".av-board-all").click();
  else await column("done").locator(".av-board-more").click();
  await until("the rest of the column", async () => (await column("done").locator("[data-card]").count()) === 24);
  const all = (await cards("done")).split(",");
  check(new Set(all).size === 24 && all.includes("old-21") && all.includes("old-22"), "a column that pages misses none and repeats none after a move");

  // Move to, by the keyboard.
  await page.locator('[data-card="third"] a').focus();
  await page.keyboard.press("Tab");
  check((await focused()) === "av-move-third", "Move to is the next stop after a card");
  await page.keyboard.press("Enter");
  await page.waitForSelector("#av-board-menu");
  await until("the focus on the column it is in", async () => (await focused()) === "av-move-to-0");
  await page.keyboard.press("Escape");
  await until("the focus back on the button", async () => (await focused()) === "av-move-third");
  await page.keyboard.press("Enter");
  await page.waitForSelector("#av-board-menu");
  await until("the menu's focus", async () => (await focused()) === "av-move-to-0");
  await shoot(page, `${width}-32-board-menu`);
  if (touch) {
    const sizes = await page.evaluate(() => [...document.querySelectorAll("#av-board-menu .av-menu-row, .av-board-move")].map((el) => Math.min(el.getBoundingClientRect().height, el.getBoundingClientRect().width)));
    check(sizes.every((s) => s >= 44), "the button and the menu's rows are 44px for a finger");
  }
  await page.keyboard.press("ArrowDown");
  await until("the next row", async () => (await focused()) === "av-move-to-1");
  await page.keyboard.press("Enter");
  await until("the card moved", async () => (await cards("doing")) === "third,busy");
  await until("the focus on the card", async () => (await focused()) === "third");
  check((await page.locator("#av-board-said [role=status]").innerText()).replace(/\s+/g, " ").includes("Third was moved to stage:doing."), "the focus goes with the card, and the move is said");
  await quiet();

  // Out of every column, and out of a view that asks for some.
  await open("open");
  await page.locator("#av-move-busy").click();
  await page.waitForSelector("#av-board-menu");
  await page.locator("#av-board-menu .av-menu-row", { hasText: "stage:done" }).click();
  await until("the card gone from the view", async () => (await page.locator('[data-card="busy"]').count()) === 0);
  check((await said()).includes("is stage:done now, so it left this view."), "a move out of the view says so");
  check((await count("done")) === 0 && (await count("doing")) === 1, "and no column counts it");
  await until("it saved", async () => now("busy").startsWith("2|ops stage:done|"));
  await quiet();
  await open("stages");
  await page.locator("#av-move-first").click();
  await page.waitForSelector("#av-board-menu");
  await page.locator("#av-board-menu .av-menu-row", { hasText: "none" }).click();
  await until("the tag taken off", async () => now("first") === `${Number(firstVersion) + 1}|ops|Taken out of stage:todo`);
  check((await cards("none")).split(",")[0] === "first", "none takes the tag off");

  // Oldest first, set in the view's form: the board says so, and a card
  // lands at the bottom.
  await quiet();
  await page.goto(`${base}/w/${slug}/docs/views/stages/edit`);
  await page.locator(".av-view-seg .av-seg-btn", { hasText: "Oldest first" }).click();
  await shoot(page, `${width}-33-view-order`);
  await page.locator("#av-view-save").click();
  await page.waitForSelector(".av-board-card");
  check((await page.locator(".av-board-line").innerText()).includes("Grouped by stage, oldest first"), "the board says its order");
  check((await cards("done")).startsWith("old-25,old-24,"), "the one unchanged longest is on top");
  const bottom = (await cards("doing")).split(",").pop();
  await viaMenu("first", "doing");
  await until("the card at the bottom", async () => (await cards("doing")).endsWith(`${bottom},first`));
  await quiet();
  await open("stages");
  check((await cards("doing")).endsWith(`${bottom},first`), "a card moved lands at the bottom, and is there when loaded again");
  await shoot(page, `${width}-34-board-oldest`);
  await quiet();

  // A click is still a click.
  const link = page.locator('[data-card="third"] a');
  await link.scrollIntoViewIfNeeded();
  await (touch ? link.tap() : link.click());
  await page.waitForURL(`**/w/${slug}/docs/third`);
  check(true, "a press that does not move opens the doc");
  check(owner.errors.length === 0, `no page errors (${owner.errors.join(" | ")})`);
  await owner.ctx.close();
}

// What the tab asks before it closes for: a move not answered and words
// not saved, and neither once the reader went straight on to another
// workspace (the page they belong to is gone).
async function guards(browser) {
  console.log("walk guards");
  const id = Date.now().toString(36);
  const owner = await browserFor(browser, 1280, `guard-${id}@example.test`);
  const { page } = owner;
  const make = async (name) => {
    const { workspace } = await papi(owner, "POST", "/papi/workspaces", { name: `${name} ${id}` });
    owner.csrf = (await (await page.request.get(`${base}/papi/me`)).json()).csrf;
    return workspace.slug;
  };
  const [one, two] = [await make("One"), await make("Two")];
  const W = `/papi/workspaces/${one}`;
  for (const v of ["todo", "doing"]) await papi(owner, "POST", `${W}/doc-tags`, { slug: `stage:${v}`, description: v });
  await papi(owner, "POST", `${W}/docs`, { title: "Ticket", body: "b", why: "Opened.", tags: ["stage:todo"] });
  await papi(owner, "POST", `${W}/doc-views`, { name: "Stages", tags: [], group_by: "stage", layout: "board" });

  // As the browser asks it: a listener that says no makes it ask.
  const asks = () => page.evaluate(() => !window.dispatchEvent(new Event("beforeunload", { cancelable: true })));
  const other = async () => {
    await page.click("#workspace-button");
    await page.click(`.av-menu-row[data-slug="${two}"]`);
    await page.waitForURL(`**/w/${two}`);
    await page.waitForFunction((name) => document.querySelector("#workspace-current")?.textContent === name, `Two ${id}`);
  };
  const same = () => page.evaluate(() => window.sameLoad === true);

  let held = null;
  await page.route("**/docs/*/move", (r) => void (held = r));
  await page.goto(`${base}/w/${one}/docs?view=stages`);
  await page.waitForSelector("#av-move-ticket");
  await page.evaluate(() => (window.sameLoad = true));
  check(!(await asks()), "nothing to lose, the tab closes unasked");
  await page.click("#av-move-ticket");
  await page.locator("#av-board-menu .av-menu-row", { hasText: "stage:doing" }).click();
  await until("the move asked for", async () => held !== null);
  check(await asks(), "a move not answered: the tab asks before it closes");
  await other();
  await until("the guard to go", async () => !(await asks()));
  check(await same(), "straight on to another workspace, it asks no more");
  await held.abort();
  await page.unroute("**/docs/*/move");

  await page.goto(`${base}/w/${one}/docs/ticket/edit`);
  await page.waitForSelector("#av-doc-body-input");
  await page.evaluate(() => (window.sameLoad = true));
  await page.fill("#av-doc-body-input", "Half typed.");
  await until("the device to keep the words", () => page.evaluate(() => Object.keys(localStorage).some((k) => k.startsWith("av-docdraft-") && k.endsWith("-d-ticket"))));
  check(!(await asks()), "words the device keeps: the tab closes unasked");
  // Words the device could not keep are the ones a closing tab would lose.
  await page.evaluate(() => { const set = Storage.prototype.setItem; Storage.prototype.setItem = function (k, v) { if (String(k).startsWith("av-docdraft-")) throw new Error("full"); return set.call(this, k, v); }; });
  await page.fill("#av-doc-body-input", "Half typed, and more.");
  await until("the guard for the words", asks);
  await other();
  await until("the guard to go", async () => !(await asks()));
  check(await same(), "nor for words half typed in the one left");
  check(owner.errors.length === 0, `no page errors (${owner.errors.join(" | ")})`);
  await owner.ctx.close();
}

// A board that follows what others write, with two people on it, whole at
// 390 (finger); at 1280 (mouse) the opening, a move by the other, the
// hand, the menu and the list beside a doc. A move by one is the other's
// too, the focus and what is open kept; a tag, a view, a doc made,
// retagged and deleted; an agent's burst is a few reads of the board;
// nothing moves under the hand or an open menu; after a drop it catches
// up. No toast says any.
async function live(browser, width) {
  console.log(`walk live ${width}`);
  const touch = width < 600;
  const id = `${Date.now().toString(36)}${width}`;
  const owner = await browserFor(browser, width, `live-${id}@example.test`, touch);
  const W = `/papi/workspaces/${(await papi(owner, "POST", "/papi/workspaces", { name: `Live ${id}` })).workspace.slug}`;
  const slug = W.split("/").pop();
  owner.csrf = (await (await owner.page.request.get(`${base}/papi/me`)).json()).csrf;
  const other = await browserFor(browser, width, `live-b-${id}@example.test`, touch);
  psql(database, `INSERT INTO memberships (workspace_id, user_id, role, inserted_at, updated_at) SELECT w.id, u.id, 'member', now(), now() FROM workspaces w, users u WHERE w.slug = '${slug}' AND u.email = 'live-b-${id}@example.test'`);
  const post = (pathname, body) => papi(owner, "POST", W + pathname, body);
  for (const [i, v] of ["todo", "doing", "done"].entries()) await post("/doc-tags", { slug: `stage:${v}`, description: v, position: i + 1 });
  for (const title of ["Three", "Two", "One"]) await post("/docs", { title, body: "b", why: "w", tags: ["stage:todo"] });
  psql(
    database,
    `INSERT INTO docs (id, workspace_id, base_id, version, slug, title, body, tags, why, actor_kind, inserted_at)
     SELECT nextval('docs_id_seq'), w.id, currval('docs_id_seq'), 1, 'old-' || g, 'Old ' || g, 'b', '{stage:done}', 'w', 'library', now() AT TIME ZONE 'UTC' - make_interval(hours => g)
     FROM workspaces w, generate_series(1, 25) g WHERE w.slug = '${slug}'`,
  );
  await post("/doc-views", { name: "Stages", tags: [], group_by: "stage", layout: "board" });

  const { page } = other;
  // Every read of the board, and the socket, which can be cut.
  let reads = 0;
  let cut = false;
  const sockets = new Set();
  page.on("request", (r) => r.url().includes("/docs-board") && (reads += 1));
  // What the page asks for as it opens: each once.
  const opening = [];
  page.on("request", (r) => /\/(doc-views|doc-tags|docs-board|docs)(\?|$)/.test(r.url()) && r.url().includes("/papi/") && opening.push(r.url().split("/").pop().split("?")[0]));
  await page.routeWebSocket(/\/socket\//, (ws) => {
    if (cut) return ws.close();
    ws.connectToServer();
    sockets.add(ws);
  });
  await page.addInitScript(() => {
    const animate = Element.prototype.animate;
    window.glides = [];
    Element.prototype.animate = function (frames, how) {
      if (this.dataset.card) window.glides.push(`${this.dataset.card} ${Object.keys(frames[0])[0]}`);
      return animate.call(this, frames, how);
    };
  });
  const address = `${base}/w/${slug}/docs?view=stages`;
  for (const who of [owner, other]) {
    await who.page.goto(address);
    await who.page.waitForSelector(".av-board-card");
  }
  const column = (v, on = page) => on.locator(`[data-column="stage:${v}"]`);
  const cards = async (v) => (await column(v).locator("[data-card]").evaluateAll((els) => els.map((el) => el.dataset.card))).join(",");
  const count = async (v) => Number(await column(v).locator(".av-board-count").textContent());
  const settled = async () => {
    // A board on the screen and nothing asked for a whole rest.
    let last = -1;
    await page.waitForLoadState("networkidle");
    while (last !== reads) {
      last = reads;
      await page.waitForResponse((r) => r.url().includes("/docs-board"), { timeout: 3600 }).catch(() => {});
    }
  };
  await settled();
  // The board alone is read again when the lobby was joined while it was on its way.
  check([...opening].sort().join().replace("docs-board,docs-board", "docs-board") === "doc-tags,doc-views,docs,docs-board", `opening a board reads the views, the tags and the list once, the board at most twice (${opening.join()})`);

  // Of the other's: a column grown by More, the page scrolled, a card with
  // the focus, and what is on screen the same element after.
  if (touch) await column("done").locator(".av-board-all").click();
  else await column("done").locator(".av-board-more").click();
  await until("the whole column", async () => (await column("done").locator("[data-card]").count()) === 25);
  await page.locator('[data-card="two"] a').focus();
  await page.evaluate(() => {
    const p = document.querySelector("#av-board-page");
    p.scrollTop = 60;
    window.kept = [p.scrollTop, document.querySelector("#av-board")];
  });

  const menuMove = async (doc, v) => {
    await owner.page.locator(`#av-move-${doc}`).click();
    await owner.page.locator(".av-board-menu [role^=menuitem]", { hasText: `stage:${v}` }).click();
  };
  let ownReads = 0;
  owner.page.on("request", (r) => r.url().includes("/docs-board") && (ownReads += 1));
  const began = Date.now();
  await menuMove("three", "doing");
  await until("the other's board to follow", async () => (await cards("doing")) === "three");
  check(Date.now() - began < 3000 && (await cards("todo")) === "one,two", `a move by one is on the other's board (${Date.now() - began} ms after the click)`);
  check(await page.evaluate(() => document.querySelector("#av-board-page").scrollTop === window.kept[0] && document.querySelector("#av-board") === window.kept[1]), "where they were scrolled to is kept");
  check((await page.evaluate(() => window.glides)).includes("three transform"), "the card glides there");
  check((await column("done").locator("[data-card]").count()) === 25, "and the pages loaded");
  check((await page.evaluate(() => document.activeElement.closest("[data-card]")?.dataset.card)) === "two", "and the focus");
  check(((await page.locator("#av-board-said").textContent()) || "").trim() === "", "nothing is said of it");
  await menuMove("two", "doing");
  await until("the focused card moved", async () => (await cards("doing")) === "two,three");
  check((await page.evaluate(() => document.activeElement.closest("[data-card]")?.dataset.card)) === "two", "a card moved by another keeps the focus");
  const mine = await owner.page.locator('[data-column="stage:doing"] [data-card]').evaluateAll((els) => els.map((el) => el.dataset.card).join(","));
  check(mine === "two,three" && ownReads === 0, `the mover's own board has each once, and is not read again (${ownReads})`);

  // Under the hand, and under a menu: "one" is in todo, "two" in doing.
  const hands = async () => {
    const cdp = await other.ctx.newCDPSession(page);
    const finger = (type, at) => cdp.send("Input.dispatchTouchEvent", { type, touchPoints: at ? [at] : [] });
    const card = page.locator('[data-card="one"]');
    await card.scrollIntoViewIfNeeded();
    const b = await card.boundingBox();
    const at = { x: b.x + 60, y: b.y + 20 };
    if (touch) await finger("touchStart", at);
    else {
      await page.mouse.move(at.x, at.y);
      await page.mouse.down();
      await page.mouse.move(at.x + 12, at.y + 4);
    }
    await page.waitForSelector(".av-board-ghost");
    const held = reads;
    await post("/docs/two/move", { from: "stage:doing", to: "stage:todo" });
    await page.waitForResponse((r) => r.url().includes("/docs-board"), { timeout: 2500 }).catch(() => {});
    check(reads === held && (await cards("todo")) === "one", "with a card in the hand, nothing moves");
    if (touch) await finger("touchEnd");
    else await page.mouse.up();
    await until("the board after the hand", async () => (await cards("todo")) === "two,one");
    check(true, "let go, the board follows");
    await page.locator("#av-move-one").click();
    await page.waitForSelector(".av-board-menu");
    await post("/docs/two/move", { from: "stage:todo", to: "stage:doing" });
    await page.waitForResponse((r) => r.url().includes("/docs-board"), { timeout: 4000 }).catch(() => {});
    check((await cards("todo")) === "two,one" && (await page.locator(".av-board-menu").count()) === 1, "with a menu open, nothing moves");
    await page.keyboard.press("Escape");
    await until("the board after the menu", async () => (await cards("todo")) === "one");
  };

  // The list behind it is as new as the board was.
  const end = async () => {
    await page.goto(address);
    await page.waitForSelector(".av-board-card");
    await post("/docs", { title: "Behind", body: "b", why: "w", tags: ["stage:todo"] });
    await until("the board", async () => (await cards("todo")).split(",")[0] === "behind");
    await page.locator('[data-card="behind"] a').click();
    if (!touch) {
      await page.waitForSelector(".av-list .av-doc-row");
      await until("the list beside a doc opened from the board", async () => (await page.locator(".av-list").innerText()).includes("Behind"));
    }
    for (const who of [owner, other]) {
      check(who.errors.length === 0, `no page errors (${who.errors.join(" | ")})`);
      await who.ctx.close();
    }
  };

  // The mouse's walk ends here: the rest is the same code at any width.
  if (!touch) {
    await shoot(page, `${width}-35-board-live`);
    await settled();
    await hands();
    return end();
  }

  // Made, retagged, deleted, restored; a tag and the view.
  await post("/docs", { title: "New one", body: "b", why: "w", tags: ["stage:doing"] });
  await until("a doc made", async () => (await cards("doing")) === "new-one,two,three" && (await count("doing")) === 3);
  check((await page.evaluate(() => window.glides)).includes("new-one opacity"), "a new card fades in");
  await post("/docs/new-one/delete", { why: "w" });
  await until("a doc deleted", async () => (await cards("doing")) === "two,three");
  await post("/docs/new-one/undelete", { why: "w" });
  await until("a doc restored", async () => (await cards("doing")).split(",").includes("new-one"));
  await post("/doc-tags", { slug: "stage:later", description: "later", position: 4 });
  await until("a tag made is a column", async () => (await column("later").count()) === 1);
  await post("/doc-views/stages", { name: "Our stages" });
  await until("the view renamed", async () => (await page.locator(".av-pane").innerText()).includes("Our stages"));
  check(await page.evaluate(() => document.querySelector("#av-board") === window.kept[1]), "the board stayed up through all of it");
  await shoot(page, `${width}-35-board-live`);

  // A column shown past its first page: what is added on top, and what is
  // deleted further down, leave it whole.
  const done = async () => [await count("done"), (await cards("done")).split(",")];
  await post("/docs", { title: "Done too", body: "b", why: "w", tags: ["stage:done"] });
  await until("one more in the long column", async () => (await done())[1].length === 26);
  check((await done())[1][0] === "done-too" && (await done())[1].includes("old-25") && (await column("done").locator(".av-board-more").count()) === 0, "one added to a column of more than a page: every card is there");
  await post("/docs/old-23/delete", { why: "w" });
  await until("it gone", async () => (await done())[0] === 25);
  check((await done())[1].length === 25 && !(await done())[1].includes("old-23"), "one deleted past its first page is gone, the rest there");

  // The server fails a while: the board is asked for again by itself, and a
  // first one that failed too.
  let down = true;
  await page.route("**/docs-board?*", (r) => (down ? r.abort() : r.continue()));
  const tried = reads;
  await post("/docs/old-1/move", { from: "stage:done", to: "stage:todo" });
  await until("a read that fails", async () => reads > tried);
  down = false;
  await until("the board after a failure", async () => (await cards("todo")).split(",").includes("old-1"));
  check(true, "a read that failed is made again by itself");
  down = true;
  await page.goto(address);
  await page.waitForSelector(".av-kn-refused");
  down = false;
  await page.waitForSelector(".av-board-card");
  check(true, "a first board that failed too");
  await page.unroute("**/docs-board?*");
  await post("/docs/old-1/move", { from: "stage:todo", to: "stage:done" });

  // The view grouped by another scope while a doc of it is read.
  await post("/doc-tags", { slug: "area:web", description: "web" });
  await page.locator('[data-card="three"] a').click();
  await page.waitForSelector("#av-doc-edit");
  const told = page.waitForResponse((r) => r.url().includes("/doc-views"));
  await post("/doc-views/stages", { group_by: "area" });
  await page.goBack();
  await told;
  await page.waitForSelector('[data-column="area:web"]');
  await until("its own words", async () => (await page.locator(".av-board-line").innerText()).includes("Grouped by area"));
  check(true, "a view regrouped while a doc was read is the new one on the way back");
  await post("/doc-views/stages", { group_by: "stage" });
  await until("the old grouping again", async () => (await page.locator('[data-column="stage:doing"] [data-card]').count()) > 0);

  // An agent's twenty docs.
  await settled();
  const before = reads;
  const burst = Date.now();
  const { key } = await papi(owner, "POST", `${W}/agents/deployer`, {});
  for (let i = 1; i <= 20; i++) {
    const res = await owner.page.request.fetch(`${base}/api/workspaces/${slug}/agent/docs`, {
      method: "POST",
      headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
      data: JSON.stringify({ title: `Burst ${i}`, body: "b", why: "w", tags: ["stage:later"] }),
    });
    if (!res.ok()) throw new Error(`the agent's doc ${i}: ${res.status()} ${await res.text()}`);
  }
  await until("the burst on the board", async () => (await count("later")) === 20);
  const lasted = Date.now() - burst;
  await settled();
  // One soon, then one in three seconds at most.
  check(reads - before <= 2 + lasted / 3000, `twenty docs in ${lasted} ms: ${reads - before} reads of the board`);

  await hands();

  // The socket drops, something is written, it returns.
  cut = true;
  for (const ws of sockets) ws.close();
  await post("/docs/one/move", { from: "stage:todo", to: "stage:doing" });
  check((await cards("todo")) === "one", "cut off, it hears nothing");
  cut = false;
  await until("the board to catch up", async () => (await cards("todo")) === "" && (await cards("doing")).split(",").includes("one"));
  check(true, "back, it catches up by itself");

  // A tab opened behind another reads nothing more until it is looked at.
  const behind = await other.ctx.newPage();
  await behind.addInitScript(() => {
    window.looked = false;
    Object.defineProperty(Document.prototype, "hidden", { get: () => !window.looked });
    Object.defineProperty(Document.prototype, "visibilityState", { get: () => (window.looked ? "visible" : "hidden") });
  });
  let behindReads = 0;
  behind.on("request", (r) => r.url().includes("/docs-board") && (behindReads += 1));
  const joined = new Promise((done) => behind.on("websocket", (ws) => ws.on("framereceived", (f) => String(f.payload).includes(":lobby") && String(f.payload).includes("ok") && done())));
  await behind.goto(address);
  await behind.waitForSelector(".av-board-card");
  await joined;
  await post("/docs/one/move", { from: "stage:doing", to: "stage:done" });
  await until("the board in front", async () => (await cards("done")).split(",").includes("one"));
  await behind.waitForRequest((r) => r.url().includes("/docs-board"), { timeout: 1500 }).catch(() => {});
  check(behindReads === 1, "a tab opened behind another reads its board once, and not again while nobody looks");
  await behind.evaluate(() => {
    window.looked = true;
    document.dispatchEvent(new Event("visibilitychange"));
  });
  await behind.waitForSelector('[data-column="stage:done"] [data-card="one"]');
  check(true, "looked at, it catches up");
  await behind.close();

  await end();
}

// A file dragged over the page, and dropped, as the browser does it (a file
// of this machine): a thread being written takes it; everywhere else there
// is no "Drop images", and the page is still there after.
// ---- The reader's own pins (docs/client.md, "Pins"): a doc's and a view's.
async function pins(browser, width) {
  console.log(`walk pins ${width}`);
  const touch = width < 600;
  const id = `${Date.now().toString(36)}${width}`;
  const reader = await browserFor(browser, width, `pins-${id}@example.test`, touch);
  const { page } = reader;
  const slug = (await papi(reader, "POST", "/papi/workspaces", { name: `Pins ${id}` })).workspace.slug;
  reader.csrf = (await (await page.request.get(`${base}/papi/me`)).json()).csrf;
  const W = `/papi/workspaces/${slug}`;
  const other = await browserFor(browser, width, `pins-b-${id}@example.test`, touch);
  psql(database, `INSERT INTO memberships (workspace_id, user_id, role, inserted_at, updated_at) SELECT w.id, u.id, 'member', now(), now() FROM workspaces w, users u WHERE w.slug = '${slug}' AND u.email = 'pins-b-${id}@example.test'`);
  const key = (await papi(reader, "POST", `${W}/agents/deployer`, {})).key;
  psql(
    database,
    `INSERT INTO docs (id, workspace_id, base_id, version, slug, title, body, tags, why, actor_kind, inserted_at)
     SELECT nextval('docs_id_seq'), w.id, currval('docs_id_seq'), 1, 'd' || g, 'Doc ' || g, 'b', '{}', 'w', 'library', now() AT TIME ZONE 'UTC' - make_interval(hours => g)
     FROM workspaces w, generate_series(1, 30) g WHERE w.slug = '${slug}'`,
  );
  for (const name of ["First", "Second", "Third"]) await papi(reader, "POST", `${W}/doc-views`, { name, tags: [] });

  const rows = (p) => p.locator("#av-docs-rows .av-doc-row").evaluateAll((all) => all.map((e) => e.id.replace("av-doc-row-", "")));
  const menu = (p) => p.locator("#av-views-menu [role=menuitem]").evaluateAll((all) => all.map((e) => e.textContent.replace(/\d+$/, "").trim()).filter((t) => t !== "New view"));
  const focused = (p) => p.evaluate(() => document.activeElement.id);
  const leads = (p, want) => until(`${want} to lead`, async () => (await rows(p)).slice(0, want.length).join() === want.join());
  const open = async (p, rest = "") => {
    await p.goto(`${base}/w/${slug}/docs${rest}`);
    await p.waitForSelector("#av-docs-rows .av-doc-item");
  };

  // Another tab of the same person, and the other person, watch.
  const tab = await reader.ctx.newPage();
  await open(tab);
  await open(other.page);
  await open(page);
  const plain = await rows(page);

  // From the second page of the list: the row goes to the top, once, with
  // the focus on its pin and the scroll where it was.
  while (!(await page.locator("#av-doc-row-d28").count())) {
    const had = (await rows(page)).length;
    await page.click("#av-docs-more");
    await until("the next page", async () => (await rows(page)).length > had);
  }
  const body = () => page.locator("#av-doc-row-d28").evaluate((e) => { let n = e; while (n && !(n.scrollHeight > n.clientHeight + 1 && /auto|scroll/.test(getComputedStyle(n).overflowY))) n = n.parentElement; return (n || document.scrollingElement).scrollTop; });
  await page.locator("#av-doc-row-d28").scrollIntoViewIfNeeded();
  const before = await body();
  if (!touch) await page.hover("#av-doc-row-d28");
  await page.click("#av-doc-pin-d28");
  await leads(page, ["d28", "orientation"]);
  check((await rows(page)).filter((s) => s === "d28").length === 1, "a doc pinned from the second page leads the list, and is there once");
  await until("the focus on its pin", async () => (await focused(page)) === "av-doc-pin-d28");
  // Off the top by at most the row that left (the browser may hold what is in sight).
  check(before > 0 && Math.abs((await body()) - before) <= 90, `the focus goes with its pin and the list stays scrolled (${before}, ${await body()})`);
  check((await page.getAttribute("#av-doc-pin-d28", "aria-pressed")) === "true", "and its pin says pressed");

  // An open doc's, beside Edit.
  await page.goto(`${base}/w/${slug}/docs/d3`);
  await page.click("#av-doc-pin");
  await until("the open doc's pin on", async () => (await page.getAttribute("#av-doc-pin", "aria-pressed")) === "true");
  await leads(tab, ["d28", "d3", "orientation"]);
  check(true, "an open doc is pinned beside Edit, and the person's other tab follows, live");

  // An edit moves neither.
  const d28 = (await papi(reader, "GET", `${W}/docs/d28`)).doc;
  await papi(reader, "POST", `${W}/docs/d28`, { base: d28.version, why: "Edit it", body: "c" });
  const d3 = (await papi(reader, "GET", `${W}/docs/d3`)).doc;
  await papi(reader, "POST", `${W}/docs/d3`, { base: d3.version, why: "Edit it", body: "c" });

  // A reload: as pinned from the first row drawn.
  await page.addInitScript(() => {
    window.firsts = [];
    new MutationObserver(() => {
      const row = document.querySelector("#av-docs-rows .av-doc-row");
      if (row && window.firsts.at(-1) !== row.id) window.firsts.push(row.id);
    }).observe(document, { childList: true, subtree: true, attributes: true, attributeFilter: ["id"] });
  });
  await open(page);
  await leads(page, ["d28", "d3", "orientation"]);
  check((await page.evaluate(() => window.firsts.join())) === "av-doc-row-d28", "after a reload the pinned lead from the first paint, an edited one in its place");
  await shoot(page, `pins-${width}-01-list`);

  // A view, by key: Right to its pin, Space; the menu stays, on that row.
  await page.focus("#av-views-button");
  await page.keyboard.press("Enter");
  await page.waitForSelector("#av-views-menu");
  // Each key waits for the focus to be where the one before put it: the
  // step needs the menu's rows drawn and the focus in it, not a time.
  for (const [k, to] of [["ArrowDown", "av-views-view-first"], ["ArrowDown", "av-views-view-second"], ["ArrowDown", "av-views-view-third"], ["ArrowRight", "av-views-pin-third"]]) {
    await until(`the focus in the menu before ${k} to ${to}`, () => page.evaluate(() => !!document.activeElement.closest("#av-views-menu")));
    await page.keyboard.press(k);
    await until(`the focus on ${to}`, async () => (await focused(page)) === to);
  }
  await page.keyboard.press("Space");
  await until("the pinned view first", async () => (await menu(page)).join() === "All docs,Third,First,Second");
  await until("the focus still on it", async () => (await focused(page)) === "av-views-pin-third");
  check((await page.getAttribute("#av-views-pin-third", "aria-checked")) === "true", "a view is pinned by key and leads the menu, under All docs, the focus with it");
  await shoot(page, `pins-${width}-02-menu`);
  await page.keyboard.press("ArrowDown");
  await until("the next row's pin", async () => (await focused(page)) === "av-views-pin-first");
  await page.keyboard.press("ArrowLeft");
  await page.keyboard.press("Escape");
  await page.waitForSelector("#av-views-menu", { state: "detached" });
  await until("the focus back on the button", async () => (await focused(page)) === "av-views-button");
  check(true, "and the arrows and Escape go on as they did");
  // An arrow pressed the moment the menu is opened, before the focus is in
  // it (the same task: nothing is drawn yet), is not lost: it moves down
  // from the button as it would in the menu. And an arrow opens it.
  await page.focus("#av-views-button");
  await page.evaluate(() => {
    const b = document.getElementById("av-views-button");
    b.click();
    b.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true, cancelable: true }));
  });
  await until("the focus on the row under the one the menu opened on", async () => (await focused(page)) === "av-views-view-third");
  check(true, "an arrow pressed as the menu opens, before the focus is in it, moves down from where it opened");
  await page.keyboard.press("Escape");
  await page.waitForSelector("#av-views-menu", { state: "detached" });
  await until("the focus back on the button", async () => (await focused(page)) === "av-views-button");
  await page.keyboard.press("ArrowDown");
  await page.waitForSelector("#av-views-menu");
  await until("the focus in the menu", () => page.evaluate(() => !!document.activeElement.closest("#av-views-menu")));
  check(true, "and Down on the button opens the menu");
  // The other keys of the menu on its button, while the menu is open:
  // End goes to the last row, Escape closes.
  await page.evaluate(() => document.getElementById("av-views-button").dispatchEvent(new KeyboardEvent("keydown", { key: "End", bubbles: true, cancelable: true })));
  await until("End on the button with the menu open: the last row", async () => (await focused(page)) === "av-view-new");
  await page.evaluate(() => document.getElementById("av-views-button").dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true, cancelable: true })));
  await page.waitForSelector("#av-views-menu", { state: "detached" });
  check(true, "End and Escape on the button with the menu open do what they do in the menu");
  await page.focus("#av-views-button");
  await page.keyboard.press("ArrowDown");
  await page.waitForSelector("#av-views-menu");
  await page.keyboard.press("Escape");
  await page.waitForSelector("#av-views-menu", { state: "detached" });

  // The open view's, beside its name.
  await open(page, "?view=third");
  await page.waitForSelector("#av-view-pin.is-on");
  await open(page, "?view=second");
  await page.click("#av-view-pin");
  await page.waitForSelector("#av-view-pin.is-on");
  await tab.click("#av-views-button");
  await until("the other tab's menu", async () => (await menu(tab)).join() === "All docs,Third,Second,First");
  check(true, "an open view is pinned beside its name, and the other tab's menu follows");

  // Nobody else: not live, not read, not an agent.
  check((await rows(other.page)).join() === plain.join(), "the second person's open page did not move");
  await open(other.page);
  check((await other.page.locator(".av-doc-item .av-pin.is-on").count()) === 0 && (await rows(other.page)).at(0) === "orientation", "and they see no pin of hers");
  await other.page.click("#av-views-button");
  await other.page.waitForSelector("#av-views-menu");
  await until("the second person's menu in the views' own order", async () => (await menu(other.page)).join() === "All docs,First,Second,Third");
  check((await other.page.locator("#av-views-menu .av-pin.is-on").count()) === 0, "nor in the menu");
  const heard = await (await fetch(`${base}/api/workspaces/${slug}/agent/docs`, { headers: { authorization: `Bearer ${key}` } })).text();
  check(/"d3"/.test(heard) && !/pin/i.test(heard), "an agent's list of docs has no word of pins");

  // Refused: as it was, and said.
  await open(page);
  await leads(page, ["d28", "d3", "orientation"]);
  await page.route("**/docs/d3/unpin", (route) => route.abort());
  await page.click("#av-doc-pin-d3");
  await until("why", async () => /Still pinned\. Lost the connection/.test(await page.textContent("#av-pin-said")));
  await leads(page, ["d28", "d3", "orientation"]);
  await until("the focus back on its pin", async () => (await focused(page)) === "av-doc-pin-d3");
  check(true, "a press that fails is put back in its place, and said, the focus still on its pin");
  await shoot(page, `pins-${width}-03-failed`);
  await page.click("#av-pin-said-close");
  await page.unroute("**/docs/d3/unpin");
  for (const s of ["d28", "d3"]) {
    await page.click(`#av-doc-pin-${s}`);
    await page.waitForSelector(`#av-doc-pin-${s}.is-on`, { state: "detached" });
  }
  await leads(tab, ["orientation"]);
  check((await rows(page))[0] === "orientation", "unpinned, the list is as it was for everybody");

  for (const who of [reader, other]) {
    check(who.errors.length === 0, `no page errors (${who.errors.join(" | ")})`);
    await who.ctx.close();
  }
}

// ---- Answers that come late: each was read by the server before something
// that the page has drawn since.
async function late(browser) {
  console.log("walk late");
  const id = Date.now().toString(36);
  const reader = await browserFor(browser, 1280, `late-${id}@example.test`);
  const { page } = reader;
  const here = [];
  for (const name of ["Birch", "Cedar"]) here.push((await papi(reader, "POST", "/papi/workspaces", { name: `${name} ${id}` })).workspace.slug);
  const [a, b] = here;
  reader.csrf = (await (await page.request.get(`${base}/papi/me`)).json()).csrf;
  const A = `/papi/workspaces/${a}`;
  const member = await browserFor(browser, 1280, `acorn-${id}@example.test`);
  await member.ctx.close();
  psql(database, `INSERT INTO memberships (workspace_id, user_id, role, inserted_at, updated_at) SELECT w.id, u.id, 'member', now(), now() FROM workspaces w, users u WHERE w.slug = '${a}' AND u.email = 'acorn-${id}@example.test'`);
  psql(database, `UPDATE users SET username = 'acorn${id.slice(-6)}' WHERE email = 'acorn-${id}@example.test'`);
  const key = (await papi(reader, "POST", `${A}/agents/deployer`, {})).key;
  const said = await fetch(`${base}/api/workspaces/${a}/agent/messages`, { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify({ title: "Acorn", text: "Acorn" }) });
  check(said.ok, "a thread in the first workspace");
  for (const [i, v] of ["todo", "done"].entries()) await papi(reader, "POST", `${A}/doc-tags`, { slug: `stage:${v}`, description: v, position: i + 1 });
  for (const title of ["Acorn one", "Acorn two"]) await papi(reader, "POST", `${A}/docs`, { title, body: "b", why: "w", tags: ["stage:todo"] });
  await papi(reader, "POST", `${A}/doc-views`, { name: "Stages", tags: [], group_by: "stage", layout: "board" });

  // The server answers at once; the page has it when it is let go.
  const hold = async (pattern) => {
    let release;
    const gate = new Promise((done) => (release = done));
    const read = [];
    let left = 0;
    const handler = async (route) => {
      if (route.request().method() !== "GET") return route.fallback();
      left += 1;
      const response = await route.fetch();
      read.push(route.request().url());
      await gate;
      await route.fulfill({ response });
      left -= 1;
    };
    await page.route(pattern, handler);
    return {
      read,
      letGo: async () => {
        release();
        await until("the late answers", async () => left === 0);
        await page.unroute(pattern, handler);
        // Two frames: drawn, if it were to be.
        await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
      },
    };
  };

  // The board is read, somebody moves a card, the lobby is joined, the
  // board's answer comes: the card is where it was moved to.
  let open = false;
  let joined = false;
  const kept = [];
  await page.routeWebSocket(/\/socket\//, (ws) => {
    const server = ws.connectToServer();
    ws.onMessage((m) => (open ? server.send(m) : kept.push(() => server.send(m))));
    server.onMessage((m) => {
      if (/lobby/.test(String(m)) && /"status":"ok"/.test(String(m))) joined = true;
      ws.send(m);
    });
  });
  const board = await hold("**/docs-board?**");
  await page.goto(`${base}/w/${a}/docs?view=stages`);
  await until("the board to be read", async () => board.read.length === 1);
  const one = (await papi(reader, "GET", `${A}/docs/acorn-one`)).doc;
  await papi(reader, "POST", `${A}/docs/acorn-one`, { base: one.version, why: "Done", tags: ["stage:done"] });
  open = true;
  kept.forEach((send) => send());
  await until("the lobby to be joined", async () => joined);
  await board.letGo();
  await page.waitForSelector("#av-board");
  await until("the card where it is now", async () => /Acorn one/.test(await page.textContent('[id="av-board-col-stage:done"]')));
  check(true, "a board overtaken by a move as it opened is read once more");

  // A list read before a press, come after its answer.
  const list = await hold("**/docs?**");
  await page.goto(`${base}/w/${a}/docs/acorn-two`);
  await page.waitForSelector("#av-doc-pin");
  await until("the list to be read", async () => list.read.length >= 1);
  const pressed = page.waitForResponse((r) => r.url().endsWith("/pin"));
  await page.click("#av-doc-pin");
  await pressed;
  await list.letGo();
  await page.waitForSelector("#av-docs-rows .av-doc-item");
  check((await page.locator("#av-doc-pin.is-on").count()) === 1 && (await page.locator("#av-docs-rows .av-doc-row").first().getAttribute("id")) === "av-doc-row-acorn-two", "a list read before a press undoes nothing when it comes after");

  // One workspace's answers, come in the next, at every section.
  const to = (address) =>
    page.evaluate((url) => {
      history.pushState({}, "", url);
      dispatchEvent(new PopStateEvent("popstate"));
    }, address);
  const asks = { "": "/bell", "/releases": "/releases", "/docs": "/docs", "/docs/queries": "/queries", "/team": "/members", "/skills": "/skills", "/settings": "/agents" };
  for (const [section, ask] of Object.entries(asks)) {
    const old = await hold(`**${A}**`);
    await page.goto(`${base}/w/${a}${section}`, { waitUntil: "domcontentloaded" });
    await until(`${section || "the threads"} to be asked`, async () => [A, `${A}${ask}`].every((of) => old.read.some((u) => new URL(u).pathname === of)));
    // This one's own answers first, so nothing draws over a late one.
    const B = `/papi/workspaces/${b}`;
    const asked = new Set();
    const ours = (r) => new URL(r.url()).pathname.startsWith(B);
    const went = (r) => ours(r) && asked.add(r);
    const came = (r) => ours(r) && asked.delete(r) && done.add(new URL(r.url()).pathname);
    const done = new Set();
    page.on("request", went);
    page.on("requestfinished", came);
    await to(`/w/${b}${section}`);
    await until(`${section || "the threads"} of the next workspace`, async () => asked.size === 0 && done.has(B) && done.has(`${B}${ask}`));
    page.off("request", went);
    page.off("requestfinished", came);
    await old.letGo();
    const words = await page.evaluate(() => document.body.innerText);
    check(!/acorn/i.test(words), `at ${section || "/"}, the last workspace's late answers are not drawn in this one`);
  }

  // A press there that fails once the reader is here: said here.
  await page.goto(`${base}/w/${a}/docs/acorn-one`);
  let fail;
  const failing = new Promise((done) => (fail = done));
  await page.route("**/docs/acorn-one/pin", async (route) => {
    await failing;
    await route.abort();
  });
  await page.click("#av-doc-pin");
  await to(`/w/${b}/docs`);
  await page.waitForSelector("#av-docs-rows .av-doc-item");
  fail();
  await until("why", async () => (await page.textContent("#av-pin-said")).includes(`In ${a}, a pin was not put on. Lost the connection.`));
  check((await page.locator("#av-docs-rows .av-pin.is-on").count()) === 0, "a press in the last workspace that fails is said in this one, and changes nothing of it");

  // A key made there as the reader goes is said to be made, and not shown;
  // a workspace left as the reader goes leaves the switcher.
  const overtake = async (pattern, section, press, next) => {
    let answer;
    let made;
    let body = "";
    const gate = new Promise((done) => (answer = done));
    const done = new Promise((d) => (made = d));
    await page.route(pattern, async (route) => {
      const response = await route.fetch();
      body = await response.text();
      made(response.ok());
      await gate;
      await route.fulfill({ response });
    });
    await page.goto(`${base}/w/${a}${section}`);
    for (const it of press) await page.click(it);
    check(await done, `${pattern} was done`);
    await to(`/w/${b}${next}`);
    await page.waitForFunction((slug) => document.querySelector("#workspace-button")?.textContent.includes(slug), "Cedar");
    answer();
    return body;
  };
  for (const next of ["/docs", "/team", ""]) {
    const { key: secret } = JSON.parse(await overtake("**/agents/deployer", "/settings", ["#av-connect-mint", "#av-connect-confirm"], next));
    await until("the key to be said", async () => (await page.locator("#av-pin-said").allInnerTexts()).join().includes(`In ${a}, a new deployer's key was made but not shown: make another.`));
    check(!(await page.content()).includes(secret), `at ${next || "/"}, a key made in the last workspace is said to be made, and not shown`);
    await page.unrouteAll({ behavior: "wait" });
  }
  psql(database, `UPDATE memberships SET role = 'owner' WHERE user_id = (SELECT id FROM users WHERE email = 'acorn-${id}@example.test')`);
  await overtake("**/leave", "/team", [".av-member-row:has-text('(you)')", "#av-member-leave", "#av-member-leave-yes"], "/docs");
  await page.click("#workspace-button");
  await page.waitForSelector(`#workspace-menu [data-slug="${b}"]`);
  await until("the workspace left to go from the list", async () => (await page.locator(`#workspace-menu [data-slug="${a}"]`).count()) === 0);
  check(new URL(page.url()).pathname === `/w/${b}/docs`, "a workspace left as the reader goes on leaves the switcher, and the reader where they are");

  check(reader.errors.length === 0, `no page errors (${reader.errors.join(" | ")})`);
  await reader.ctx.close();
}

async function drops(browser) {
  console.log("walk drops");
  const id = Date.now().toString(36);
  const owner = await browserFor(browser, 1280, `drop-${id}@example.test`);
  const { page } = owner;
  const { workspace } = await papi(owner, "POST", "/papi/workspaces", { name: `Drops ${id}` });
  owner.csrf = (await (await page.request.get(`${base}/papi/me`)).json()).csrf;
  const W = `/papi/workspaces/${workspace.slug}`;
  await papi(owner, "POST", `${W}/docs`, { title: "Note", body: "b", why: "w" });
  await papi(owner, "POST", `${W}/doc-views`, { name: "Stages", tags: [], group_by: "stage", layout: "board" });
  const file = path.join(shots, "dropped.png");
  fs.writeFileSync(file, Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==", "base64"));
  const cdp = await owner.ctx.newCDPSession(page);
  const drag = async (type, [x, y], data) => cdp.send("Input.dispatchDragEvent", { type, x, y, data });
  const files = { items: [], files: [file], dragOperationsMask: 1 };
  const link = { items: [{ mimeType: "text/uri-list", data: "https://example.test/" }], files: [], dragOperationsMask: 1 };
  const overlay = () => page.locator(".av-pane.is-dragging").count();
  const over = async (data, at) => {
    await drag("dragEnter", at, data);
    await drag("dragOver", at, data);
    await page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
  };
  const middle = [800, 450];
  // A scripted drop never opens the file, so what is asked is whether the
  // page refuses the drag: then no browser does.
  await page.addInitScript(() => window.addEventListener("dragover", (e) => (window.refused = e.defaultPrevented && e.dataTransfer.dropEffect === "none")));

  for (const [where, at] of [["docs?view=stages", "#av-board"], ["docs/note", "#av-doc-edit"], ["docs/note/edit", "#av-doc-body-input"], ["docs/queries", ".av-pane"], ["releases", ".av-pane"], ["team", ".av-pane"], ["skills", ".av-pane"], ["settings", ".av-pane"], ["", ".av-pane"]]) {
    const url = `${base}/w/${workspace.slug}/${where}`.replace(/\/$/, "");
    await page.goto(url);
    await page.waitForSelector(at);
    await page.evaluate(() => (window.sameLoad = true));
    await over(files, middle);
    check((await overlay()) === 0, `a file over ${where || "the empty chat"}: no image drop`);
    await drag("drop", middle, files);
    await page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
    check((await page.evaluate(() => window.sameLoad)) === true && page.url() === url, "and dropped there, the page stays");
    check((await page.evaluate(() => window.refused)) === true, "the browser is told not to open it");
  }
  await page.click("#av-new-empty");
  await page.waitForSelector("#av-input");
  await over(link, middle);
  check((await overlay()) === 0, "a link over a new thread: no image drop");
  await drag("dragCancel", middle, link);
  await over(files, middle);
  check((await overlay()) === 1, "a file over a new thread: the image drop");
  await drag("drop", middle, files);
  await page.waitForSelector(".av-attachment");
  check((await overlay()) === 0, "dropped, it is attached");
  check(owner.errors.length === 0, `no page errors (${owner.errors.join(" | ")})`);
  await owner.ctx.close();
}

async function skills(browser) {
  const id = Date.now().toString(36);
  console.log("walk skills");
  const owner = await browserFor(browser, 1280, `skills-owner-${id}@example.com`);
  const member = await browserFor(browser, 390, `skills-member-${id}@example.com`);
  const stranger = await browserFor(browser, 390, `skills-stranger-${id}@example.com`);
  const ws = (await papi(owner, "POST", "/papi/workspaces", { name: `Skills ${id}`, slug: `skills-${id}` })).workspace;
  const memberId = psql(database, `SELECT id FROM users WHERE email = 'skills-member-${id}@example.com'`);
  psql(database, `INSERT INTO memberships (workspace_id, user_id, role, inserted_at, updated_at) VALUES ('${ws.id}', '${memberId}', 'member', now(), now())`);
  for (const who of [owner, member]) who.csrf = (await (await who.page.request.get(`${base}/papi/me`)).json()).csrf;
  const key = (await papi(owner, "POST", `/papi/workspaces/${ws.slug}/agents/deployer`, {})).key;
  const sync = async (commit, entries) => {
    const res = await fetch(`${base}/api/workspaces/${ws.slug}/agent/skills/sync`, {
      method: "POST",
      headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
      body: JSON.stringify({ commit, skills: entries }),
    });
    const text = await res.text();
    if (!res.ok) throw new Error(`agent POST /skills/sync: ${res.status} ${text}`);
    return JSON.parse(text);
  };
  const o = owner.page;
  const m = member.page;

  // None yet: the content says what skills are and how they get here.
  await o.goto(`${base}/w/${ws.slug}`);
  await o.waitForSelector("#av-inbox");
  await section(o, "skills");
  await o.waitForSelector("#av-skills-empty");
  check(o.url().endsWith(`/w/${ws.slug}/skills`), "the Skills tab opens /skills");
  check((await o.locator("#nav-skills").getAttribute("class")).includes("is-on"), "Skills is lit in the bar");
  check(/\.claude\/skills\/<name>\/SKILL\.md/.test(await o.textContent("#av-skills-empty")), "with none yet, the content says where skills live and how they get here");
  check((await o.textContent("#av-skills-foot")) === "No skills, never synced", "the rail's foot says nothing was ever synced");
  check(
    (await o.locator("#av-skills-none").isHidden()) && (await o.getByText("No skills yet.").filter({ visible: true }).count()) === 1,
    "with none yet, \"No skills yet.\" is said once at 1280: in the content, the rail's list blank",
  );
  check((await o.locator("#av-skills-sync").getAttribute("class")).includes("av-btn-secondary"), "Sync is the quiet button");
  await frameHolds(o, check, "Skills, none yet");
  await shoot(o, "skills-01-empty");

  // The deployer syncs two: the open page shows them, live.
  await sync("3f2a9c1d5e7b8a6c4d2e0f1a3b5c7d9e1f2a4b6c", [
    skillEntry("db-migrations", MIGRATIONS("Every change is expand-only."), [{ path: "checklist.md", size: 1840 }, { path: "examples/add_column.exs", size: 612 }]),
    skillEntry("release-notes", NOTES),
  ]);
  await o.waitForSelector("#av-skill-row-release-notes");
  check(true, "a sync through the deployer's key reaches the open page live");
  const rows = await o.locator("#av-skills-rows [data-rail-row]").evaluateAll((els) => els.map((e) => e.id));
  check(rows.join(",") === "av-skill-row-db-migrations,av-skill-row-release-notes", "the rail lists the skills by name");
  check((await o.textContent("#av-skill-row-db-migrations")).includes("Write and review a database migration, expand-only."), "a row says its skill's name and what it is for");
  check(/^2 skills, synced .* from 3f2a9c1$/.test(await o.textContent("#av-skills-foot")), `the foot says how many, when and from which commit (${await o.textContent("#av-skills-foot")})`);
  await o.waitForSelector("#av-skills-pick");
  await frameHolds(o, check, "Skills, no skill picked");
  await shoot(o, "skills-02-list");

  // The rail's arrows move between its rows.
  await o.focus("#av-skill-row-db-migrations");
  await o.keyboard.press("ArrowDown");
  check((await o.evaluate(() => document.activeElement.id)) === "av-skill-row-release-notes", "ArrowDown moves to the next skill");
  await o.keyboard.press("ArrowUp");
  check((await o.evaluate(() => document.activeElement.id)) === "av-skill-row-db-migrations", "ArrowUp moves back");

  // One opened: its Markdown, not its frontmatter; its other files.
  await o.keyboard.press("Enter");
  await o.waitForSelector("#av-skill-body");
  check(o.url().endsWith("/skills/db-migrations"), "a skill lives at /skills/<name>");
  check((await o.textContent("#av-skill-name")) === "db-migrations", "the head says its name");
  check(/^Synced from 3f2a9c1, .*, by the deployer$/.test(await o.textContent("#av-skill-synced")), `and the sync that wrote it (${await o.textContent("#av-skill-synced")})`);
  check((await o.textContent("#av-skill-body h2")) === "Database migrations", "SKILL.md's heading is a heading");
  check((await o.textContent("#av-skill-body pre code")).includes("ALTER TABLE threads ADD COLUMN archived_at timestamptz;"), "its code block is a code block");
  const drawn = await o.textContent("#av-skill-body");
  check(!drawn.includes("description:") && !drawn.includes("name: db-migrations"), "its frontmatter is not drawn");
  check((await o.textContent("#av-skill-lead")) === "Write and review a database migration, expand-only.", "the frontmatter's description leads");
  check(drawn.includes('<b id="skill-html">not markup</b>') && (await o.locator("#skill-html").count()) === 0, "HTML in a skill is its characters, never an element");
  const files = await o.textContent("#av-skill-files");
  check(files.includes("checklist.md") && files.includes("1.8 KB") && files.includes("examples/add_column.exs") && files.includes("612 bytes"), "its other files are listed, with sizes");
  check(files.includes("live in the repository") && (await o.locator("#av-skill-files a").count()) === 0, "said to live in the repository, with no link to them");
  check(/AGENT/.test(await o.textContent("#av-skill-record")), "its record says an agent sent it");
  await frameHolds(o, check, "Skills, a skill open");
  await shoot(o, "skills-03-skill");

  // The member, on a phone: the section through the drawer.
  await m.goto(`${base}/w/${ws.slug}`);
  await m.waitForSelector("#av-inbox");
  await m.click("#nav-open");
  await m.waitForSelector("#drawer #nav-skills");
  await shoot(m, "skills-04-drawer-390");
  await m.click("#drawer #nav-skills");
  await m.waitForSelector("#av-skill-row-db-migrations");
  check(await m.locator("#av-skills-sync").isVisible(), "a member reads the skills on a phone, and has Sync");
  await shoot(m, "skills-05-list-390");

  // The member presses Sync: both pages say who asked, live; nothing moves.
  const still = async (page) => [await stableBox(page, "#workspace .av-list .av-col-head"), await stableBox(page, "#av-skill-row-db-migrations")].map((b) => [b.x, b.y, b.width, b.height].join(",")).join(" ");
  const before = { o: await still(o), m: await still(m) };
  await m.click("#av-skills-sync");
  await m.waitForSelector("#av-skills-pending");
  await o.waitForSelector("#av-skills-pending");
  const asked = new RegExp(`^Asked .* by ${member.user.username}: waiting for the deployer$`);
  check(asked.test(await m.textContent("#av-skills-pending")), `the member's page says who asked (${await m.textContent("#av-skills-pending")})`);
  check(asked.test(await o.textContent("#av-skills-pending")), "the owner's page says the same, live");
  check((await m.locator("#av-skills-sync").count()) === 0 && (await o.locator("#av-skills-sync").count()) === 0, "the words take the button's place on both");
  check((await still(o)) === before.o && (await still(m)) === before.m, "the rail's head and its first row are where they were on both");
  await shoot(o, "skills-06-pending");
  await shoot(m, "skills-07-pending-390");

  // The deployer syncs again, one skill changed: the pending state clears
  // and the open skill's words are the new ones, live.
  const second = await sync("9b8a7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a0b", [
    skillEntry("db-migrations", MIGRATIONS("Backfill in batches of a thousand rows."), [{ path: "checklist.md", size: 1840 }, { path: "examples/add_column.exs", size: 612 }]),
    skillEntry("release-notes", NOTES),
  ]);
  check(second.changed.join(",") === "db-migrations" && second.sync.requested !== null, "the second sync changed one skill and answered the request");
  await o.waitForSelector("#av-skills-sync");
  await m.waitForSelector("#av-skills-sync");
  check((await o.locator("#av-skills-pending").count()) === 0 && (await m.locator("#av-skills-pending").count()) === 0, "a sync clears the pending state on both pages, live");
  await until("the open skill's new words", async () => (await o.textContent("#av-skill-body")).includes("Backfill in batches of a thousand rows."));
  check(!(await o.textContent("#av-skill-body")).includes("Every change is expand-only."), "the changed skill's words replace the old ones");
  await until("the foot's new commit", async () => (await o.textContent("#av-skills-foot")).endsWith("from 9b8a7c6"));
  check((await o.textContent("#av-skill-record")).includes(`asked for by ${member.user.username}`), "the skill's record says who asked for that sync");

  // A third sync drops the open skill: the section's own not-found.
  await sync("1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b", [skillEntry("release-notes", NOTES)]);
  await o.waitForSelector("#av-skill-missing");
  // The list and the skill are two reads: either may answer first.
  await o.waitForSelector("#av-skill-row-db-migrations", { state: "detached" });
  check((await o.locator("#av-skill-row-db-migrations").count()) === 0 && (await o.locator("#av-skill-row-release-notes").count()) === 1, "a skill removed while open is said gone, its row with it, the rail still there");
  await frameHolds(o, check, "Skills, a skill that is gone");
  await shoot(o, "skills-08-gone");

  // A stranger: the unknown page at the section's addresses, and its doors.
  for (const p of [`/w/${ws.slug}/skills`, `/w/${ws.slug}/skills/release-notes`]) {
    const res = await stranger.page.goto(`${base}${p}`);
    check(res.status() === 404, `a stranger at ${p} is answered 404`);
    await stranger.page.waitForSelector("#not-found");
  }
  const nowhere = await stranger.page.request.get(`${base}/papi/workspaces/no-such-workspace-${id}/skills`);
  const theirs = await stranger.page.request.get(`${base}/papi/workspaces/${ws.slug}/skills`);
  check(theirs.status() === 404 && (await theirs.text()) === (await nowhere.text()), "and the list's door answers a stranger as it does for a workspace that is not there");

  for (const [name, b] of [["owner", owner], ["member", member], ["stranger", stranger]]) {
    check(b.errors.length === 0, `no page errors for the ${name} (${b.errors.join(" | ")})`);
    await b.ctx.close();
  }
}

// The text fields moved onto the shared parts (`Ui.TextArea`; docs/client.md,
// "Text fields"): on a phone each is as `fieldOk` wants it, at 390 and at
// 320; at a desk each is drawn as it always was.
async function fields(browser) {
  const id = Date.now().toString(36);
  console.log("walk text fields");
  const owner = await browserFor(browser, 390, `fields-${id}@example.com`);
  const ws = (await papi(owner, "POST", "/papi/workspaces", { name: `Fields ${id}`, slug: `fields-${id}` })).workspace;
  const page = owner.page;
  const boxes = [
    ["docs/new", "#av-doc-questions", "a doc's answers", "12px"],
    ["docs/new", "#av-doc-body-input", "a doc's text", "14px"],
    ["docs/queries/new", "#av-query-sql-input", "a query's SQL", "14px"],
  ];
  for (const [width, height, visible] of [[390, 844, 330], [320, 568, 250]]) {
    await page.setViewportSize({ width, height });
    for (const [at, selector, name] of boxes) {
      await page.goto(`${base}/w/${ws.slug}/${at}`);
      await page.waitForSelector(selector);
      await page.fill(selector, Array.from({ length: 30 }, (_, i) => `line ${i + 1} of the words`).join("\n"));
      const wrong = await fieldOk(page, selector, { visible });
      check(wrong.length === 0, `${name} at ${width}, the keyboard up (${visible}px in view): 16px type, a 44px target, a name, the caret's line over the keyboard (${wrong.join("; ")})`);
      if (width === 390) await shoot(page, `fields-${selector.slice(4)}`);
      await page.fill(selector, "");
    }
  }
  // A phone on its side is still a phone: wider than 700, a finger's.
  await page.setViewportSize({ width: 844, height: 390 });
  for (const [at, selector, name] of boxes) {
    await page.goto(`${base}/w/${ws.slug}/${at}`);
    await page.waitForSelector(selector);
    const drawn = await page.evaluate((s) => getComputedStyle(document.querySelector(s)).fontSize, selector);
    check(drawn === "16px", `${name} on a phone on its side (844 wide) has 16px type (${drawn})`);
  }
  // On its side with the keyboard up (170px left): the line being typed
  // is really seen, not under the Why and Save row held at the foot.
  for (const [at, selector, name] of boxes.slice(1)) {
    await page.goto(`${base}/w/${ws.slug}/${at}`);
    await page.waitForSelector(selector);
    await page.fill(selector, Array.from({ length: 30 }, (_, i) => `line ${i + 1} of the words`).join("\n"));
    const wrong = await fieldOk(page, selector, { visible: 170 });
    check(wrong.length === 0, `${name} on a phone on its side, the keyboard up (170px in view): the caret's line is seen, nothing over it (${wrong.join("; ")})`);
    await page.fill(selector, "");
  }
  // A long doc: its text and its preview scroll inside the editor, which
  // is never as tall as the doc, so Save stays on the screen: a phone in
  // Preview, and a tablet (a finger's, two panes).
  const long = Array.from({ length: 300 }, (_, i) => `Line ${i + 1} of a long doc.\n`).join("\n");
  const saveAt = (p) => p.evaluate(() => { const r = document.querySelector("#av-doc-save").getBoundingClientRect(); return { top: Math.round(r.top), bottom: Math.round(r.bottom), high: window.innerHeight }; });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${base}/w/${ws.slug}/docs/new`);
  await page.waitForSelector("#av-doc-body-input");
  await page.fill("#av-doc-body-input", long);
  await page.locator(".av-doc-tabs button", { hasText: "Preview" }).click();
  await page.waitForSelector("#av-doc-editor.is-preview");
  await until("the preview drawn", () => page.evaluate(() => document.querySelector("#av-doc-editor .av-doc-preview").scrollHeight > 2000));
  const phoneSave = await saveAt(page);
  check(phoneSave.top > 0 && phoneSave.bottom <= phoneSave.high, `a 300 line doc at 390 in Preview: Save is on the screen (${phoneSave.top} to ${phoneSave.bottom} of ${phoneSave.high})`);
  const tctx = await browser.newContext({ viewport: { width: 1024, height: 768 }, colorScheme: "dark", hasTouch: true });
  const tablet = await tctx.newPage();
  const tabletErrors = [];
  tablet.on("pageerror", (e) => tabletErrors.push(e.message));
  await tablet.goto(`${base}/dev/login-as/${encodeURIComponent(`fields-${id}@example.com`)}?to=/`);
  await tablet.waitForSelector(".av-bar, .av-shell");
  await tablet.goto(`${base}/w/${ws.slug}/docs/new`);
  await tablet.waitForSelector("#av-doc-body-input");
  await tablet.fill("#av-doc-body-input", long);
  await until("the tablet's preview drawn", () => tablet.evaluate(() => document.querySelector("#av-doc-editor .av-doc-preview").scrollHeight > 2000));
  const tabletSave = await saveAt(tablet);
  check(tabletSave.top > 0 && tabletSave.bottom <= tabletSave.high, `a 300 line doc on a tablet (1024 by 768, a finger's): Save is on the screen (${tabletSave.top} to ${tabletSave.bottom} of ${tabletSave.high})`);
  check(tabletErrors.length === 0, `no page errors on the tablet (${tabletErrors.join(" | ")})`);
  await tctx.close();

  // The reader is not pulled back: with the caret in a doc's answers and
  // the keyboard up, a scroll by hand stays where it was put whatever the
  // viewport and the layout then do; a key brings the line back.
  await page.goto(`${base}/w/${ws.slug}/docs/new`);
  await page.waitForSelector("#av-doc-questions");
  await page.fill("#av-doc-questions", Array.from({ length: 30 }, (_, i) => `Question ${i + 1}?`).join("\n"));
  await page.focus("#av-doc-questions");
  const kb = (h) => page.evaluate((h) => { const vv = window.visualViewport; Object.defineProperty(vv, "height", { configurable: true, get: () => h ?? window.innerHeight }); vv.dispatchEvent(new Event("resize")); }, h);
  const edTop = () => page.evaluate(() => document.querySelector("#av-doc-editor").scrollTop);
  await kb(330);
  await until("the answers brought over the keyboard", async () => (await edTop()) > 0);
  const brought0 = await edTop();
  await page.mouse.move(195, 200);
  await page.mouse.wheel(0, -60);
  await until("the scroll by hand", async () => (await edTop()) < brought0);
  const put = await edTop();
  await page.evaluate(() => {
    const vv = window.visualViewport;
    vv.dispatchEvent(new Event("resize"));
    vv.dispatchEvent(new Event("scroll"));
    const more = document.createElement("div");
    more.id = "more-below";
    more.style.height = "40px";
    document.querySelector("#av-doc-editor").appendChild(more);
  });
  await kb(290);
  // lint-ok: an absence (nothing may scroll the editor back); nothing to poll for
  await page.waitForTimeout(400);
  const after = await edTop();
  check(after === put, `a scroll by hand with the caret in a field stays put when the viewport speaks with the same height, pans, the keyboard grows 40px and the layout changes (${put}, then ${after})`);
  await page.keyboard.type("x");
  await until("a key brings the line back", async () => (await edTop()) > put);
  check(true, "and a key brings the line being typed back over the keyboard");
  await page.evaluate(() => document.querySelector("#more-below")?.remove());
  // Leaving the doc with the keyboard up: the rules go off with the field.
  await page.evaluate(() => history.back());
  await page.waitForFunction(() => !document.querySelector("#av-doc-questions"));
  await page.waitForFunction(() => !document.documentElement.hasAttribute("data-keyboard"));
  check(true, "leaving a doc with the keyboard up switches the keyboard's rules off, with no word from the viewport");
  await kb(null);

  // With seven answers written at 320 by 568 the text is still five lines
  // or more, and it is the text a tap in its middle meets, not the Save row.
  await page.setViewportSize({ width: 320, height: 568 });
  await page.goto(`${base}/w/${ws.slug}/docs/new`);
  await page.waitForSelector("#av-doc-questions");
  await page.fill("#av-doc-questions", Array.from({ length: 7 }, (_, i) => `Question ${i + 1}?`).join("\n"));
  const small = await page.evaluate(() => {
    const t = document.querySelector("#av-doc-body-input");
    t.scrollIntoView({ block: "nearest" });
    const r = t.getBoundingClientRect();
    const over = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
    return { height: Math.round(r.height), met: over === t };
  });
  check(small.height >= 128 && small.met, `at 320 by 568 with seven answers written, a doc's text is five lines or more (${small.height}px) and a tap in its middle meets it`);
  // The sheet's keyboard rules are for a finger with the caret in a text
  // field only: a shorter visual viewport alone (a pinch zoom at a desk, a
  // phone's bars) switches nothing on, and the caret leaving switches it off.
  const desk = await browserFor(browser, 1280, `fields-desk-${id}@example.com`);
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${base}/w/${ws.slug}/docs/new`);
  await page.waitForSelector("#av-doc-body-input");
  const short = (p, h) => p.evaluate((h) => { const vv = window.visualViewport; Object.defineProperty(vv, "height", { configurable: true, get: () => h ?? window.innerHeight }); vv.dispatchEvent(new Event("resize")); }, h);
  const on = (p) => p.evaluate(() => document.documentElement.hasAttribute("data-keyboard"));
  await page.evaluate(() => document.activeElement?.blur());
  await short(page, 794);
  check(!(await on(page)), "a phone whose visual viewport is 50px short with no caret anywhere: the keyboard's rules stay off");
  await page.focus("#av-doc-body-input");
  await page.waitForFunction(() => document.documentElement.hasAttribute("data-keyboard"));
  await page.evaluate(() => document.activeElement?.blur());
  await page.waitForFunction(() => !document.documentElement.hasAttribute("data-keyboard"));
  check(true, "they come on when a text field takes the caret, and go off when it leaves, with no word from the viewport");
  await short(page, null);
  const dws = (await papi(desk, "POST", "/papi/workspaces", { name: `Desk ${id}`, slug: `fields-desk-${id}` })).workspace;
  await desk.page.goto(`${base}/w/${dws.slug}/docs/new`);
  await desk.page.waitForSelector("#av-doc-body-input");
  await desk.page.focus("#av-doc-body-input");
  await short(desk.page, 500);
  // lint-ok: an absence (nothing may switch on at a desk); nothing to poll for
  await desk.page.waitForTimeout(300);
  check(!(await on(desk.page)), "at a desk with a mouse, a shorter visual viewport (a pinch zoom) with the caret in the text: the keyboard's rules stay off");
  await short(desk.page, null);

  // The rules themselves (assets/js/workspace/workspace_field.js).
  const source = fs.readFileSync(path.join(__dirname, "../../assets/js/workspace/workspace_field.js"), "utf8");
  const { caretShift, brought, keyboardOn, brings, returns, byHand } = await import(`data:text/javascript,${encodeURIComponent(source)}`);
  const band = { top: 100, bottom: 330 };
  check(
    [caretShift({ top: 120, bottom: 144 }, band), caretShift({ top: 333, bottom: 356 }, band), caretShift({ top: 60, bottom: 84 }, band), caretShift({ top: 100, bottom: 330 }, band), caretShift({ top: 50, bottom: 400 }, band), caretShift({ top: 0, bottom: 10 }, { top: 5, bottom: 5 })].join(" ") === "0 26 -40 0 70 0",
    "the caret's line: in the band nothing moves; under the keyboard it comes up by what is under; above the band it comes down; taller than the band its end shows; no band, nothing",
  );
  check(brought({ top: 0, bottom: 44 }, { top: 10, bottom: 34 }, band).bottom === 44 && brought({ top: 0, bottom: 400 }, { top: 10, bottom: 34 }, band).bottom === 34, "what is brought: the whole box if the band has room for it, else the line being typed");
  check(
    [keyboardOn({ coarse: true, short: true, field: true }), keyboardOn({ coarse: false, short: true, field: true }), keyboardOn({ coarse: true, short: true, field: false }), keyboardOn({ coarse: true, short: false, field: true })].join(" ") === "true false false false",
    "the keyboard's rules: a finger, a shorter viewport and the caret in a text field, all three",
  );

  check(
    ["focus", "key", "height", "layout", "same", "pan", "blur"].map((c) => `${+brings(c, false)}${+brings(c, true)}`).join(" ") === "11 11 10 10 00 00 00" && ["focus", "key", "height", "layout", "same", "pan"].map((c) => +returns(c)).join("") === "110000",
    "when the field is brought: the caret arriving and a key always; a real change of height or of the layout only if the person has not scrolled away; the same height and a pan never; and only their own act ends the being away",
  );
  check(
    [byHand({ top: 100, own: 100, touched: 990, now: 1000 }), byHand({ top: 160, own: 100, touched: 990, now: 1000 }), byHand({ top: 160, own: null, touched: 990, now: 1000 }), byHand({ top: 160, own: 100, touched: -Infinity, now: 1000 }), byHand({ top: 160, own: 100, touched: 0, now: 5000 })].join(" ") === "false true true false false",
    "a scroll is the person's when it is not the one just made for them and a finger or a wheel moved within the second",
  );

  // At a desk with a mouse each is drawn as it was.
  for (const [at, selector, name, size] of boxes) {
    await desk.page.goto(`${base}/w/${dws.slug}/${at}`);
    await desk.page.waitForSelector(selector);
    const drawn = await desk.page.evaluate((s) => getComputedStyle(document.querySelector(s)).fontSize, selector);
    check(drawn === size, `${name} at a desk is drawn as it was (${drawn} type)`);
  }
  const sql = await desk.page.evaluate(() => { const e = document.querySelector("#av-query-sql-input"); return [e.getAttribute("autocapitalize"), e.getAttribute("autocorrect"), e.getAttribute("spellcheck")].join(","); });
  check(sql === "none,off,false", `a query's SQL is typed as code: nothing capitalised, corrected or spell-checked (${sql})`);
  check(desk.errors.length === 0, `no page errors at the desk (${desk.errors.join(" | ")})`);
  await desk.ctx.close();
  check(owner.errors.length === 0, `no page errors for the text fields (${owner.errors.join(" | ")})`);
  await owner.ctx.close();
}

// A doc being written is kept on the device (docs/client.md, "A doc's
// draft"): left and come back to, over a reload, cleared by Save and by
// Discard draft, each doc's its own, each person's their own.
async function drafts(browser) {
  const id = Date.now().toString(36);
  console.log("walk doc drafts");
  const owner = await browserFor(browser, 390, `drafts-${id}@example.com`);
  const ws = (await papi(owner, "POST", "/papi/workspaces", { name: `Drafts ${id}`, slug: `drafts-${id}` })).workspace;
  const W = `/papi/workspaces/${ws.slug}`;
  const page = owner.page;
  const made = (await papi(owner, "POST", `${W}/docs`, { title: "Saved title", body: "Saved words.", why: "Begin", questions: ["Saved?"] })).doc;
  const edit = `${base}/w/${ws.slug}/docs/${made.slug}/edit`;
  const fresh = `${base}/w/${ws.slug}/docs/new`;
  const read = () => page.evaluate(() => ["#av-doc-title-input", "#av-doc-body-input", "#av-doc-questions", "#av-doc-why"].map((s) => document.querySelector(s).value).join(" | "));
  const keys = () => page.evaluate(() => Object.keys(localStorage).filter((k) => k.startsWith("av-docdraft-")).sort().join(","));
  const line = () => page.locator("#av-doc-draft-kept");
  const opened = async (url) => { await page.goto(url); await page.waitForSelector("#av-doc-body-input"); };

  // A new doc: typed, left by a link and come back to; then a reload.
  await page.goto(`${base}/w/${ws.slug}/docs`);
  await page.click("#av-doc-new");
  await page.waitForSelector("#av-doc-body-input");
  await page.fill("#av-doc-title-input", "A new one");
  await page.fill("#av-doc-body-input", "Words of the new doc.\nTwo lines.");
  await page.fill("#av-doc-questions", "What is new?");
  await page.fill("#av-doc-why", "First");
  const typedNew = "A new one | Words of the new doc.\nTwo lines. | What is new? | First";
  await until("the device to hold the new doc's draft", async () => /-n$/.test(await keys()));
  await page.evaluate(() => history.back());
  await page.waitForSelector("#av-doc-body-input", { state: "detached" });
  await page.evaluate(() => history.forward());
  await page.waitForSelector("#av-doc-body-input");
  check((await read()) === typedNew, "a new doc typed, left and come back to: every word is there");
  await opened(fresh);
  await until("the draft back after a reload", async () => (await read()) === typedNew);
  check((await line().innerText()).includes("Your draft, kept on this device.") && (await line().locator("#av-doc-draft-discard").count()) === 1, `after a reload the editor opens with the draft and says so, with Discard draft (${(await line().innerText()).trim()})`);
  await shoot(page, "drafts-01-new-restored");

  // Another doc's editor has its own words, not these; its own draft too.
  await opened(edit);
  await until("the saved doc in its editor", async () => (await read()) === "Saved title | Saved words. | Saved? | ");
  check((await line().count()) === 0, "a doc's editor does not take the new doc's draft: the saved words, and no line");
  await page.fill("#av-doc-body-input", "Saved words, and more.");
  await until("the device to hold both drafts", async () => (await keys()).split(",").length === 2);
  await opened(edit);
  await until("the doc's draft back", async () => (await read()) === "Saved title | Saved words, and more. | Saved? | ");
  await opened(fresh);
  await until("the new doc's draft still its own", async () => (await read()) === typedNew);
  check(true, "two docs' drafts do not mix: each editor opens with its own");

  // A second person in the same browser sees nothing of them.
  const otherMail = `drafts-b-${id}@example.com`;
  await page.goto(`${base}/dev/login-as/${encodeURIComponent(otherMail)}?to=/`);
  await page.waitForSelector(".av-bar, .av-shell");
  psql(database, `INSERT INTO memberships (workspace_id, user_id, role, inserted_at, updated_at) SELECT w.id, u.id, 'member', now(), now() FROM workspaces w, users u WHERE w.slug = '${ws.slug}' AND u.email = '${otherMail}'`);
  await opened(fresh);
  // lint-ok: an absence (no draft may arrive for this person); nothing to poll for
  await page.waitForTimeout(400);
  check((await read()) === " |  |  | " && (await line().count()) === 0, `a second person on the same device opens an empty editor (${await read()})`);
  await opened(edit);
  await until("the saved doc for the second person", async () => (await read()) === "Saved title | Saved words. | Saved? | ");
  check((await line().count()) === 0, "and the saved doc, not the first person's draft of it");
  await page.goto(`${base}/dev/login-as/${encodeURIComponent(`drafts-${id}@example.com`)}?to=/`);
  await page.waitForSelector(".av-bar, .av-shell");
  owner.csrf = (await (await page.request.get(`${base}/papi/me`)).json()).csrf;

  // Close keeps the draft (a stray tap on the X loses nothing), and says so.
  await opened(edit);
  await until("the doc's draft back for its person", async () => (await read()) === "Saved title | Saved words, and more. | Saved? | ");
  check((await page.getAttribute("#av-doc-discard", "aria-label")) === "Close. Your draft is kept", "Close says the draft is kept");
  await page.click("#av-doc-discard");
  await page.waitForSelector("#av-doc-body-input", { state: "detached" });
  check((await keys()).includes(`-d-${made.slug}`), "Close leaves the draft on the device");
  await page.click("#av-doc-edit");
  await page.waitForSelector("#av-doc-body-input");
  await until("the draft in the editor opened again", async () => (await read()) === "Saved title | Saved words, and more. | Saved? | ");
  check((await line().innerText()).includes("Your draft, kept on this device."), "and the editor opened again has it, with its line");

  // Discard draft: the saved version again, the device forgets, and Undo
  // puts every word back while the editor stays open.
  await page.click("#av-doc-draft-discard");
  await until("the saved words again", async () => (await read()) === "Saved title | Saved words. | Saved? | ");
  check(/Draft discarded\.\s*Undo/.test(await line().innerText()) && !(await keys()).includes(`-d-${made.slug}`), `Discard draft shows the saved version again, offers Undo, and the device forgets it (${(await line().innerText()).trim()})`);
  await shoot(page, "drafts-03-discarded");
  await page.click("#av-doc-draft-undo");
  await until("the draft back by Undo", async () => (await read()) === "Saved title | Saved words, and more. | Saved? | ");
  await until("the device to hold it again", async () => (await keys()).includes(`-d-${made.slug}`));
  check((await line().innerText()).includes("Discard draft"), "Undo puts every word back, in the editor and on the device");
  await page.click("#av-doc-draft-discard");
  await until("the saved words again", async () => (await read()) === "Saved title | Saved words. | Saved? | ");
  await opened(edit);
  // lint-ok: an absence (no draft may come back); nothing to poll for
  await page.waitForTimeout(400);
  check((await read()) === "Saved title | Saved words. | Saved? | " && (await line().count()) === 0, "a draft discarded does not come back after a reload");

  // Another tab of the same person showing a draft it has not typed in
  // reads the saved doc again when the draft is discarded here.
  await page.fill("#av-doc-body-input", "For two tabs.");
  await until("the device to hold the doc's draft", async () => (await keys()).includes(`-d-${made.slug}`));
  const tab = await owner.ctx.newPage();
  await tab.goto(edit);
  await tab.waitForFunction(() => document.querySelector("#av-doc-body-input")?.value === "For two tabs.");
  await page.click("#av-doc-discard");
  await page.click("#av-doc-edit");
  await page.waitForSelector("#av-doc-draft-discard");
  await page.click("#av-doc-draft-discard");
  await tab.waitForFunction(() => document.querySelector("#av-doc-body-input")?.value === "Saved words." && !document.querySelector("#av-doc-draft-kept"));
  check(true, "another tab showing the draft untouched reads the saved doc again when it is discarded here");
  await tab.close();

  // The saved doc moves on while a draft of it is kept: said, the save is
  // refused, the new version can be read, and "Keep my words" puts the
  // draft onto it by the person's own choice.
  await page.fill("#av-doc-body-input", "My change.");
  await page.fill("#av-doc-why", "Mine");
  await until("the device to hold the doc's draft again", async () => (await keys()).includes(`-d-${made.slug}`));
  await papi(owner, "POST", `${W}/docs/${made.slug}`, { base: made.version, why: "Elsewhere", body: "Changed elsewhere." });
  await opened(edit);
  await until("the draft back over a doc that moved on", async () => (await read()) === "Saved title | My change. | Saved? | Mine");
  const movedLine = (await line().innerText()).replace(/\s+/g, " ").trim();
  check(/began from v1 and the doc is now at v2/.test(movedLine) && /Read v2/.test(movedLine) && /Keep my words on v2: saving will then replace v2 with your draft/.test(movedLine), `a draft of a doc that has changed since says so, with the way to read it and to keep the words (${movedLine})`);
  await shoot(page, "drafts-02-moved");
  let saves = 0;
  page.on("request", (r) => r.method() === "POST" && r.url().endsWith(`/docs/${made.slug}`) && (saves += 1));
  const onKeep = () => page.evaluate(() => document.activeElement?.id === "av-doc-draft-onto");
  await page.click("#av-doc-save");
  await until("Save to go to the line's Keep my words", onKeep);
  const after = (await papi(owner, "GET", `${W}/docs/${made.slug}`)).doc;
  check(saves === 0 && after.body === "Changed elsewhere." && (await read()).includes("My change.") && (await page.locator("#av-doc-save-error").innerText()).trim() === "", `Save on a doc that moved sends nothing (${saves}): it goes to the line's Keep my words, nothing overwritten, the words still in the editor`);
  await page.click("#av-doc-draft-read");
  await page.waitForSelector("#av-doc-body-input", { state: "detached" });
  await until("the new version read", async () => (await page.locator(".av-doc .av-md").first().innerText()).includes("Changed elsewhere."));
  await page.click("#av-doc-edit");
  await page.waitForSelector("#av-doc-draft-onto");
  check((await read()) === "Saved title | My change. | Saved? | Mine", "Read v2 shows the new version, and the draft is still in the editor after");
  await page.click("#av-doc-draft-onto");
  await until("the draft onto v2", async () => (await page.locator("#av-doc-save").innerText()).trim() === "Save v3");
  check((await line().locator("#av-doc-draft-onto").count()) === 0, "Keep my words on v2: the draft is from v2 now");
  await page.click("#av-doc-save");
  await page.waitForSelector("#av-doc-body-input", { state: "detached" });
  const kept3 = (await papi(owner, "GET", `${W}/docs/${made.slug}`)).doc;
  check(kept3.version === 3 && kept3.body === "My change.", `and Save then goes through as v3 with the person's words (${kept3.version}: ${kept3.body})`);

  // The doc moves on WHILE the editor is open (an agent or another person
  // saves as its person types): the line says so with the real latest
  // version, twice over; Save sends nothing and shows the line; Keep my words, Save, and the new
  // version holds exactly the person's words.
  const elsewhere = await browserFor(browser, 390, otherMail);
  await opened(edit);
  await until("the saved doc", async () => (await read()) === "Saved title | My change. | Saved? | ");
  await page.fill("#av-doc-body-input", "Typed with the editor open.");
  await page.fill("#av-doc-why", "Open");
  await papi(elsewhere, "POST", `${W}/docs/${made.slug}`, { base: 3, why: "Another person", body: "Another person's words." });
  await until("the line to say the doc moved on", async () => /began from v3 and the doc is now at v4/.test(await line().innerText().catch(() => "")));
  check((await page.locator("#av-doc-newer").count()) === 0 && (await line().locator("#av-doc-draft-onto").innerText()) === "Keep my words on v4", "the doc saved by another person while the editor is open: one line says so, with Keep my words on v4");
  // As on a phone: the keyboard up, the caret in the text, the line
  // above what is seen. A tap on Save sends nothing and brings the line,
  // with its Keep my words, into the band over the keyboard.
  const kb = (h) => page.evaluate((h) => { const vv = window.visualViewport; Object.defineProperty(vv, "height", { configurable: true, get: () => h ?? window.innerHeight }); vv.dispatchEvent(new Event("resize")); }, h);
  await page.fill("#av-doc-body-input", "Typed with the editor open." + "\nA line.".repeat(40));
  await page.focus("#av-doc-body-input");
  await kb(330);
  await page.keyboard.press("End");
  const band = () => page.evaluate(() => { const r = document.querySelector("#av-doc-draft-onto").getBoundingClientRect(); return { top: Math.round(r.top), bottom: Math.round(r.bottom), seen: r.top >= 0 && r.bottom <= window.visualViewport.height }; });
  const hidden = await band();
  saves = 0;
  await page.locator("#av-doc-save").dispatchEvent("click");
  await until("the line in the band over the keyboard", async () => (await onKeep()) && (await band()).seen);
  check(saves === 0, `keyboard up and the doc moved: a tap on Save sends nothing and brings the line into view (its Keep at ${hidden.top} before, ${(await band()).top} to ${(await band()).bottom} of 330 after)`);
  await shoot(page, "drafts-06b-save-brings-the-line");
  await kb(null);
  await page.fill("#av-doc-body-input", "Typed with the editor open.");
  await papi(elsewhere, "POST", `${W}/docs/${made.slug}`, { base: 4, why: "Again", body: "Another person's words, again." });
  await until("the line to name the newer latest", async () => /now at v5/.test(await line().innerText()));
  check((await line().locator("#av-doc-draft-onto").innerText()) === "Keep my words on v5" && (await read()).includes("Typed with the editor open."), "moved on twice: the line names the real latest, v5, the words still there");
  await shoot(page, "drafts-06-moved-while-open");
  await page.click("#av-doc-draft-onto");
  await until("the draft onto v5", async () => (await page.locator("#av-doc-save").innerText()).trim() === "Save v6");
  await page.click("#av-doc-save");
  await page.waitForSelector("#av-doc-body-input", { state: "detached" });
  const kept6 = (await papi(owner, "GET", `${W}/docs/${made.slug}`)).doc;
  check(kept6.version === 6 && kept6.body === "Typed with the editor open.", `Keep my words, then Save: v6 holds exactly the person's words (${kept6.version}: ${kept6.body})`);
  await elsewhere.ctx.close();

  // Two tabs both typed in one doc; one saves: the other's words are
  // still on the device (written back), and a reload has them.
  {
    const now = (await papi(owner, "GET", `${W}/docs/${made.slug}`)).doc;
    await opened(edit);
    await until("the saved doc", async () => (await read()).includes(now.body));
    const second = await owner.ctx.newPage();
    await second.goto(edit);
    await second.waitForSelector("#av-doc-body-input");
    await second.waitForFunction((b) => document.querySelector("#av-doc-body-input").value === b, now.body);
    await second.fill("#av-doc-body-input", "The second tab's words.");
    await page.fill("#av-doc-body-input", "The first tab's words.");
    await page.fill("#av-doc-why", "First tab");
    await page.click("#av-doc-save");
    await page.waitForSelector("#av-doc-body-input", { state: "detached" });
    await until("the second tab's words back on the device", async () => (await second.evaluate((slug) => { const k = Object.keys(localStorage).find((x) => x.endsWith(`-d-${slug}`)); return k ? JSON.parse(localStorage.getItem(k)).body : ""; }, made.slug)) === "The second tab's words.");
    await second.goto(edit);
    await second.waitForFunction(() => document.querySelector("#av-doc-body-input")?.value === "The second tab's words." && !!document.querySelector("#av-doc-draft-kept"));
    check(true, "two tabs typed in one doc and one saved: the other's words are still on the device, and a reload has them");
    await second.click("#av-doc-draft-discard");
    await second.close();
  }

  // The doc's page says a draft is kept: Edit reads "Edit draft". And the
  // browser is asked to warn before leaving only for words the device
  // did not keep.
  {
    const asks = () => page.evaluate(() => !window.dispatchEvent(new Event("beforeunload", { cancelable: true })));
    await opened(edit);
    await page.waitForFunction(() => !document.querySelector("#av-doc-draft-kept"));
    await page.fill("#av-doc-body-input", "A draft to close on.");
    await until("the device to hold it", async () => (await keys()).includes(`-d-${made.slug}`));
    check(!(await asks()), "words the device keeps: leaving asks nothing");
    await page.click("#av-doc-discard");
    await page.waitForSelector("#av-doc-edit");
    check((await page.locator("#av-doc-edit").innerText()).trim() === "Edit draft" && !(await asks()), "after Close the doc's page says Edit draft, and leaving asks nothing");
    await shoot(page, "drafts-07-edit-draft");
    await page.reload();
    await until("Edit draft after a reload, from the device", async () => (await page.locator("#av-doc-edit").innerText().catch(() => "")).trim() === "Edit draft");
    await page.click("#av-doc-edit");
    await page.waitForSelector("#av-doc-draft-kept");
    check(!(await asks()), "an editor opened on a kept draft asks nothing either");
    await page.evaluate(() => { const set = Storage.prototype.setItem; Storage.prototype.setItem = function (k, v) { if (String(k).startsWith("av-docdraft-")) throw new Error("full"); return set.call(this, k, v); }; });
    await page.locator("#av-doc-body-input").pressSequentially(" More");
    await until("the line to say the device did not keep it", async () => /not saved on this device: storage is full or blocked/.test(await line().innerText()));
    // The line is drawn a moment before the page is told to guard.
    await until("the guard for the words the device refused", asks);
    check(await asks(), `words the device refused: the line says so, and leaving asks (${(await line().innerText()).trim()})`);
    check((await page.locator("#av-doc-discard").getAttribute("aria-label")) === "Close. Your draft is not saved on this device", "and Close says the draft is not saved on this device");
    await shoot(page, "drafts-08-not-kept");
    await opened(edit);
    await page.waitForSelector("#av-doc-draft-discard");
    await page.click("#av-doc-draft-discard");
    await page.waitForSelector("#av-doc-draft-undo");
  }

  // Words typed while a save is on its way stay, a draft from the version
  // saved; the boxes are never locked.
  await opened(edit);
  await until("the saved doc again", async () => (await read()).includes(" | Saved? | ") && (await line().count()) === 0);
  await page.fill("#av-doc-body-input", "My change.");
  await page.fill("#av-doc-why", "Reset");
  await page.click("#av-doc-save");
  await page.waitForSelector("#av-doc-body-input", { state: "detached" });
  const before = (await papi(owner, "GET", `${W}/docs/${made.slug}`)).doc.version;
  await opened(edit);
  await until("the saved doc", async () => (await read()) === "Saved title | My change. | Saved? | ");
  await page.fill("#av-doc-body-input", "Sent words.");
  await page.fill("#av-doc-why", "Slow save");
  let letGo;
  const held = new Promise((r) => (letGo = r));
  await page.route(`**/docs/${made.slug}`, async (route) => { if (route.request().method() === "POST") await held; await route.continue(); });
  await page.click("#av-doc-save");
  await page.locator("#av-doc-body-input").pressSequentially(" And more, typed meanwhile.");
  letGo();
  await until("the save answered, the later words still there", async () => (await page.locator("#av-doc-save").innerText()).trim() === `Save v${before + 2}`);
  await page.unroute(`**/docs/${made.slug}`);
  const slow = (await papi(owner, "GET", `${W}/docs/${made.slug}`)).doc;
  check(slow.body === "Sent words." && (await read()) === "Saved title | Sent words. And more, typed meanwhile. | Saved? | " && (await line().count()) === 1, `words typed while a save is on its way stay in the editor as a draft from the version saved (saved: ${slow.body}; editor: ${await read()})`);
  await until("the device to hold them", async () => (await keys()).includes(`-d-${made.slug}`));

  // A draft says when it was kept once it is more than a day old.
  await page.evaluate((slug) => { const k = Object.keys(localStorage).find((x) => x.endsWith(`-d-${slug}`)); const v = JSON.parse(localStorage.getItem(k)); v.at = Date.now() - 22 * 24 * 3600 * 1000; localStorage.setItem(k, JSON.stringify(v)); }, made.slug);
  await opened(edit);
  await until("the old draft back", async () => (await line().count()) === 1);
  check(/kept on this device 3 wk ago\./.test(await line().innerText()), `a draft kept three weeks ago says so (${(await line().innerText()).trim()})`);
  await shoot(page, "drafts-04-old");

  // The doc deleted meanwhile reads as deleted, the draft still there.
  await papi(owner, "POST", `${W}/docs/${made.slug}/delete`, { why: "Gone" });
  await opened(edit);
  await until("the draft over a deleted doc", async () => (await line().count()) === 1);
  check(/This doc was deleted\. Your draft is kept: copy what you need\./.test(await line().innerText()) && (await read()).includes("typed meanwhile"), `a draft of a doc deleted since says so, its words still there (${(await line().innerText()).trim()})`);
  await shoot(page, "drafts-05-deleted");
  await page.click("#av-doc-draft-discard");

  // A key typed in the frame the editor appears, before the device has
  // answered, does not overwrite the draft not yet read: both are kept.
  await opened(fresh);
  await until("the new doc's draft", async () => (await read()) === typedNew);
  await page.addInitScript(() => {
    new MutationObserver((_, o) => {
      const box = document.querySelector("#av-doc-body-input");
      if (!box || box.value !== "") return;
      o.disconnect();
      box.value = "EARLY";
      box.dispatchEvent(new Event("input", { bubbles: true }));
    }).observe(document, { childList: true, subtree: true });
  });
  await opened(fresh);
  await until("the draft and the early key", async () => /Words of the new doc\./.test(await read()) && /EARLY/.test(await read()));
  check((await read()).startsWith("A new one | ") && (await read()).includes("Two lines."), `a key typed before the device answered joins the draft; nothing of either is lost (${await read()})`);
  await page.fill("#av-doc-body-input", "Words of the new doc.\nTwo lines.");

  // Save clears: the new doc saved, its draft is gone from the device.
  await until("the new doc's draft", async () => (await read()) === typedNew);
  await page.click("#av-doc-save");
  await page.waitForSelector("#av-doc-body-input", { state: "detached" });
  await until("the device to forget the saved draft", async () => !(await keys()).includes("-n"));
  check(true, "Save clears the draft: the device forgets a new doc's once it is saved");
  check(owner.errors.length === 0, `no page errors for the drafts (${owner.errors.join(" | ")})`);
  await owner.ctx.close();
}

(async () => {
  await serverUp();
  makeScratch();
  const browser = await launch();
  try {
    await run(browser, 1280);
    await run(browser, 390);
    await filters(browser, 1280);
    await filters(browser, 390);
    await moves(browser, 1280);
    await moves(browser, 390);
    await live(browser, 1280);
    await live(browser, 390);
    await pins(browser, 1280);
    await pins(browser, 390);
    await late(browser);
    await guards(browser);
    await drops(browser);
    await skills(browser);
    await fields(browser);
    await drafts(browser);
    console.log(`test-docs passed; screenshots in ${shots}`);
  } finally {
    await browser.close();
    if (scratch.ready) dropScratch();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
