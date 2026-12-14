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
// At 1280 and 390, dark. It throws on the first thing that is wrong.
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
const { BASE: base, launch, serverUp, stableBox, stableProp } = require("../lib/browser");
const { frameHolds } = require("../lib/frame");
const { execFileSync } = require("child_process");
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

async function browserFor(browser, width, email) {
  const ctx = await browser.newContext({ viewport: { width, height: width < 600 ? 844 : 800 }, colorScheme: "dark", hasTouch: width < 600 });
  const page = await ctx.newPage();
  const errors = [];
  let echarts = 0;
  page.on("pageerror", (e) => errors.push(e.message));
  page.on("request", (r) => r.url().includes("/vendor/echarts") && (echarts += 1));
  await page.goto(`${base}/dev/login-as/${encodeURIComponent(email)}?to=/`);
  await page.waitForSelector(".av-bar, .av-shell");
  const me = await (await page.request.get(`${base}/papi/me`)).json();
  return { ctx, page, errors, csrf: me.csrf, echarts: () => echarts };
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
    return JSON.parse(text);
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
  await owner.page.waitForSelector("#av-docs-q");
  await owner.page.fill("#av-docs-q", "tiles");
  await owner.page.waitForSelector(`#av-doc-row-${slug} .av-doc-row-q`);
  check((await owner.page.locator(`#av-doc-row-${slug} .av-doc-row-q mark`).count()) >= 1, "a search for \"tiles\" finds the question about a tile, marked");
  await shoot(owner.page, `${tag}-05-search`);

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

(async () => {
  await serverUp();
  makeScratch();
  const browser = await launch();
  try {
    await run(browser, 1280);
    await run(browser, 390);
    console.log(`test-docs passed; screenshots in ${shots}`);
  } finally {
    await browser.close();
    if (scratch.ready) dropScratch();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
