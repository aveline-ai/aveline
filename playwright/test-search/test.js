// The Search Desk against the real server (docs/client.md, "The Search
// Desk"): one owner and the deployer's key. The main path (a key, typing,
// the pane following the selection, Enter opening the thread for real at
// its message with the strip, Escape back to exactly where the reader was),
// the keys (`/`, Cmd or Ctrl-K in the composer and the doc editor, the
// arrows, J), what makes it smooth (one search a phrase, rows that never
// blink away, a key that waits for its rows, the address read again on a
// reload), the two doors where the search boxes were, near and exact, an
// agent's search's banner (its door doubled here: the door is another
// pull request's), and a phone's two steps at 390 and 320.
//
//   bin/check --smokes                  # or --browser: the lane, made fresh
//   PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/test-search/test.js
const fs = require("fs");
const path = require("path");
const { BASE: base, launch, serverUp } = require("../lib/browser");

const shots = process.env.SHOTS || path.join(__dirname, "..", "screenshots", "test-search");

function check(ok, what) {
  if (!ok) throw new Error(`FAILED: ${what}`);
  console.log(`  ok  ${what}`);
}

async function until(what, holds, ms = 8000) {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    if (await holds()) return;
    await new Promise((r) => setTimeout(r, 40));
  }
  throw new Error(`FAILED: waited for ${what}`);
}

async function shoot(page, name) {
  fs.mkdirSync(shots, { recursive: true });
  await page.screenshot({ path: path.join(shots, `${name}.png`) });
}

async function signIn(browser, email, viewport) {
  const ctx = await browser.newContext({ viewport, colorScheme: "dark", hasTouch: viewport.width < 600 });
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  await page.goto(`${base}/dev/login-as/${encodeURIComponent(email)}?to=/`);
  await page.waitForSelector("#home, #av-inbox");
  const me = await (await page.request.get(`${base}/papi/me`)).json();
  return { ctx, page, errors, csrf: me.csrf };
}

// What the Desk shows, read off the page.
const desk = (page) =>
  page.evaluate(() => ({
    on: !!document.getElementById("av-desk"),
    q: document.getElementById("av-desk-q")?.value,
    rows: [...document.querySelectorAll(".av-desk-hit")].map((r) => r.id),
    selected: document.querySelector(".av-desk-hit.is-sel")?.id || null,
    active: document.getElementById("av-desk-q")?.getAttribute("aria-activedescendant") || null,
    title: document.getElementById("av-desk-title")?.innerText || null,
    place: document.getElementById("av-desk-place")?.innerText.replace(/\s+/g, " ").trim() || null,
    found: document.querySelector("#av-desk-pane .av-msg.is-found")?.id || null,
    busy: document.getElementById("av-desk-list")?.getAttribute("aria-busy"),
    focus: document.activeElement?.id,
  }));

// Whether the message found is in its pane's view, and how many words are marked.
const inView = (page, root) =>
  page.evaluate((root) => {
    const pane = document.getElementById(root);
    const el = pane?.querySelector(".av-msg.is-found");
    if (!pane || !el) return { seen: false, marks: 0 };
    const p = pane.getBoundingClientRect();
    const r = el.getBoundingClientRect();
    return { seen: r.top >= p.top - 1 && r.bottom <= p.bottom + 1, marks: (window.CSS && CSS.highlights && CSS.highlights.get("av-found")?.size) || 0 };
  }, root);

async function main() {
  await serverUp();
  const browser = await launch();
  const id = Date.now().toString(36).slice(-5);
  try {
    const owner = await signIn(browser, `sea-${id}@example.com`, { width: 1280, height: 800 });
    const page = owner.page;
    const post = async (p, data) => {
      const r = await page.request.post(base + p, { headers: { "x-csrf-token": owner.csrf }, data });
      if (!r.ok()) throw new Error(`FAILED: ${p}: ${r.status()} ${await r.text()}`);
      return r.json();
    };
    const w = (await post("/papi/workspaces", { name: "Quay", slug: `quay-${id}` })).workspace;
    const W = `/papi/workspaces/${w.slug}`;
    const { key } = await post(`${W}/agents/deployer`, {});
    const agent = async (p, body) => {
      const r = await fetch(`${base}/api/workspaces/${w.slug}/agent${p}`, { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify(body) });
      if (!r.ok) throw new Error(`FAILED: agent ${p}: ${r.status} ${await r.text()}`);
      return r.json();
    };
    const thread = async (title, text) => (await agent("/messages", { title, text })).thread.id;
    const say = async (t, text) => (await agent("/messages", { thread_id: t, text })).message.id;
    const person = async (t, text) => (await post(`${W}/threads/${t}/messages`, { text })).message.id;

    // A doc, three threads about a crop, one that is not, and a long one
    // whose only walrus is seventy messages back.
    const doc = (await agent("/docs", { title: "Pictures: upload and crop", body: "## Uploading\n\nAny picture up to 6 MB.\n\n## The crop\n\nEvery picture is cropped to a square. Drag the crop box to move it.\n", why: "For the team.", questions: ["How do I crop a picture?"] })).doc.slug;
    const long = await thread("long-thread-of-notes", "Note 0: nothing here.");
    let walrus = 0;
    for (let i = 1; i <= 72; i++) {
      const m = await say(long, i === 2 ? "A walrus sat on the quay all morning." : `Note ${i}: the tide table for day ${i}.`);
      if (i === 2) walrus = m;
    }
    const profile = await thread("profile-pictures", "Profile pictures are in.");
    await person(profile, "Can I crop mine? It cuts my head off.");
    const drafts = await thread("composer-drafts", "Keep what was typed in a thread.");
    const logo = await thread("workspace-logo-crop", "The logo is cropped to a square before it is saved.");
    await person(logo, "On my phone it gets squashed.");
    const m2 = await say(logo, "There is a crop step now. Drag the crop box with one finger.");
    await person(logo, "The corners of the crop box are too small.");
    for (let i = 0; i < 14; i++) await say(logo, `Still on it, pass ${i}: nothing new to say yet about the picture.`);
    await say(logo, "Made the handles bigger. The crop keeps its place.");

    // ---- From a thread, with words in its composer and its place kept.
    await page.goto(`${base}/w/${w.slug}/t/${logo}`);
    await page.waitForSelector("#av-log .av-msg");
    await page.fill("#av-input", "half a thought");
    await page.waitForTimeout(600);
    await page.evaluate(() => {
      const log = document.getElementById("av-log");
      log.scrollTop = Math.max(0, log.scrollHeight - log.clientHeight - 260);
    });
    await page.waitForTimeout(200);
    const before = await page.evaluate(() => ({ top: document.getElementById("av-log").scrollTop, url: location.pathname }));
    check(before.top > 0, `the thread is scrolled up from its end (${before.top})`);
    check((await page.locator("#av-threads-q").count()) === 0 && (await page.locator("#av-threads-search").count()) === 1, "the thread list has no search box: a way to the Desk in its place");

    // `/` with nothing being typed: the Desk, the cursor in its box.
    await page.locator("#av-log").click({ position: { x: 5, y: 5 } });
    await page.keyboard.press("/");
    await page.waitForSelector("#av-desk");
    await until("the box focused", async () => (await desk(page)).focus === "av-desk-q");
    check(new URL(page.url()).pathname === `/w/${w.slug}/search`, "`/` opens the Desk at its own address, the cursor in the box");
    const px = await page.evaluate(() => parseFloat(getComputedStyle(document.getElementById("av-desk-q")).fontSize));
    check(px >= 16, `the box is 16px or more, so a phone does not zoom on focus (${px})`);
    check(await page.evaluate(() => getComputedStyle(document.querySelector("#workspace > .av-pane")).visibility === "hidden"), "the page under it is out of sight and out of reach");
    await shoot(page, "01-empty");

    // Typed a key at a time: one search, the rows, the pane.
    const asked = [];
    const heard = (r) => /\/search\?/.test(r.url()) && /\/papi\//.test(r.url()) && asked.push(r.url());
    page.on("request", heard);
    await page.keyboard.type("crop", { delay: 25 });
    await page.waitForSelector(".av-desk-hit");
    await until("the pane on the match", async () => (await desk(page)).found !== null);
    check(asked.length === 1 && /[?&]q=crop(&|$)/.test(asked[0]), `a word typed is one search, once the typing rests (${asked.length}: ${asked.map((u) => u.split("?")[1]).join(" | ")})`);
    let d = await desk(page);
    check(d.rows.length === 3 && d.rows[0] === `av-desk-r-t${logo}` && d.rows.includes(`av-desk-r-d-${doc}`) && d.rows.includes(`av-desk-r-t${profile}`), `docs and threads in one list, the title's match first (${d.rows.join(" ")})`);
    check(d.selected === d.rows[0] && d.active === d.rows[0] && d.title === "workspace-logo-crop", "the first result is selected, and the pane is its thread");
    let seen = await inView(page, "av-desk-pane");
    check(seen.seen && seen.marks > 0, `the pane is at the message that matched, ringed, the words marked (${seen.marks} marks)`);
    check(/[?&]q=crop&thread=\d+&m=\d+$/.test(page.url()), `the address says the search and what is selected (${page.url().split("?")[1]})`);
    await shoot(page, "02-results");

    // No flicker: the rows never go away while more is typed.
    await page.evaluate(() => {
      window.fewest = document.querySelectorAll(".av-desk-hit").length;
      window.paneGone = 0;
      new MutationObserver(() => {
        window.fewest = Math.min(window.fewest, document.querySelectorAll(".av-desk-hit").length);
        if (!document.querySelector("#av-desk-pane .av-msg")) window.paneGone += 1;
      }).observe(document.getElementById("av-desk"), { childList: true, subtree: true });
    });
    asked.length = 0;
    await page.keyboard.type(" box", { delay: 25 });
    await until("the next search's rows", async () => asked.length === 1 && (await desk(page)).busy === "false");
    const kept = await page.evaluate(() => ({ fewest: window.fewest, paneGone: window.paneGone }));
    d = await desk(page);
    check(kept.fewest >= 1 && kept.paneGone === 0, `while it was typed the rows stayed and the pane never emptied (fewest ${kept.fewest})`);
    check(d.selected === `av-desk-r-t${logo}` && d.title === "workspace-logo-crop", "the selection survives the new results: its row is still there");

    // The keys: down and up through the results, the pane following.
    await page.fill("#av-desk-q", "crop");
    await until("crop's rows again", async () => (await desk(page)).rows.length === 3 && (await desk(page)).busy === "false");
    await page.keyboard.press("ArrowDown");
    await until("the second result's pane", async () => {
      const now = await desk(page);
      return now.selected === now.rows[1] && now.title !== null && now.title !== "workspace-logo-crop";
    });
    d = await desk(page);
    check(d.focus === "av-desk-q", `down moves the selection and the pane follows; the cursor stays in the box (${d.title})`);
    await page.keyboard.press("ArrowUp");
    await until("the first again", async () => (await desk(page)).title === "workspace-logo-crop" && (await desk(page)).place !== null);
    d = await desk(page);
    check(/^\d of 4$/.test(d.place), `the thread's matches are counted (${d.place})`);
    const first = d.found;
    const at = Number(d.place[0]);
    await page.keyboard.press("ArrowRight");
    await until("the next match", async () => (await desk(page)).place === `${at + 1} of 4`);
    d = await desk(page);
    seen = await inView(page, "av-desk-pane");
    check(d.found !== first && seen.seen && d.q === "crop", `right steps to the thread's next match, ringed and in view (${d.place})`);
    await page.keyboard.press("ArrowLeft");
    await until("the match before", async () => (await desk(page)).place === `${at} of 4` && (await desk(page)).found === first);
    // In the box, once typing again, the arrows are the caret's.
    await page.keyboard.type("s");
    await page.keyboard.press("Backspace");
    await page.keyboard.press("ArrowLeft");
    await page.keyboard.type("x");
    check((await desk(page)).q === "croxp", "typing takes left and right back: they move the caret in the box");
    await page.fill("#av-desk-q", "crop");
    await until("crop's rows", async () => (await desk(page)).busy === "false");

    // Fast keys never land on a stale row: with the answer held back, keys
    // pressed at once wait, and run on the rows that arrive.
    let release;
    const held = new Promise((r) => (release = r));
    await page.route(/\/papi\/workspaces\/[^/]+\/search\?.*q=crop%20box/, async (route) => {
      await held;
      await route.continue();
    });
    await page.keyboard.type(" box", { delay: 20 });
    await page.keyboard.press("ArrowDown");
    await page.waitForTimeout(500);
    d = await desk(page);
    check(d.selected === `av-desk-r-t${logo}` && d.busy === "true", "a key pressed while the answer is on its way moves nothing on the rows of the search before");
    release();
    await until("the key run on the new rows", async () => {
      const now = await desk(page);
      return now.busy === "false" && now.rows.length >= 2 && now.selected === now.rows[1];
    });
    check(true, "the rows arrive, and the key that waited lands on their second row");
    await page.unroute(/\/papi\/workspaces\/[^/]+\/search\?.*q=crop%20box/);

    // The address is the state: a reload reads the same Desk.
    await page.fill("#av-desk-q", "crop");
    await until("crop's rows", async () => (await desk(page)).rows.length === 3 && (await desk(page)).busy === "false");
    await page.keyboard.press("ArrowUp");
    await page.keyboard.press("ArrowUp");
    await until("the first result, its matches known", async () => (await desk(page)).selected === `av-desk-r-t${logo}` && (await desk(page)).place !== null && (await desk(page)).found !== null);
    const from = (await desk(page)).found;
    await page.keyboard.press("ArrowRight");
    await until("the match after", async () => (await desk(page)).found !== from && (await desk(page)).found !== null);
    const said = page.url();
    const was = await desk(page);
    await page.reload();
    await page.waitForSelector(".av-desk-hit.is-sel");
    await until("the pane again", async () => (await desk(page)).found === was.found);
    d = await desk(page);
    check(page.url() === said && d.q === "crop" && d.selected === was.selected && d.found === was.found, "after a reload: the same words, the same result selected, the same message");

    // Enter: the thread for real, at that message, with the strip.
    await page.focus("#av-desk-q");
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-find");
    await until("the message ringed in the thread", async () => (await inView(page, "av-log")).seen);
    check(new URL(page.url()).pathname === `/w/${w.slug}/t/${logo}`, "Enter opens the thread for real");
    const strip = (await page.locator("#av-find").innerText()).replace(/\s+/g, " ");
    check(/crop/.test(strip) && /\d of 4 in this thread/.test(strip) && /Result 1 of 3/.test(strip), `its strip: the words, where the message is, which result (${strip})`);
    check((await inView(page, "av-log")).marks > 0, "the words are marked in the thread");
    await shoot(page, "03-thread");
    const placed = await page.locator("#av-find-place").innerText();
    await page.click("#av-find-prev");
    await until("the match before", async () => (await page.locator("#av-find-place").innerText()) !== placed);
    check((await inView(page, "av-log")).seen, "the strip's arrows step through the thread's matches, each brought into view");
    // J: the next result.
    await page.locator("#av-log").click({ position: { x: 5, y: 5 } });
    await page.keyboard.press("j");
    await until("the next result", async () => new URL(page.url()).pathname !== `/w/${w.slug}/t/${logo}`);
    check(/\/docs\/|\/t\/\d+$/.test(new URL(page.url()).pathname), `J goes to the next result (${new URL(page.url()).pathname})`);

    // Back to where the reader was: exactly.
    await page.goBack();
    await page.waitForSelector("#av-log .av-msg");
    check(new URL(page.url()).pathname === `/w/${w.slug}/t/${logo}`, "Back from the next result is the thread again");
    await page.fill("#av-input", "half a thought");
    // Once the thread has landed (it goes to its newest), up from its end.
    await page.waitForTimeout(600);
    await page.evaluate((top) => (document.getElementById("av-log").scrollTop = top), before.top);
    // lint-ok: an absence: nothing takes the pane back to its newest once it has landed.
    await page.waitForTimeout(200);
    check((await page.evaluate(() => document.getElementById("av-log").scrollTop)) === before.top, "the thread is scrolled up again");
    await page.focus("#av-input");
    await page.keyboard.press("ControlOrMeta+k");
    await page.waitForSelector("#av-desk");
    await until("the cursor in the box", async () => (await desk(page)).focus === "av-desk-q");
    d = await desk(page);
    check(d.q === "crop" && d.rows.length === 3, "Cmd or Ctrl-K in the composer opens the Desk; the last search is still there");
    check((await page.inputValue("#av-input")) === "half a thought", "and nothing was typed into the composer");
    const entries = await page.evaluate(() => history.length);
    await page.keyboard.type("logo");
    await until("typing replaces the last search", async () => (await desk(page)).q === "logo");
    await until("its rows", async () => (await desk(page)).busy === "false" && /q=logo/.test(page.url()));
    check((await page.evaluate(() => history.length)) === entries, "what is typed and selected rewrites the Desk's one entry: Back does not go through each search");
    await page.keyboard.press("Escape");
    await page.waitForSelector("#av-desk", { state: "detached" });
    const after = await page.evaluate(() => ({ top: document.getElementById("av-log").scrollTop, url: location.pathname, draft: document.getElementById("av-input").value }));
    check(after.url === `/w/${w.slug}/t/${logo}` && after.draft === "half a thought" && Math.abs(after.top - before.top) <= 2, `Escape is back exactly: the thread, its place (${after.top} of ${before.top}), the words in the composer`);
    await page.goForward();
    await page.waitForSelector("#av-desk");
    check((await desk(page)).q === "logo", "Forward is the Desk again, as it was left");
    await page.goBack();
    await page.waitForSelector("#av-desk", { state: "detached" });

    // A message far back: the thread reads earlier pages until it has it.
    await page.keyboard.press("ControlOrMeta+k");
    await page.waitForSelector("#av-desk");
    await until("the cursor in the box", async () => (await desk(page)).focus === "av-desk-q");
    await page.keyboard.type("walrus");
    await until("the long thread found", async () => (await desk(page)).selected === `av-desk-r-t${long}`);
    await until("the pane around a message seventy back", async () => (await desk(page)).found === `av-m-${walrus}`);
    check((await inView(page, "av-desk-pane")).seen, "the pane reads the thread around the match, however far back");
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-find");
    await until("the thread read back to it", async () => (await inView(page, "av-log")).seen, 15000);
    check(true, "opened for real, the thread reads its earlier pages until the message is there, and shows it");

    // Near, and exactly.
    await page.keyboard.press("ControlOrMeta+k");
    await page.waitForSelector("#av-desk");
    await until("the cursor in the box", async () => (await desk(page)).focus === "av-desk-q");
    await page.keyboard.type("walruss");
    await page.waitForSelector("#av-desk-near");
    const near = (await page.locator("#av-desk-near").innerText()).replace(/\s+/g, " ");
    check(/Showing results for walrus\. Search for walruss instead/.test(near), `a word nothing has: what it was read as is said, with the way to the words as typed (${near})`);
    check((await desk(page)).rows.includes(`av-desk-r-t${long}`), "and its results shown");
    await page.click("#av-desk-exact");
    await page.waitForSelector("#av-desk-none");
    check(/[?&]exact=1/.test(page.url()) && /Nothing has “walruss”/.test(await page.locator("#av-desk-none").innerText()), "searched exactly as typed: nothing, said plainly, and the address says exact");
    await shoot(page, "04-none");

    // Any word.
    await page.fill("#av-desk-q", "crop zeppelin");
    await page.waitForSelector("#av-desk-any");
    check(/Nothing has both words/.test(await page.locator("#av-desk-any").innerText()), "no result with both words: said, and those with one shown");

    // One word mistyped beside one that finds something: the words as
    // typed stand, and the other reading is one press away.
    await page.fill("#av-desk-q", "tide walrsu");
    await page.waitForSelector("#av-desk-suggest");
    check((await desk(page)).rows.join() === `av-desk-r-t${long}` && (await page.locator("#av-desk-near").count()) === 0, "one word mistyped: what the other finds is shown, not another reading");
    await page.click("#av-desk-suggest");
    await until("the other reading searched", async () => (await desk(page)).q === "tide walrus" && (await page.locator("#av-desk-suggest").count()) === 0);
    check(true, "Did you mean: pressed, it is the search");

    // Not reached: the last rows stay, dimmed, with Try again.
    await page.route(/\/papi\/workspaces\/[^/]+\/search\?/, (route) => route.abort());
    await page.fill("#av-desk-q", "crop");
    await page.waitForSelector("#av-desk-failed");
    check((await desk(page)).rows.length > 0 && (await page.locator("#av-desk-list.is-old").count()) === 1, "the search not reached: the last rows kept, dimmed, and it says so");
    await page.unroute(/\/papi\/workspaces\/[^/]+\/search\?/);
    await page.click("#av-desk-again");
    await page.waitForSelector("#av-desk-failed", { state: "detached" });
    await until("the rows", async () => (await desk(page)).rows.length === 3);
    check(true, "Try again asks again, and the rows are the search's");

    // The kinds, and the two doors.
    await page.click("#av-desk-in-docs");
    await until("docs alone", async () => (await desk(page)).rows.length === 1 && (await desk(page)).rows[0] === `av-desk-r-d-${doc}`);
    await until("the doc in the pane", async () => (await desk(page)).title === "Pictures: upload and crop");
    check(/[?&]in=docs/.test(page.url()) && (await page.locator("#av-desk-pane mark, #av-desk-pane").count()) >= 1, "Docs: the docs alone, the doc read in the pane");
    await page.focus("#av-desk-q");
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-doc-by");
    check(new URL(page.url()).pathname === `/w/${w.slug}/docs/${doc}`, "Enter on a doc opens the doc");
    await page.goto(`${base}/w/${w.slug}/docs`);
    await page.waitForSelector("#av-docs-search");
    check((await page.locator("#av-docs-q").count()) === 0, "Docs has no search box: a way to the Desk in its place; the tag filter stays");
    check((await page.locator("#av-filter").count()) === 1, "the tag filter is still there");
    await page.click("#av-docs-search");
    await page.waitForSelector("#av-desk");
    check((await page.getAttribute("#av-desk-in-docs", "aria-pressed")) === "true" && (await desk(page)).focus === "av-desk-q", "it opens the Desk set to docs, the cursor in the box");
    await page.keyboard.type("crop");
    await until("the docs with it", async () => (await desk(page)).rows.join() === `av-desk-r-d-${doc}`);
    await page.click("#av-desk-in-all");
    await until("everything", async () => (await desk(page)).rows.length === 3);
    check(true, "All is one step from there");
    await page.keyboard.press("Escape");
    await page.waitForSelector("#av-docs-search");
    check(new URL(page.url()).pathname === `/w/${w.slug}/docs`, "Escape is back on Docs");
    await page.goto(`${base}/w/${w.slug}`);
    await page.waitForSelector("#av-threads-search");
    await page.click("#av-threads-search");
    await page.waitForSelector("#av-desk");
    check((await page.getAttribute("#av-desk-in-threads", "aria-pressed")) === "true", "the thread list's opens it set to threads and their messages");
    check((await page.locator("#av-threads-view").count()) === 1, "the list's views menu is still there");

    // Cmd or Ctrl-K in the doc editor: the Desk, and the words stay.
    await page.goto(`${base}/w/${w.slug}/docs/${doc}/edit`);
    await page.waitForSelector(".av-doc-text");
    await page.locator(".av-doc-text").first().focus();
    await page.keyboard.type("An edit not saved. ");
    const text = await page.locator(".av-doc-text").first().inputValue();
    await page.keyboard.press("ControlOrMeta+k");
    await page.waitForSelector("#av-desk");
    await until("the cursor in the box", async () => (await desk(page)).focus === "av-desk-q");
    await page.keyboard.press("Escape");
    await page.waitForSelector("#av-desk", { state: "detached" });
    check((await page.locator(".av-doc-text").first().inputValue()) === text, "in the doc editor too, and back, the edit is as it was left");
    // `/` typed into a field is a slash.
    await page.locator(".av-doc-text").first().focus();
    await page.keyboard.press("/");
    check((await page.locator("#av-desk").count()) === 0 && (await page.locator(".av-doc-text").first().inputValue()).includes("/"), "`/` in a field is a slash, not the Desk");

    // An agent's search: the banner is what its door says. The door is
    // another pull request's (docs/client.md, "An agent's searches"), so
    // it is doubled here; an id it does not know shows the plain search.
    await page.route(/\/papi\/workspaces\/[^/]+\/agent-searches\/41$/, (route) =>
      route.fulfill({ contentType: "application/json", body: JSON.stringify({ ok: true, search: { id: 41, thread_id: logo, after_id: m2, q: "crop", in: "threads", found: 5, by: { kind: "deployer", name: "deployer", agent_key_id: "k", for: null }, at_ms: Date.now() - 3600000 } }) })
    );
    await page.route(/\/papi\/workspaces\/[^/]+\/agent-searches\/42$/, (route) => route.fulfill({ status: 404, contentType: "application/json", body: JSON.stringify({ ok: false, error: { code: "not_found", message: "Not found." } }) }));
    await page.goto(`${base}/w/${w.slug}/search?q=crop&in=threads&agent_search=41`);
    await page.waitForSelector("#av-desk-banner");
    await until("its count", async () => /You see 2 as of now/.test(await page.locator("#av-desk-banner").innerText()));
    const banner = (await page.locator("#av-desk-banner").innerText()).replace(/\s+/g, " ");
    check(/The deployer searched this at \d+:\d\d [ap]m, in workspace-logo-crop\. It found 5\. You see 2 as of now\./.test(banner), `an agent's search: whose, when, where, how many then and now (${banner})`);
    check((await page.getAttribute("#av-desk-in-threads", "aria-pressed")) === "true" && (await desk(page)).q === "crop", "the words and the kind are the link's");
    await shoot(page, "05-banner");
    await page.keyboard.press("Escape");
    await page.waitForSelector("#av-log");
    check(new URL(page.url()).pathname === `/w/${w.slug}/t/${logo}`, "opened cold from a link, Escape goes to the search's thread");
    await page.goto(`${base}/w/${w.slug}/search?q=crop&in=threads&agent_search=42`);
    await page.waitForSelector(".av-desk-hit");
    // lint-ok: an absence: the doubled door has answered unknown, and no banner comes.
    await page.waitForTimeout(300);
    check((await page.locator("#av-desk-banner").count()) === 0 && (await desk(page)).rows.length === 2, "an id that names nothing: the plain search, no banner");

    // The top bar's tab.
    await page.click("#nav-inbox");
    await page.waitForSelector("#av-desk", { state: "detached" });
    await page.click("#nav-search");
    await page.waitForSelector("#av-desk");
    check((await desk(page)).q === "crop" && (await page.locator("#nav-search.is-on").count()) === 1, "the Search tab opens it, lit, the last search kept");
    await page.click("#av-desk-clear");
    await until("cleared", async () => (await desk(page)).q === "" && (await desk(page)).rows.length === 0);
    check(new URL(page.url()).search === "" && (await desk(page)).focus === "av-desk-q", "cleared: no words, no rows, the cursor in the box");
    check(owner.errors.length === 0, `no page errors (${owner.errors.join(" | ")})`);
    await owner.ctx.close();

    // ---- A phone: two steps.
    for (const width of [390, 320]) {
      const phone = await signIn(browser, `sea-${id}@example.com`, { width, height: 720 });
      const p = phone.page;
      await p.goto(`${base}/w/${w.slug}`);
      await p.waitForSelector("#slim-search");
      await p.click("#slim-search");
      await p.waitForSelector("#av-desk");
      await p.fill("#av-desk-q", "crop");
      await p.waitForSelector(".av-desk-hit");
      const paneShown = () => p.evaluate(() => getComputedStyle(document.querySelector(".av-desk-pane")).display !== "none");
      const listShown = () => p.evaluate(() => getComputedStyle(document.querySelector(".av-desk-col")).display !== "none");
      check((await listShown()) && !(await paneShown()), `${width}: the magnifier opens the Desk; the results alone`);
      const fits = () => p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth && [...document.querySelectorAll("#av-desk *")].every((e) => e.getBoundingClientRect().right <= window.innerWidth + 1));
      check(await fits(), `${width}: nothing is wider than the screen`);
      check((await p.evaluate(() => parseFloat(getComputedStyle(document.getElementById("av-desk-q")).fontSize))) >= 16 && (await p.evaluate(() => parseFloat(getComputedStyle(document.getElementById("av-desk-state")).fontSize))) >= 16, `${width}: the box and the menus are 16px`);
      await shoot(p, `phone-${width}-01-results`);
      await p.locator(".av-desk-hit").first().click();
      await until("the second step", async () => (await paneShown()) && !(await listShown()));
      await p.waitForSelector("#av-desk-pane .av-msg.is-found");
      const wide = await p.evaluate(() => [...document.querySelectorAll("#av-desk *")].filter((e) => e.getBoundingClientRect().right > window.innerWidth + 1).map((e) => `${e.tagName}.${e.className}#${e.id}`).slice(0, 4).join(" "));
      check(await fits(), `${width}: a result tapped is the second step: what it is, around the match (${wide})`);
      await shoot(p, `phone-${width}-02-pane`);
      await p.click("#av-desk-unread");
      await until("the first step", async () => (await listShown()) && !(await paneShown()));
      check((await p.inputValue("#av-desk-q")) === "crop", `${width}: back is the results, as they were`);
      await p.locator(".av-desk-hit").first().click();
      await until("the second step", paneShown);
      await p.click("#av-desk-open");
      await p.waitForSelector("#av-find");
      check(await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), `${width}: Open thread is the thread, its strip within the screen`);
      await shoot(p, `phone-${width}-03-thread`);
      check(phone.errors.length === 0, `${width}: no page errors (${phone.errors.join(" | ")})`);
      await phone.ctx.close();
    }
    console.log("test-search passed");
  } finally {
    await browser.close();
  }
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
