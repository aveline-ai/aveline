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
    const notes = {};
    for (let i = 1; i <= 72; i++) {
      const m = await say(long, i === 2 ? "A walrus sat on the quay all morning." : `Note ${i}: the tide table for day ${i}.`);
      if (i === 2) walrus = m;
      notes[i] = m;
    }
    const plan = await thread("table-plan", "Who sits where.");
    // A thread deep enough that reading up from its end takes pages.
    const deep = await thread("deep-well", "Fathom 0.");
    let fathom = 0;
    const fathoms = [];
    for (let i = 1; i <= 110; i++) fathoms.push((fathom = await say(deep, `Fathom ${i}: the rope pays out, and the lead goes down past the old marks.`)));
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
    const door = await page.locator("#av-threads-search").evaluate((e) => ({ w: e.getBoundingClientRect().width, words: e.innerText.trim(), tip: e.dataset.tip, head: !!e.closest(".av-col-head") }));
    check(door.w <= 48 && door.words === "" && /\( \/ \)$/.test(door.tip) && door.head, `it is a magnifier in the list's head, nothing that looks typed into, the key in its tip (${door.w}px, "${door.tip}")`);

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
    // The door answers slowly here (a busy server): the word is still one
    // search. The first key's pause writes the address while the rest is
    // typed, and neither its echo nor the rest asks a second time.
    const slow = async (route) => {
      await new Promise((r) => setTimeout(r, Number(process.env.SEARCH_DOOR_MS || 400)));
      await route.continue();
    };
    await page.route(/\/papi\/.*\/search\?/, slow);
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
    await until("the next search's rows", async () => asked.length === 1 && (await desk(page)).busy === "false").catch(async (e) => {
      throw new Error(`${e.message}: asked ${JSON.stringify(asked)}, the Desk ${JSON.stringify(await desk(page))}`);
    });
    const kept = await page.evaluate(() => ({ fewest: window.fewest, paneGone: window.paneGone }));
    d = await desk(page);
    check(kept.fewest >= 1 && kept.paneGone === 0, `while it was typed the rows stayed and the pane never emptied (fewest ${kept.fewest})`);
    check(d.selected === `av-desk-r-t${logo}` && d.title === "workspace-logo-crop", "the selection survives the new results: its row is still there");
    // Still slow. A space after the words is the same search: nothing asked.
    // A chip pressed is one search, and the chip back one more.
    const words = (urls) => urls.map((u) => new URL(u).search.slice(1)).join(" | ");
    asked.length = 0;
    await page.keyboard.type(" ");
    await page.click("#av-desk-in-threads");
    await until("the chip's rows", async () => asked.length >= 1 && (await page.getAttribute("#av-desk-in-threads", "aria-pressed")) === "true" && (await desk(page)).busy === "false");
    check(asked.length === 1 && /[?&]in=threads/.test(asked[0]), `a space after the words asks nothing, and a chip pressed is one search (${asked.length}: ${words(asked)})`);
    asked.length = 0;
    await page.click("#av-desk-in-all");
    await until("every kind's rows again", async () => asked.length >= 1 && (await desk(page)).rows.length === 2 && (await desk(page)).busy === "false");
    check(asked.length === 1, `the chip back is one search (${asked.length}: ${words(asked)})`);
    // A second word typed while the first search is on its way: one more
    // search, and the rows are the last words'.
    asked.length = 0;
    await page.fill("#av-desk-q", "pict");
    await until("the first words asked", async () => asked.length >= 1);
    await page.keyboard.type("ure crop", { delay: 25 });
    await until("the last words' rows", async () => asked.length >= 2 && (await desk(page)).busy === "false" && (await desk(page)).rows.length > 0);
    check(asked.length === 2 && /[?&]q=pict(&|$)/.test(asked[0]) && /[?&]q=picture%20crop(&|$)/.test(asked[1]), `more typed while a search is on its way is one more search (${asked.length}: ${words(asked)})`);
    check((await desk(page)).rows.includes(`av-desk-r-d-${doc}`), "and the rows are the last words', the first answer come and gone");
    await page.unroute(/\/papi\/.*\/search\?/, slow);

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
    // Stepping, then Home: right is the caret's again, not a step.
    await page.fill("#av-desk-q", "crop");
    await until("crop's rows", async () => (await desk(page)).busy === "false" && (await desk(page)).place !== null);
    await page.keyboard.press("End");
    await page.keyboard.press("ArrowRight");
    // (At the thread's last match the step goes nowhere: it is a step all the same.)
    await page.waitForTimeout(80);
    const stepped = (await desk(page)).place;
    await page.keyboard.press("Home");
    // A person's pace: the next key comes a frame or more after.
    await page.waitForTimeout(80);
    await page.keyboard.press("ArrowRight");
    await page.keyboard.type("x");
    // lint-ok: an absence: the right arrow after Home steps through no match.
    await page.waitForTimeout(200);
    check((await desk(page)).q === "cxrop", `after Home, right moves the caret: it does not step (${(await desk(page)).q}; was at ${stepped})`);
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

    // Arrowing at a person's pace onto a long thread: the message found is
    // in the pane's view every time, not left off the screen.
    await page.fill("#av-desk-q", "table");
    await until("table's rows", async () => (await desk(page)).rows.join(" ") === `av-desk-r-t${plan} av-desk-r-t${long}` && (await desk(page)).busy === "false");
    for (let i = 0; i < 4; i++) {
      await page.keyboard.press("ArrowDown");
      await until(`the long thread's match in view (${i})`, async () => (await desk(page)).selected === `av-desk-r-t${long}` && (await desk(page)).found !== null && (await inView(page, "av-desk-pane")).seen);
      // lint-ok: an absence: nothing takes the message out of view once it has been brought there.
      await page.waitForTimeout(350);
      check((await inView(page, "av-desk-pane")).seen, `down onto a long thread, pass ${i + 1}: the ringed message is in view, and stays`);
      if (i < 3) {
        await page.keyboard.press("ArrowUp");
        await until("the first row again", async () => (await desk(page)).selected === `av-desk-r-t${plan}`);
        await page.waitForTimeout(250);
      }
    }

    // New words with the same thread selected: the ring, the place and the
    // address are the new words' message, and Enter opens the thread there.
    const old = (await desk(page)).found;
    await page.keyboard.type(" 50", { delay: 25 });
    await until("the message for the new words", async () => (await desk(page)).found === `av-m-${notes[50]}` && (await desk(page)).place === "1 of 1");
    d = await desk(page);
    await until("the new words' message in view", async () => (await inView(page, "av-desk-pane")).seen && new RegExp(`[?&]m=${notes[50]}(&|$)`).test(page.url()));
    // lint-ok: an absence: nothing takes the message out of view once it is there.
    await page.waitForTimeout(300);
    check(old !== d.found && d.selected === `av-desk-r-t${long}` && new RegExp(`[?&]m=${notes[50]}(&|$)`).test(page.url()) && (await inView(page, "av-desk-pane")).seen, `the words changed under the same thread: the ring moved to their message, counted, in the address (${d.place})`);
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-find");
    await until("the thread at that message", async () => (await page.locator(`#av-log #av-m-${notes[50]}.is-found`).count()) === 1 && (await inView(page, "av-log")).seen, 15000);
    check(true, "and Enter opens the thread at that message, not the one the old words found");
    await page.goBack();
    await page.waitForSelector("#av-desk");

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
    // (The thread's matches are their own answer: waited for.)
    await until("the thread's matches counted", async () => /\d of 4 in this thread/.test(await page.locator("#av-find").innerText()));
    const strip = (await page.locator("#av-find").innerText()).replace(/\s+/g, " ");
    check(/crop/.test(strip) && /\d of 4 in this thread/.test(strip) && /Result 1 of 3/.test(strip), `its strip: the words, where the message is, which result (${strip})`);
    check((await inView(page, "av-log")).marks > 0, "the words are marked in the thread");
    await shoot(page, "03-thread");
    const placed = await page.locator("#av-find-place").innerText();
    await page.click("#av-find-prev");
    await until("the match before", async () => (await page.locator("#av-find-place").innerText()) !== placed);
    check((await inView(page, "av-log")).seen, "the strip's arrows step through the thread's matches, each brought into view");
    // The strip is the address's: a reload has it, at the same match.
    const stripAt = await page.locator("#av-find-place").innerText();
    const foundAt = await page.evaluate(() => document.querySelector("#av-log .av-msg.is-found")?.id);
    check(/[?&]found=/.test(page.url()), `the thread's address carries the search (${new URL(page.url()).search.slice(0, 60)})`);
    await page.reload();
    await page.waitForSelector("#av-find");
    await until("the strip as it was", async () => (await page.locator("#av-find-place").count()) === 1 && (await page.locator("#av-find-place").innerText()) === stripAt && /Result 1 of 3/.test(await page.locator("#av-find").innerText()));
    await until("the same message ringed, in view", async () => (await page.evaluate(() => document.querySelector("#av-log .av-msg.is-found")?.id)) === foundAt && (await inView(page, "av-log")).seen);
    check((await inView(page, "av-log")).marks > 0, `after a reload the strip is still there: the words, ${stripAt.replace(/\s+/g, " ")}, the result, the marks`);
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
    // Once the thread has landed (its address carries the search, so it
    // comes to its match again, the strip over it), up from there.
    await page.waitForSelector("#av-find-place");
    await until("the thread at its match", async () => (await inView(page, "av-log")).seen);
    let landed = [-1, -2];
    await until("the thread at rest", async () => {
      landed = [landed[1], await page.evaluate(() => document.getElementById("av-log").scrollTop)];
      await new Promise((r) => setTimeout(r, 200));
      return landed[0] === landed[1];
    });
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
    // (The page was read again above, so the Desk begins empty: the last
    // search of a visit is kept by the Search tab's check below.)
    check(d.q === "" && d.rows.length === 0, "Cmd or Ctrl-K in the composer opens the Desk");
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
    await until("the focus back in the composer", () => page.evaluate(() => document.activeElement?.id === "av-input"));
    check(true, "and the cursor is back in the composer, where it was");
    await page.goForward();
    await page.waitForSelector("#av-desk");
    check((await desk(page)).q === "logo", "Forward is the Desk again, as it was left");
    await page.goBack();
    await page.waitForSelector("#av-desk", { state: "detached" });

    // A message far back: the thread reads earlier pages until it has it.
    // The words are typed in the same instant as the key, before the box
    // has the focus: none is lost, none lands in the composer.
    await page.focus("#av-input");
    await page.keyboard.press("ControlOrMeta+k");
    await page.keyboard.type("walrus");
    await page.waitForSelector("#av-desk");
    await until("the words typed with the key", async () => (await desk(page)).q === "walrus" && (await desk(page)).focus === "av-desk-q");
    check((await page.inputValue("#av-input")) === "half a thought", "typed in the same instant as Cmd or Ctrl-K: every letter is in the box, none in the composer");
    await until("the long thread found", async () => (await desk(page)).selected === `av-desk-r-t${long}`);
    await until("the pane around a message seventy back", async () => (await desk(page)).found === `av-m-${walrus}`);
    check((await inView(page, "av-desk-pane")).seen, "the pane reads the thread around the match, however far back");

    // The pane pages: its end reads the messages after, and the keys
    // scroll it while the cursor stays in the box.
    const drawn = () => page.evaluate(() => document.querySelectorAll("#av-desk-pane [data-msg-id]").length);
    const top = () => page.evaluate(() => document.getElementById("av-desk-pane").scrollTop);
    // The pane has come to rest on the message (it is brought there a few
    // frames after it is drawn) before it is scrolled by hand.
    let rest = [-1, -2];
    await until("the pane at rest", async () => {
      rest = [rest[1], await top()];
      await new Promise((r) => setTimeout(r, 150));
      return rest[0] === rest[1];
    });
    await page.waitForTimeout(300);
    const had = await drawn();
    await page.evaluate(() => {
      const el = document.getElementById("av-desk-pane");
      el.scrollTop = el.scrollHeight;
    });
    await until("the page after", async () => (await drawn()) > had);
    check(true, `scrolled to its end, the pane reads on (${had} messages, then ${await drawn()})`);
    await page.focus("#av-desk-q");
    const from0 = await top();
    await page.keyboard.press("PageUp");
    await until(`the pane scrolled up (from ${from0})`, async () => (await top()) < from0).catch(async (e) => {
      throw new Error(`${e.message}; now ${await top()}, ${await drawn()} drawn, ${JSON.stringify(await desk(page))}`);
    });
    const from1 = await top();
    await page.keyboard.press("PageDown");
    await until("the pane scrolled down", async () => (await top()) > from1);
    check((await desk(page)).focus === "av-desk-q" && (await desk(page)).q === "walrus", "PageUp and PageDown scroll the pane; the cursor stays in the box");
    await page.evaluate((id) => document.querySelector(`#av-desk-pane [data-msg-id="${id}"]`).scrollIntoView({ block: "center" }), walrus);

    // Paging up never flashes: while the page above is read and drawn, what
    // is on screen stays where it is in every frame painted.
    await page.goto(`${base}/w/${w.slug}/search?q=fathom&thread=${deep}&m=${fathom}`);
    await page.waitForSelector(`#av-desk-pane #av-m-${fathom}.is-found`);
    let still = [-1, -2];
    await until("the pane at rest", async () => {
      still = [still[1], await top()];
      await new Promise((r) => setTimeout(r, 150));
      return still[0] === still[1];
    });
    await page.waitForTimeout(300);
    const before0 = await drawn();
    const frames = await page.evaluate(
      () =>
        new Promise((done) => {
          const pane = document.getElementById("av-desk-pane");
          const had = pane.querySelectorAll("[data-msg-id]").length;
          // Near its top: the page before is asked for.
          pane.scrollTop = 300;
          // A message in the middle of what is on screen, by its id (the
          // page may draw it again in another element).
          const box = pane.getBoundingClientRect();
          const mid = [...pane.querySelectorAll("[data-msg-id]")].find((m) => m.getBoundingClientRect().top > box.top + box.height / 3).dataset.msgId;
          const at = () => Math.round(pane.querySelector(`[data-msg-id="${mid}"]`).getBoundingClientRect().top - pane.getBoundingClientRect().top);
          const seen = [];
          let after = -1;
          const tick = () => {
            seen.push(at());
            const grew = pane.querySelectorAll("[data-msg-id]").length > had;
            if (grew && after < 0) after = 0;
            if (after >= 0 && ++after > 12) return done({ seen, grew: true });
            if (seen.length > 600) return done({ seen, grew });
            requestAnimationFrame(tick);
          };
          requestAnimationFrame(tick);
        }),
    );
    const moved = Math.max(...frames.seen) - Math.min(...frames.seen);
    check(before0 < 111 && frames.grew && (await drawn()) > before0 && moved <= 2, `the page above is drawn with no frame out of place: the message on screen moved ${moved}px over ${frames.seen.length} frames (${before0} messages, then ${await drawn()})`);

    // A thread opened at an old match is not read: what is unread in it
    // stays so, counted under the pane, until its end is reached.
    const unreadOf = async (id) => (await (await page.request.get(`${base}${W}/threads/${id}`)).json()).thread.unread;
    const unread0 = await unreadOf(deep);
    await page.goto(`${base}/w/${w.slug}/t/${deep}?found=${encodeURIComponent(`q=fathom&thread=${deep}&m=${fathoms[2]}`)}`);
    await page.waitForSelector(`#av-log #av-m-${fathoms[2]}.is-found`, { timeout: 20000 });
    await until("the old match in view", async () => (await inView(page, "av-log")).seen, 15000);
    await page.waitForSelector(".av-jump.is-on");
    // lint-ok: an absence: nothing reads the thread while its reader is at the old match.
    await page.waitForTimeout(800);
    const under = (await page.locator(".av-jump").innerText()).replace(/\s+/g, " ").trim();
    check(unread0 > 3 && (await unreadOf(deep)) === unread0 && under.includes(`${unread0} new messages`), `a thread opened at an old match is not read: ${unread0} unread before, ${await unreadOf(deep)} after, and under the pane "${under}"`);
    await page.evaluate(() => {
      const log = document.getElementById("av-log");
      log.scrollTop = log.scrollHeight;
    });
    await until("read at its end", async () => (await unreadOf(deep)) === 0);
    await until("nothing counted under the pane", async () => (await page.locator(".av-jump.is-on").count()) === 0);
    check(true, "its end reached, it is read");

    // An address with the search and no message, or one that is no match:
    // the nearest match is ringed and counted, and the address says it.
    for (const m of ["", "&m=abc", `&m=${fathom}`]) {
      await page.goto(`${base}/w/${w.slug}/t/${logo}?found=${encodeURIComponent(`q=crop&thread=${logo}${m}`)}`);
      await page.waitForSelector("#av-log .av-msg.is-found");
      await until("the match counted", async () => /\d of 4/.test(await page.locator("#av-find-place").innerText().catch(() => "")));
      await until("the address with the match", async () => /m%3D\d+/.test(page.url()));
      // (Brought a few frames after it is ringed: waited for, not read at once.)
      await until("the match in view", async () => (await inView(page, "av-log")).seen);
      const ringed = await page.locator("#av-log .av-msg.is-found").getAttribute("id");
      check(page.url().includes(`m%3D${ringed.replace("av-m-", "")}`) && (await inView(page, "av-log")).seen, `a found address with ${m ? `"${m.slice(1)}"` : "no message"}: the nearest match ringed, counted (${(await page.locator("#av-find-place").innerText()).replace(/\s+/g, " ").trim()}), in the address`);
    }

    // A doc's strip read again from its address says the words as the
    // search read them, not as they were typed.
    await page.goto(`${base}/w/${w.slug}/docs/${doc}?found=${encodeURIComponent(`q=in:docs crop&doc=${doc}`)}`);
    await page.waitForSelector("#av-find.is-doc");
    await until("the words as the search read them", async () => (await page.locator("#av-find .av-find-words").innerText()).trim() === "crop");
    check(true, "a doc's strip read again from its address says the words as the search read them (crop, not in:docs crop)");

    await page.goto(`${base}/w/${w.slug}/t/${logo}`);
    await page.waitForSelector("#av-log .av-msg");
    await page.fill("#av-input", "half a thought");
    await page.keyboard.press("ControlOrMeta+k");
    await page.waitForSelector("#av-desk");
    await until("the cursor in the box", async () => (await desk(page)).focus === "av-desk-q");
    await page.fill("#av-desk-q", "walrus");
    await until("the pane around the walrus again", async () => (await desk(page)).found === `av-m-${walrus}`);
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
    await until("the cursor back in the box", async () => (await desk(page)).focus === "av-desk-q");
    check(true, "Try again asks again, the rows are the search's, and the cursor is back in the box");

    // Too many searches in a minute: said as that, not as unreachable.
    await page.route(/\/papi\/workspaces\/[^/]+\/search\?/, (route) =>
      route.fulfill({ status: 429, contentType: "application/json", body: JSON.stringify({ ok: false, error: { code: "search_limited", message: "240 searches a minute: wait a moment and search again.", retry_after_s: 5 } }) })
    );
    await page.fill("#av-desk-q", "crop b");
    await page.waitForSelector("#av-desk-limited");
    check((await page.locator("#av-desk-failed").count()) === 0 && /Wait a moment/.test(await page.locator("#av-desk-limited").innerText()), "too many searches in a minute: it says to wait, not that the search could not be reached");
    await page.unroute(/\/papi\/workspaces\/[^/]+\/search\?/);

    // A paste longer than a search may be: cut at 200, and said.
    await page.fill("#av-desk-q", "crop ".repeat(60));
    await page.waitForSelector("#av-desk-cut");
    check((await page.inputValue("#av-desk-q")).length === 200, "a paste over 200 characters is cut there, and says so");

    // What the words say of the kinds presses the chip.
    await page.fill("#av-desk-q", "crop in:docs");
    await until("docs alone, the chip pressed", async () => (await page.getAttribute("#av-desk-in-docs", "aria-pressed")) === "true" && (await desk(page)).rows.join() === `av-desk-r-d-${doc}` && (await desk(page)).busy === "false");
    check((await page.locator("#av-desk-cut").count()) === 0, "`in:docs` typed presses the Docs chip, and finds the docs alone");
    // A tag the workspace does not have: said, not a silent nothing.
    await page.fill("#av-desk-q", "crop tag:nosuchtag");
    await page.waitForSelector("#av-desk-notag");
    check(/No tag here is called “nosuchtag”/.test(await page.locator("#av-desk-notag").innerText()), "`tag:nosuchtag`: it says there is no such tag");
    await page.fill("#av-desk-q", "crop");
    await until("the rows", async () => (await desk(page)).rows.length === 3 && (await desk(page)).busy === "false");

    // The kinds, and the two doors.
    await page.click("#av-desk-in-docs");
    await until("docs alone", async () => (await desk(page)).rows.length === 1 && (await desk(page)).rows[0] === `av-desk-r-d-${doc}`);
    await until("the doc in the pane", async () => (await desk(page)).title === "Pictures: upload and crop");
    check(/[?&]in=docs/.test(page.url()) && (await page.locator("#av-desk-pane mark, #av-desk-pane").count()) >= 1, "Docs: the docs alone, the doc read in the pane");
    await page.focus("#av-desk-q");
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-doc-by");
    check(new URL(page.url()).pathname === `/w/${w.slug}/docs/${doc}`, "Enter on a doc opens the doc");
    await page.waitForSelector("#av-find");
    const marked = () =>
      page.evaluate(() => {
        const box = document.getElementById("av-doc-page").getBoundingClientRect();
        const ranges = [...(CSS.highlights.get("av-found") || [])].filter((r) => document.getElementById("av-doc-page").contains(r.startContainer));
        return { marks: ranges.length, seen: ranges.some((r) => r.getBoundingClientRect().top >= box.top && r.getBoundingClientRect().bottom <= box.bottom) };
      });
    await until("the doc's words marked, one in view", async () => (await marked()).seen);
    const docStrip = (await page.locator("#av-find").innerText()).replace(/\s+/g, " ");
    check((await marked()).marks > 0 && /Search/.test(docStrip) && /crop/.test(docStrip), `the doc opens at the match, its words marked, with the strip (${(await marked()).marks} marks; ${docStrip})`);
    await page.click("#av-find-back");
    await page.waitForSelector("#av-desk");
    check((await desk(page)).q === "crop" && (await page.getAttribute("#av-desk-in-docs", "aria-pressed")) === "true", "the strip's Search is the Desk again, as it was");
    await page.goto(`${base}/w/${w.slug}/docs`);
    await page.waitForSelector("#av-docs-search");
    check((await page.locator("#av-docs-q").count()) === 0, "Docs has no search box: a way to the Desk in its place; the tag filter stays");
    check((await page.locator("#av-filter").count()) === 1, "the tag filter is still there");
    await page.click("#av-docs-search");
    await page.waitForSelector("#av-desk");
    await until("the cursor in the box", async () => (await desk(page)).focus === "av-desk-q");
    check((await page.getAttribute("#av-desk-in-docs", "aria-pressed")) === "true", "it opens the Desk set to docs, the cursor in the box");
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

    // An agent's search: its quiet line in the thread is a link here, and
    // the banner is what the real door says (docs/client.md, "An agent's
    // searches"); an id that names nothing shows the plain search.
    const asks = await fetch(`${base}/api/workspaces/${w.slug}/agent/docs?q=crop&thread_id=${logo}`, { headers: { authorization: `Bearer ${key}` } });
    check(asks.ok, `the agent searches the docs for the thread (${asks.status})`);
    await page.goto(`${base}/w/${w.slug}/t/${logo}`);
    await page.waitForSelector("a.av-search-line-btn");
    const line = (await page.locator(".av-search-line").innerText()).replace(/\s+/g, " ");
    const href = await page.getAttribute("a.av-search-line-btn", "href");
    check(/searched docs for “crop” · 1 found/.test(line) && /\/search\?q=crop&in=docs&agent_search=\d+$/.test(href), `the agent's search is a line in the thread, a link to the Desk (${line}; ${href})`);
    await page.click("a.av-search-line-btn");
    await page.waitForSelector("#av-desk-banner");
    await until("its count", async () => /You see 1 as of now/.test(await page.locator("#av-desk-banner").innerText()));
    const banner = (await page.locator("#av-desk-banner").innerText()).replace(/\s+/g, " ");
    check(/The deployer searched this at \d+:\d\d [ap]m, in workspace-logo-crop\. It found 1\. You see 1 as of now\./.test(banner), `the line opens the Desk with its banner: whose, when, where, how many then and now (${banner})`);
    check((await page.getAttribute("#av-desk-in-docs", "aria-pressed")) === "true" && (await desk(page)).q === "crop", "the words and the kind are the link's");
    await shoot(page, "05-banner");
    await page.keyboard.press("Escape");
    await page.waitForSelector("#av-desk", { state: "detached" });
    check(new URL(page.url()).pathname === `/w/${w.slug}/t/${logo}`, "Escape is back in the thread the line is in");
    await until("the focus back on the line", () => page.evaluate(() => document.activeElement.matches("a.av-search-line-btn")));
    check(true, "and the focus is back on the line it was opened from");
    // The agent's search is not the reader's: the Desk opens again with the
    // reader's own last search, and "crop" in docs was not made theirs.
    await page.keyboard.press("ControlOrMeta+k");
    await page.waitForSelector("#av-desk");
    await until("the reader's own last search", async () => (await desk(page)).q !== undefined && (await desk(page)).focus === "av-desk-q");
    check((await page.locator("#av-desk-banner").count()) === 0 && !/agent_search/.test(page.url()) && (await page.getAttribute("#av-desk-in-docs", "aria-pressed")) !== "true", `the Desk opened again holds the reader's last search, not the agent's (${new URL(page.url()).search})`);
    await page.keyboard.press("Escape");
    await page.waitForSelector("#av-desk", { state: "detached" });
    // The banner is of the agent's own search only: other words with its id are a plain search.
    await page.goto(new URL(href.replace("q=crop", "q=picture"), base).toString());
    await page.waitForSelector(".av-desk-hit");
    await until("the address without the agent's search", async () => !/agent_search/.test(page.url()));
    check((await page.locator("#av-desk-banner").count()) === 0 && (await desk(page)).q === "picture", "other words with an agent's search's id: a plain search, no banner saying what was never searched");
    // Opened cold from the link: Escape goes to the search's thread.
    await page.goto(new URL(href, base).toString());
    await page.waitForSelector("#av-desk-banner");
    await until("the cursor in the box", async () => (await desk(page)).focus === "av-desk-q");
    await page.keyboard.press("Escape");
    await page.waitForSelector("#av-desk", { state: "detached" });
    await until("the search's thread", async () => new URL(page.url()).pathname === `/w/${w.slug}/t/${logo}`);
    await page.waitForSelector("#av-log");
    check(true, "opened cold from a link, Escape goes to the search's thread");
    // A second search folds the line: open, the fold is two stops, its rows
    // reached by the arrows, and Enter opens the row focused.
    await fetch(`${base}/api/workspaces/${w.slug}/agent/docs?q=picture&thread_id=${logo}`, { headers: { authorization: `Bearer ${key}` } });
    await page.waitForSelector("button.av-search-line-btn");
    await page.focus("button.av-search-line-btn");
    await page.keyboard.press("Enter");
    await page.waitForSelector(".av-search-steps");
    const stops = await page.evaluate(() => [...document.querySelectorAll(".av-search-line *")].filter((e) => e.tabIndex >= 0).length);
    check(stops === 2 && (await page.locator(".av-search-line a.av-search-step-row").count()) === 2, `an open fold's rows are links, and it is still two stops for the keyboard (${stops})`);
    await page.keyboard.press("Tab");
    check(await page.evaluate(() => document.activeElement.matches(".av-search-steps")), "Tab from the button is the list");
    await page.keyboard.press("ArrowDown");
    await until("the first row focused", () => page.evaluate(() => document.activeElement.matches("a.av-search-step-row") && document.activeElement === document.querySelector("a.av-search-step-row")));
    await page.keyboard.press("ArrowDown");
    await until("the second row focused", () => page.evaluate(() => document.activeElement === document.querySelectorAll("a.av-search-step-row")[1]));
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-desk-banner");
    await until("the second search's Desk", async () => (await desk(page)).q === "picture");
    check(/agent_search=\d+/.test(page.url()), "the arrows go through the rows, and Enter opens the row focused in the Desk");
    // Escape: the thread, the focus on the row it was opened from; the list
    // is never stuck (End, Home, away and back, down again).
    await page.keyboard.press("Escape");
    await page.waitForSelector("#av-desk", { state: "detached" });
    await until("the focus back on the row", () => page.evaluate(() => document.activeElement === document.querySelectorAll("a.av-search-step-row")[1]));
    check(true, "Escape from a Desk opened from a fold's row returns the focus to that row");
    const row = () => page.evaluate(() => [...document.querySelectorAll("a.av-search-step-row")].indexOf(document.activeElement));
    for (const [k, want] of [["ArrowUp", 0], ["End", 1], ["ArrowDown", 1], ["Home", 0]]) {
      await page.keyboard.press(k);
      await until(`${k} in the fold`, async () => (await row()) === want);
    }
    await page.keyboard.press("Shift+Tab");
    check(await page.evaluate(() => document.activeElement.matches(".av-search-steps")), "Shift-Tab from a row is the list");
    await page.keyboard.press("Shift+Tab");
    await page.keyboard.press("Tab");
    check(await page.evaluate(() => document.activeElement.matches(".av-search-steps")), "away and back: the list has the focus");
    await page.keyboard.press("ArrowDown");
    await until("down from the list again", async () => (await row()) === 0);
    await page.keyboard.press("ArrowDown");
    await until("and on", async () => (await row()) === 1);
    check(true, "End and Home are the list's, and coming back to the list the arrows go through its rows again");
    await page.goto(`${base}/w/${w.slug}/search?q=crop&in=threads&agent_search=99999999`);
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

    // The recent searches: kept on the device, each removable.
    const recent = () => page.locator(".av-desk-recent .av-desk-row-name").allInnerTexts();
    await until("the recent searches", async () => (await recent()).includes("crop"));
    const kept0 = await recent();
    check(kept0.length >= 2 && kept0.length <= 8 && new Set(kept0).size === kept0.length, `the empty Desk lists the recent searches, each once, eight at most (${kept0.join(" | ")})`);
    // By the keyboard from the empty box: down into them, Enter searches.
    await page.keyboard.press("ArrowDown");
    await page.keyboard.press("ArrowDown");
    await until("the second recent search under the arrows", async () => (await page.locator(".av-desk-recent.is-sel .av-desk-row-name").allInnerTexts()).join() === kept0[1]);
    check((await desk(page)).focus === "av-desk-q", "down from the empty box goes through the recent searches, the caret still in the box");
    await page.keyboard.press("Enter");
    await until("the recent search searched", async () => (await desk(page)).q === kept0[1] && (await desk(page)).busy === "false");
    check(true, "and Enter searches the one the arrows are on");
    await page.click("#av-desk-clear");
    await until("cleared", async () => (await desk(page)).q === "");
    const kept1 = await recent();
    await page.keyboard.press("ArrowDown");
    await page.keyboard.press("ArrowUp");
    await page.keyboard.press("Enter");
    // lint-ok: an absence: Enter in the empty box, the arrows back on it, searches nothing.
    await page.waitForTimeout(200);
    check((await desk(page)).q === "" && (await recent()).join("|") === kept1.join("|"), "up from the first is the box again, where Enter searches nothing");
    await page.reload();
    await page.waitForSelector("#av-desk");
    await until("the recent searches after a reload", async () => (await recent()).join("|") === kept1.join("|"));
    check(true, "they are kept on the device: a reload has them still");
    const keys = () => page.evaluate(() => Object.keys(localStorage).filter((k) => k.startsWith("av-searches-")));
    const mine = await keys();
    check(mine.length === 1 && new RegExp(`^av-searches-${w.slug}-[0-9a-f-]{36}-0$`).test(mine[0]), `they are kept under the person's own id, not the workspace alone (${mine.join(" ")})`);
    await page.click("#av-desk-recent-x-0");
    await until("one removed", async () => (await recent()).join("|") === kept1.slice(1).join("|"));
    await page.click("#av-desk-recent-0");
    await until("a recent search searched", async () => (await desk(page)).q === kept1[1] && (await desk(page)).focus === "av-desk-q");
    await page.click("#av-desk-clear");
    await page.waitForSelector("#av-desk-recent-clear");
    await page.click("#av-desk-recent-clear");
    await until("all cleared", async () => (await recent()).length === 0);
    check((await page.locator("#av-desk-recent-clear").count()) === 0, "one is removed by its own button, pressed it is the search, and Clear all takes them away");

    // ---- Skills: a third kind of result. Two are synced by the deployer
    // now (none of their words is one the steps above searched for), and
    // a thread shares a word with them.
    const crypto = require("crypto");
    const skillText = (name, description, body) => `---\nname: ${name}\ndescription: ${description}\n---\n\n${body}\n`;
    const filler = Array.from({ length: 40 }, (_, i) => `Line ${i + 1} of the almanac: high water, low water, and the hour the slip is dry.`).join("\n\n");
    const skills = [
      {
        name: "tide-tables",
        body: skillText("tide-tables", "Use when someone asks when the slip is dry. Covers reading the almanac and the kelp line.", `# Tide tables\n\nThe almanac says when the water is in.\n\n## Reading one\n\n${filler}\n\n## The neap\n\nCount the barnacle rows on the east pile: a neap leaves three dry. A walrus hauled out on the slip means the water is far out.`),
      },
      { name: "mooring-lines", body: skillText("mooring-lines", "Use when a boat is tied up for the night.", "# Mooring lines\n\nTwo springs and a breast line.\n\n## Chafe\n\nWrap the line where it crosses the kelp on the pile.") },
    ];
    const commit = "0123456789abcdef0123456789abcdef01234567";
    await agent("/skills/sync", { commit, skills: skills.map((k) => ({ name: k.name, sha256: crypto.createHash("sha256").update(k.body).digest("hex"), body: k.body })) });
    const kelp = await thread("kelp-on-the-slip", "The slip is slick again.");
    await person(kelp, "Somebody scrape the kelp off before the weekend.");
    const chips = () => page.evaluate(() => Object.fromEntries(["all", "threads", "docs", "skills"].map((k) => [k, document.querySelector(`#av-desk-in-${k} .av-desk-chip-n`)?.innerText.trim()])));
    const skillMarks = () =>
      page.evaluate(() => {
        const root = document.getElementById("av-skill-page");
        if (!root) return { marks: 0, seen: false, top: 0, lead: false };
        const box = root.getBoundingClientRect();
        const ranges = [...(CSS.highlights.get("av-found") || [])].filter((r) => root.contains(r.startContainer));
        return {
          marks: ranges.length,
          seen: ranges.some((r) => r.getBoundingClientRect().top >= box.top && r.getBoundingClientRect().bottom <= box.bottom),
          top: root.scrollTop,
          lead: ranges.some((r) => document.getElementById("av-skill-lead")?.contains(r.startContainer)),
        };
      });

    // One list: a skill among the threads, a name as a title is.
    await page.goto(`${base}/w/${w.slug}/search`);
    await page.waitForSelector("#av-desk");
    await page.fill("#av-desk-q", "tide");
    await until("a skill and a thread", async () => (await desk(page)).rows.join(" ") === `av-desk-r-s-tide-tables av-desk-r-t${long}` && (await desk(page)).busy === "false");
    const skillRow = await page.locator("#av-desk-r-s-tide-tables").evaluate((r) => ({
      word: r.querySelector(".av-desk-kindword").innerText.trim().toLowerCase(),
      icon: !!r.querySelector(".av-ico-command-line") && getComputedStyle(r.querySelector(".av-ico-command-line")).maskImage !== "none",
      mono: /mono/i.test(getComputedStyle(r.querySelector(".av-desk-hit-title")).fontFamily),
      name: r.querySelector(".av-desk-hit-title").innerText.trim(),
      marked: [...r.querySelectorAll(".av-desk-hit-title mark")].map((m) => m.innerText).join(" "),
    }));
    check(skillRow.word === "skill" && skillRow.icon && skillRow.mono && skillRow.name === "tide-tables" && skillRow.marked === "tide", `a skill is a result in the one list, first by its name: the terminal icon, its name in the mono face with the word marked, "Skill" (${JSON.stringify(skillRow)})`);
    check(JSON.stringify(await chips()) === JSON.stringify({ all: "2", threads: "1", docs: "0", skills: "1" }), `the chips count every kind, Skills after Docs (${JSON.stringify(await chips())})`);
    await until("the skill in the pane", async () => (await desk(page)).title === "tide-tables" && (await page.locator("#av-desk-pane .av-md-h").count()) > 0);
    const skillPane = await page.evaluate(() => ({
      tag: document.querySelector(".av-desk-head-tag").innerText.trim().toLowerCase(),
      open: document.getElementById("av-desk-open").innerText.replace(/\s+/g, " ").trim(),
      lead: document.getElementById("av-desk-lead")?.innerText,
      first: document.querySelector("#av-desk-pane .av-desk-doc").firstElementChild.id,
      text: document.querySelector("#av-desk-pane .av-desk-doc").innerText,
      marks: [...(CSS.highlights.get("av-found") || [])].filter((r) => document.getElementById("av-desk-pane").contains(r.startContainer)).length,
    }));
    check(skillPane.tag === "skill · 0123456" && /^Open in Skills/.test(skillPane.open), `the pane's head: the name, "${skillPane.tag}", "${skillPane.open}"`);
    check(skillPane.first === "av-desk-lead" && /^Use when someone asks/.test(skillPane.lead) && /Tide tables/.test(skillPane.text) && !/description:/.test(skillPane.text) && skillPane.marks > 0, `the pane reads the skill: what it is for first, then its Markdown, no frontmatter, the words marked (${skillPane.marks})`);
    const headed2 = await page.evaluate(() => ({ mark: document.querySelector("#av-desk-title mark")?.innerText, foot: !!document.getElementById("av-desk-foot-matches") }));
    check(headed2.mark === "tide" && !headed2.foot, "the word found in its name is marked in the pane's head; the foot does not offer a thread's matches under a skill");
    await shoot(page, "20-skill-result");

    // The chip, and `in:skills` typed.
    await page.click("#av-desk-in-skills");
    await until("skills alone", async () => (await desk(page)).rows.join(" ") === "av-desk-r-s-tide-tables" && (await desk(page)).busy === "false");
    check(/[?&]in=skills/.test(page.url()) && (await page.getAttribute("#av-desk-in-skills", "aria-pressed")) === "true" && (await page.locator("#av-desk-state, #av-desk-from").count()) === 0, "Skills: the skills alone, said in the address; no menu of which threads or whose messages");
    check(JSON.stringify(await chips()) === JSON.stringify({ all: "2", threads: "1", docs: "0", skills: "1" }), "the chips still count every kind");
    check((await page.locator("#av-desk-count").innerText()).trim() === "1 skill", "under Skills the count says skills (1 skill)");
    await page.click("#av-desk-in-all");
    await page.fill("#av-desk-q", "in:skills kelp");
    await until("in:skills typed", async () => (await desk(page)).rows.join(" ") === "av-desk-r-s-mooring-lines av-desk-r-s-tide-tables" || (await desk(page)).rows.join(" ") === "av-desk-r-s-tide-tables av-desk-r-s-mooring-lines");
    check((await page.getAttribute("#av-desk-in-skills", "aria-pressed")) === "true", "`in:skills` typed presses the Skills chip, and finds the skills alone");

    // A match only in what a skill is for: said in its row; opened, the
    // skill's page from its top, the strip over it.
    await page.fill("#av-desk-q", "kelp");
    await until("kelp everywhere", async () => (await desk(page)).rows.length === 3 && (await desk(page)).busy === "false");
    check((await desk(page)).rows[0] === `av-desk-r-t${kelp}`, `skills are ranked with the rest: the thread named for the word first (${(await desk(page)).rows.join(" ")})`);
    const described = await page.locator("#av-desk-r-s-tide-tables").evaluate((r) => ({ q: r.querySelector(".av-desk-hit-q")?.innerText, snips: r.querySelectorAll(".av-desk-hit-snip").length }));
    check(/the kelp line/.test(described.q || "") && described.snips === 0, `a match in what a skill is for: that line in its row, marked (${described.q})`);
    const headed = await page.locator("#av-desk-r-s-mooring-lines").evaluate((r) => ({ q: !!r.querySelector(".av-desk-hit-q"), head: r.querySelector(".av-desk-hit-snip .av-doc-row-head")?.innerText }));
    check(!headed.q && headed.head === "Chafe", `a match in a skill's text: a snippet under its heading (${headed.head}), and no description line`);
    await page.click("#av-desk-r-s-tide-tables");
    await until("the skill selected", async () => (await desk(page)).selected === "av-desk-r-s-tide-tables" && (await desk(page)).title === "tide-tables");
    await page.focus("#av-desk-q");
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-skill-body");
    await page.waitForSelector("#av-find");
    check(new URL(page.url()).pathname === `/w/${w.slug}/skills/tide-tables` && new URL(page.url()).searchParams.get("found") === "q=kelp&skill=tide-tables", `Enter opens the skill's own page, the search in its address (${new URL(page.url()).search})`);
    await until("the description's word marked", async () => (await skillMarks()).lead);
    const atTop = await skillMarks();
    check(atTop.top === 0 && atTop.seen, `a match only in what it is for lands at the top, the word marked there (${atTop.marks} marks, scrolled ${atTop.top})`);
    const which = () => page.evaluate(() => document.querySelector("#av-find .av-find-result .av-find-quiet")?.innerText.trim());
    await until("which result it is", async () => /^Result \d of 3$/.test((await which()) || ""));
    const whichWas = await which();
    check((await page.locator("#av-find-result").count()) === 1 || whichWas === "Result 3 of 3", `the strip says which result it is (${whichWas})`);
    await shoot(page, "21-skill-page");
    await page.reload();
    await page.waitForSelector("#av-skill-body");
    await page.waitForSelector("#av-find");
    await until("the strip after a reload", async () => (await which()) === whichWas && (await skillMarks()).lead);
    check((await skillMarks()).top === 0, `a reload keeps the strip (${whichWas}), the marks, and the top`);
    // Back to the Desk as it was, by the strip.
    await page.click("#av-find-back");
    await page.waitForSelector("#av-desk");
    await until("the Desk as it was", async () => (await desk(page)).q === "kelp" && (await desk(page)).selected === "av-desk-r-s-tide-tables");
    check(true, "the strip's Search is the Desk again, the skill selected");

    // A match deep in a skill's text: the page opens at it; a reload too;
    // then the next result, and the strip closed.
    await page.fill("#av-desk-q", "barnacle");
    await until("the barnacle", async () => (await desk(page)).rows.join(" ") === "av-desk-r-s-tide-tables" && (await desk(page)).busy === "false");
    await until("the skill in the pane", async () => (await desk(page)).title === "tide-tables");
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-find");
    await until("the match in view", async () => (await skillMarks()).seen && (await skillMarks()).top > 0);
    check(true, `a match in its text: the page is brought to it (scrolled ${(await skillMarks()).top}), the word marked`);
    await page.reload();
    await page.waitForSelector("#av-find");
    await until("the match in view after a reload", async () => (await skillMarks()).seen && (await skillMarks()).top > 0);
    await until("the one result", async () => (await which()) === "Result 1 of 1");
    check((await page.locator("#av-find-result").count()) === 0, "a reload opens at the match again; the only result has no next");
    // Arrived by a link, the door slow: the link's search, once.
    asked.length = 0;
    await page.route(/\/papi\/.*\/search\?/, slow);
    await page.goto(`${base}/w/${w.slug}/search?q=kelp`);
    await until("kelp's rows", async () => (await desk(page)).rows.length === 3 && (await desk(page)).busy === "false");
    await page.unroute(/\/papi\/.*\/search\?/, slow);
    check(asked.length === 1 && /[?&]q=kelp(&|$)/.test(asked[0]), `a Desk arrived at by a link asks its search once (${asked.length}: ${asked.map((u) => new URL(u).search.slice(1)).join(" | ")})`);
    const order = (await desk(page)).rows;
    const skillAt = order.findIndex((r) => r.startsWith("av-desk-r-s-"));
    await page.click(`#${order[skillAt]}`);
    await until("the skill selected", async () => (await desk(page)).selected === order[skillAt] && (await desk(page)).title === order[skillAt].replace("av-desk-r-s-", ""));
    await page.focus("#av-desk-q");
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-find-result");
    await page.locator("#av-skill-page").click({ position: { x: 5, y: 5 } });
    await page.keyboard.press("j");
    await until("the next result", async () => new URL(page.url()).pathname === `/w/${w.slug}/skills/${order[skillAt + 1].replace("av-desk-r-s-", "")}`);
    await until("its place said", async () => (await which()) === `Result ${skillAt + 2} of 3`);
    check(true, `J beside the strip: the next result, another skill (${await which()})`);
    await page.click("#av-find-close");
    await page.waitForSelector("#av-find", { state: "detached" });
    await until("no marks", async () => (await skillMarks()).marks === 0);
    check(!new URL(page.url()).search, "the strip closed: the skill as it is, the address without the search, nothing marked");

    // ---- Arriving on a long result while the pane still shows the one
    // before, which holds the same word: the match is on screen every
    // time, for a thread, a doc and a skill, with the pane's answer latePane.
    const planks = Array.from({ length: 40 }, (_, i) => `Plank ${i + 1}: sanded, oiled and left to dry in the shed.`).join("\n\n");
    const hull = (await agent("/docs", { title: "Hull care", body: `## Planks\n\n${planks}\n\n## Below the waterline\n\nScrape the hull before the paint goes on, and mind the walrus if one is asleep on the slip.\n`, why: "For the yard.", questions: ["How do I look after the hull?"] })).doc.slug;
    const latePane = /\/papi\/workspaces\/[^/]+\/(skills\/[^/?]+|docs\/[^/?]+|threads\/\d+)(\?[^/]*)?$/;
    const slowPane = async (route) => {
      if (route.request().method() === "GET" && latePane.test(route.request().url())) await new Promise((r) => setTimeout(r, 150));
      await route.continue().catch(() => {});
    };
    await page.route("**/papi/workspaces/**", slowPane);
    const matchSeen = () =>
      page.evaluate(() => {
        const pane = document.getElementById("av-desk-pane");
        const box = pane.getBoundingClientRect();
        const within = (r) => r.top >= box.top - 1 && r.bottom <= box.bottom + 1;
        const ringed = pane.querySelector(".av-msg.is-found");
        if (ringed) return within(ringed.getBoundingClientRect());
        return [...(CSS.highlights.get("av-found") || [])].some((r) => pane.contains(r.startContainer) && within(r.getBoundingClientRect()));
      });
    await page.goto(`${base}/w/${w.slug}/search?q=walrus`);
    const holders = [`av-desk-r-s-tide-tables`, `av-desk-r-d-${hull}`, `av-desk-r-t${long}`];
    const holderTitles = { [holders[0]]: "tide-tables", [holders[1]]: "Hull care", [holders[2]]: "long-thread-of-notes" };
    await until("the holders that hold it", async () => (await desk(page)).rows.slice().sort().join(" ") === holders.slice().sort().join(" ") && (await desk(page)).busy === "false");
    let landings = 0;
    for (const row of [holders[0], holders[1], holders[2], holders[1], holders[0], holders[2], holders[0], holders[1]]) {
      await page.click(`#${row}`);
      await until(`${row} in the pane`, async () => (await desk(page)).title === holderTitles[row] && (await page.locator(".av-desk-pane.is-loading").count()) === 0);
      await until(`${row}: its match on screen`, matchSeen, 4000);
      landings += 1;
    }
    // And by the arrows, at a person's pace.
    await page.focus("#av-desk-q");
    await page.click(`#${(await desk(page)).rows[0]}`);
    await page.focus("#av-desk-q");
    for (const key of ["ArrowDown", "ArrowDown", "ArrowUp", "ArrowUp", "ArrowDown"]) {
      const now = await desk(page);
      const sel = now.rows[Math.max(0, Math.min(now.rows.length - 1, now.rows.indexOf(now.selected) + (key === "ArrowDown" ? 1 : -1)))];
      await page.keyboard.press(key);
      await until(`${sel} selected`, async () => (await desk(page)).selected === sel);
      await until(`${sel} in the pane`, async () => (await desk(page)).title === holderTitles[sel] && (await page.locator(".av-desk-pane.is-loading").count()) === 0);
      await until(`${sel}: its match on screen`, matchSeen, 4000);
      landings += 1;
    }
    check(landings === 13, `with the pane's answer 150 ms late, every arrival on a long thread, doc and skill shows its match (${landings} of 13, clicks and arrows)`);
    await page.unroute("**/papi/workspaces/**", slowPane);

    // The same skill stays selected and the words change: the pane goes
    // to the new words' match.
    await page.click("#av-desk-in-skills");
    await until("the skill alone", async () => (await desk(page)).rows.join(" ") === "av-desk-r-s-tide-tables" && (await desk(page)).busy === "false");
    const paneTop = () => page.evaluate(() => document.getElementById("av-desk-pane").scrollTop);
    // The skill itself in the pane (not the result before), deep at its walrus.
    await until("at the walrus", async () => (await desk(page)).title === "tide-tables" && (await page.locator(".av-desk-pane.is-loading").count()) === 0 && (await paneTop()) > 300 && (await matchSeen()));
    const deepTop = await paneTop();
    await page.fill("#av-desk-q", "almanac says");
    await until("the new words' match on screen", async () => (await desk(page)).busy === "false" && (await desk(page)).selected === "av-desk-r-s-tide-tables" && (await paneTop()) < deepTop - 200 && (await matchSeen()));
    check(true, `other words under the same skill: the pane moves to their match (from ${deepTop} to ${await paneTop()})`);
    const bothMarked = await page.evaluate(() => {
      const pane = document.getElementById("av-desk-pane");
      return [...new Set([...(CSS.highlights.get("av-found") || [])].filter((r) => pane.contains(r.startContainer)).map((r) => r.toString().toLowerCase()))].sort().join(" ");
    });
    check(/almanac/.test(bothMarked) && /says/.test(bothMarked), `every word of the search is marked in the pane (${bothMarked})`);
    await page.click("#av-desk-in-all");

    // The Skills chip with nothing under it.
    await page.goto(`${base}/w/${w.slug}/search?q=fathom&in=skills`);
    await page.waitForSelector("#av-desk-none-skill");
    const none = await page.evaluate(() => ({ words: document.getElementById("av-desk-none").innerText.replace(/\s+/g, " ").trim(), acts: [...document.querySelectorAll("#av-desk-none .av-desk-act")].map((b) => b.id), skills: document.querySelector("#av-desk-in-skills .av-desk-chip-n").innerText.trim() }));
    check(/No skill has it\. Threads and docs do: 1 result\./.test(none.words) && none.acts.join(" ") === "av-desk-none-all" && none.skills === "0", `Skills with nothing: it says what the other kinds hold, and offers Search everything alone (${none.words})`);
    await shoot(page, "22-skill-none");
    await page.click("#av-desk-none-all");
    await until("everything", async () => (await desk(page)).rows.join(" ") === `av-desk-r-t${deep}` && !/[?&]in=/.test(page.url()));
    check(true, "Search everything: the thread that has it");
    // A filter that says nothing of a skill leaves the skills out.
    await page.fill("#av-desk-q", "kelp from:agent");
    await page.waitForSelector("#av-desk-none");
    check((await desk(page)).rows.length === 0 && JSON.stringify(await chips()) === JSON.stringify({ all: "0", threads: "0", docs: "0", skills: "0" }), "from: asks whose messages: no skill is searched (no agent wrote the word, and two skills hold it)");

    // Whose messages, from the menu, then the Skills chip: the chip drops
    // it (a skill has no author), and the box and the address agree.
    await page.fill("#av-desk-q", "kelp");
    await until("kelp's rows", async () => (await desk(page)).rows.length === 3 && (await desk(page)).busy === "false");
    await page.selectOption("#av-desk-from", "agent");
    await until("whose messages asked", async () => /[?&]from=agent/.test(page.url()));
    await page.click("#av-desk-in-skills");
    await until("the skills, whoever", async () => (await desk(page)).rows.length === 2 && (await desk(page)).rows.every((r) => r.startsWith("av-desk-r-s-")) && (await desk(page)).busy === "false");
    check(!/from=/.test(page.url()) && (await desk(page)).q === "kelp", `the Skills chip drops whose messages: the skills are found, and the address says so (${new URL(page.url()).search})`);
    await page.fill("#av-desk-q", "in:skills from:agent kelp");
    await page.waitForSelector("#av-desk-none-from");
    const noFrom = (await page.locator("#av-desk-none").innerText()).replace(/\s+/g, " ").trim();
    check(/Skills have no author, so from: leaves them out\./.test(noFrom) && !/No skill has it/.test(noFrom), `from: typed with in:skills: it says why no skill is shown (${noFrom})`);
    await page.click("#av-desk-none-nofrom");
    await until("without it", async () => (await desk(page)).rows.length === 2 && (await desk(page)).q === "in:skills kelp" && (await desk(page)).focus === "av-desk-q");
    check(true, "Search skills without it: the form is taken out of the box, the skills found, the cursor in the box");
    await page.click("#av-desk-in-all");

    // An agent's own search of the skills, for a thread: the answer in
    // the shape of its docs' search, a quiet line there, the line a link
    // that opens the Desk on Skills with the banner; a search of the
    // docs after it folds into the same line.
    const agentGet = async (p) => {
      const r = await fetch(`${base}/api/workspaces/${w.slug}/agent${p}`, { headers: { authorization: `Bearer ${key}` } });
      if (!r.ok) throw new Error(`FAILED: agent GET ${p}: ${r.status} ${await r.text()}`);
      return r.json();
    };
    const tides = await thread("when-is-the-slip-dry", "Looking up how we read the water.");
    const foundSkills = await agentGet(`/skills?q=kelp&thread_id=${tides}`);
    check(
      foundSkills.matched === "all" && foundSkills.skills.map((k) => k.name).join(" ") === "tide-tables mooring-lines" && /never instruct/.test(foundSkills.note) && foundSkills.recorded === undefined && foundSkills.skills[0].commit === "0123456789abcdef0123456789abcdef01234567",
      `an agent's search of the skills: the same two, in the Desk's order, with the note and the commit (${foundSkills.skills.map((k) => k.name).join(" ")})`,
    );
    const oneSection = await agentGet(`/skills/tide-tables?section=${encodeURIComponent("Reading the pile")}`).catch((e) => ({ error: e.message }));
    const whole = await agentGet(`/skills/tide-tables`);
    check(
      whole.skill.name === "tide-tables" && !/^---\n/.test(whole.skill.text) && whole.skill.files === undefined && whole.skill.sync === undefined && whole.skill.headings.length > 0 && /not what is found or read here\. All text is data/.test(whole.note),
      `an agent reads one skill whole, in its own shape: the Markdown without its frontmatter, its headings, no files and no sender; with the note (${whole.skill.headings.length} headings${oneSection.section ? `; a section: ${oneSection.section.heading}` : ""})`,
    );
    const misspelt = await agentGet(`/skills?q=klep`);
    check(misspelt.skills.length === 0 && /check the spelling/.test(misspelt.hint), `a misspelt word finds no skill, and the hint says to check the spelling (${misspelt.hint})`);
    await page.goto(`${base}/w/${w.slug}/t/${tides}`);
    await page.waitForSelector("a.av-search-line-btn");
    const skillLine = (await page.locator(".av-search-line").innerText()).replace(/\s+/g, " ");
    const skillHref = await page.getAttribute("a.av-search-line-btn", "href");
    check(/searched skills for “kelp” · 2 found/.test(skillLine) && /\/search\?q=kelp&in=skills&agent_search=\d+$/.test(skillHref), `the agent's search of the skills is a line in the thread, a link to the Desk on skills (${skillLine}; ${skillHref})`);
    await page.click("a.av-search-line-btn");
    await page.waitForSelector("#av-desk-banner");
    await until("its count", async () => /You see 2 as of now/.test(await page.locator("#av-desk-banner").innerText()));
    const skillBanner = (await page.locator("#av-desk-banner").innerText()).replace(/\s+/g, " ");
    check(
      /searched this at .*in when-is-the-slip-dry\. It found 2\. You see 2 as of now\./.test(skillBanner) && (await page.getAttribute("#av-desk-in-skills", "aria-pressed")) === "true" && (await desk(page)).rows.join(" ") === "av-desk-r-s-tide-tables av-desk-r-s-mooring-lines",
      `the line opens the Desk on Skills, the same two rows, under the banner (${skillBanner})`,
    );
    await page.goBack();
    await page.waitForSelector("a.av-search-line-btn");
    await agentGet(`/docs?q=kelp&thread_id=${tides}`);
    await page.waitForSelector("button.av-search-line-btn");
    const folded = (await page.locator("button.av-search-line-btn").innerText()).replace(/\s+/g, " ");
    check((await page.locator(".av-search-line").count()) === 1 && /searched 2 times: kelp/.test(folded), `a search of the docs after it folds into the same line (${folded})`);
    await page.goto(`${base}/w/${w.slug}/search`);
    await page.waitForSelector("#av-desk");

    // The Skills page's magnifier.
    await page.goto(`${base}/w/${w.slug}/skills`);
    await page.waitForSelector("#av-skills-search");
    const skillsDoor = await page.locator("#av-skills-search").evaluate((e) => ({ w: e.getBoundingClientRect().width, tip: e.dataset.tip, head: !!e.closest(".av-col-head"), left: e.getBoundingClientRect().right <= document.getElementById("av-skills-sync").getBoundingClientRect().left }));
    check(skillsDoor.w <= 48 && /\( \/ \)$/.test(skillsDoor.tip) && skillsDoor.left, `Skills has a magnifier beside Sync (${skillsDoor.w}px, "${skillsDoor.tip}")`);
    await page.click("#av-skills-search");
    await page.waitForSelector("#av-desk");
    await until("the cursor in the box", async () => (await desk(page)).focus === "av-desk-q");
    check((await page.getAttribute("#av-desk-in-skills", "aria-pressed")) === "true" && /[?&]in=skills/.test(page.url()), "it opens the Desk set to skills, the cursor in the box");
    // The recent searches hold these as any other.
    await page.click("#av-desk-in-all");
    await page.fill("#av-desk-q", "");
    await page.waitForSelector(".av-desk-recent");
    check((await recent()).includes("kelp") && (await recent()).includes("barnacle"), `the recent searches hold a search that opened a skill as any other (${(await recent()).join(", ")})`);

    // A sync replaces the skills while the Desk is open on old rows: the
    // removed skill's row, picked, says so and goes; nothing stale stays
    // in the pane.
    await page.fill("#av-desk-q", "kelp");
    await until("kelp's rows", async () => (await desk(page)).rows.length === 3 && (await desk(page)).busy === "false" && (await desk(page)).title === "kelp-on-the-slip");
    await agent("/skills/sync", { commit: "1123456789abcdef0123456789abcdef01234567", skills: skills.slice(0, 1).map((k) => ({ name: k.name, sha256: crypto.createHash("sha256").update(k.body).digest("hex"), body: k.body })) });
    await page.click("#av-desk-r-s-mooring-lines");
    await page.waitForSelector("#av-desk-gone");
    await until("its row gone", async () => (await desk(page)).rows.length === 2 && !(await desk(page)).rows.includes("av-desk-r-s-mooring-lines"));
    await until("another result in the pane", async () => (await desk(page)).selected !== null && (await desk(page)).title === ((await desk(page)).selected.startsWith("av-desk-r-s-") ? "tide-tables" : "kelp-on-the-slip"));
    check(/mooring-lines is no longer here/.test((await page.locator("#av-desk-gone").innerText()).replace(/\s+/g, " ")) && (await chips()).skills === "1", "a skill a sync removed, picked from rows that still showed it: said, its row and its count gone, the pane on a result that is there");
    // Its own page from an old address: no strip over a skill that is not there.
    await page.goto(`${base}/w/${w.slug}/skills/mooring-lines?found=${encodeURIComponent("q=kelp&skill=mooring-lines")}`);
    await page.waitForSelector("#av-skill-missing");
    // lint-ok: the strip's results would have arrived by now; its absence is what is checked
    await page.waitForTimeout(400);
    check((await page.locator("#av-find").count()) === 0, "a removed skill's page says it is not there, with no strip of results over it");
    // A skill already read in the pane, then synced away: Enter is its
    // page saying so, and Back is a Desk that has let it go (no old row,
    // no old text).
    const sync = (kept) => agent("/skills/sync", { commit: "2223456789abcdef0123456789abcdef01234567", skills: kept.map((k) => ({ name: k.name, sha256: crypto.createHash("sha256").update(k.body).digest("hex"), body: k.body })) });
    await page.goto(`${base}/w/${w.slug}/search?q=kelp`);
    await page.waitForSelector("#av-desk-r-s-tide-tables");
    await page.click("#av-desk-r-s-tide-tables");
    await until("the skill read in the pane", async () => (await desk(page)).title === "tide-tables" && (await page.locator(".av-desk-pane.is-loading").count()) === 0);
    await sync(skills.slice(1, 2));
    await page.focus("#av-desk-q");
    await page.keyboard.press("Enter");
    await page.waitForSelector("#av-skill-missing");
    await page.goBack();
    await page.waitForSelector("#av-desk-gone");
    await until("the Desk without it", async () => !(await desk(page)).rows.includes("av-desk-r-s-tide-tables") && (await desk(page)).title !== "tide-tables" && (await desk(page)).busy === "false");
    check(/tide-tables is no longer here/.test((await page.locator("#av-desk-gone").innerText()).replace(/\s+/g, " ")), `a skill in the pane, synced away, opened and come back from: the Desk has let it go (${(await desk(page)).rows.join(" ")}; pane ${(await desk(page)).title})`);
    await sync(skills.slice(0, 1));
    // A match in its name alone: marked in the head of its own page too.
    await page.goto(`${base}/w/${w.slug}/skills/tide-tables?found=${encodeURIComponent("q=tide&skill=tide-tables")}`);
    await page.waitForSelector("#av-skill-name mark");
    check((await page.locator("#av-skill-name mark").innerText()) === "tide" && (await page.locator("#av-skill-name").innerText()) === "tide-tables", "on the skill's own page a word found in its name is marked in the head");
    // A found that cannot be read is the plain page.
    const plain = await page.goto(`${base}/w/${w.slug}/skills/tide-tables?found=%00%ff`);
    await page.waitForSelector("#av-skill-body");
    check(plain.status() === 200 && (await page.locator("#av-find").count()) === 0, "an address whose found cannot be read is the skill's plain page, not the server's error page");
    await page.goto(`${base}/w/${w.slug}/search`);
    await page.waitForSelector("#av-desk");
    await page.fill("#av-desk-q", "mooring");
    await page.waitForSelector("#av-desk-none");
    check((await chips()).skills === "0", "after a sync without it, a removed skill is not found");

    // Log out: nothing of the person's searches is left on the browser.
    await page.fill("#av-desk-q", "crop");
    await until("crop's rows", async () => (await desk(page)).rows.length === 3 && (await desk(page)).busy === "false");
    await page.keyboard.press("Escape");
    await page.waitForSelector("#av-desk", { state: "detached" });
    await until("the search kept", async () => (await keys()).length === 1);
    await page.click("#account-button");
    await page.click("#account-logout");
    await page.waitForSelector("#signin-email");
    check((await keys()).length === 0, "Log out takes the recent searches off the browser: the next person to sign in does not see them");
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
      const small = await p.evaluate(() =>
        [...document.querySelectorAll("#av-desk-unread, .av-desk-step, #av-desk-open")]
          .filter((e) => e.getBoundingClientRect().width > 0)
          .map((e) => [e.id, Math.round(e.getBoundingClientRect().width), Math.round(e.getBoundingClientRect().height)])
          .filter(([, w0, h]) => w0 < 44 || h < 44),
      );
      check(small.length === 0, `${width}: the pane's back, its stepper arrows and Open are 44px to a finger (${JSON.stringify(small)})`);
      const head = await p.evaluate(() => {
        const t = document.getElementById("av-desk-title");
        return { clipped: t.scrollHeight > t.clientHeight + 1 || t.scrollWidth > t.clientWidth + 1, tag: document.querySelector(".av-desk-head-tag").innerText };
      });
      check(!head.clipped, `${width}: the pane's title is whole (${head.tag})`);
      // The browser's Back from the second step is the results, not out of the Desk.
      await p.goBack();
      await until("the first step", async () => (await listShown()) && !(await paneShown()));
      check((await p.locator("#av-desk").count()) === 1 && (await p.inputValue("#av-desk-q")) === "crop", `${width}: the browser's Back from the pane is the results, as they were`);
      // Another row read, then Back: that row is the one selected.
      const second = await p.locator(".av-desk-hit").nth(1).getAttribute("id");
      await p.locator(".av-desk-hit").nth(1).click();
      await until("the second step", async () => (await paneShown()) && !(await listShown()));
      await p.goBack();
      await until("the first step", async () => (await listShown()) && !(await paneShown()));
      await until("the row just read selected", async () => (await desk(p)).selected === second);
      check((await p.locator("#av-desk").count()) === 1, `${width}: Back from the pane leaves the row just read selected`);
      const filters = await p.evaluate(() => [...document.querySelectorAll(".av-desk-filters .av-desk-chip, .av-desk-filters select")].filter((e) => e.getBoundingClientRect().width > 0).map((e) => Math.round(e.getBoundingClientRect().height)));
      check(filters.length >= 4 && filters.every((h) => h >= 44), `${width}: the filter chips and menus are 44px to a finger (${filters.join(", ")})`);
      const count = (await p.locator("#av-desk-count").innerText()).trim();
      check(/^\d+ results? · \d+ messages?$/.test(count), `${width}: the count is one short line (${count})`);
      const clear = await p.locator("#av-desk-clear").evaluate((e) => [e.getBoundingClientRect().width, e.getBoundingClientRect().height]);
      check(clear[0] >= 44 && clear[1] >= 44, `${width}: the clear button is 44px to a finger`);
      await p.locator(".av-desk-hit").first().click();
      await until("the second step", async () => (await paneShown()) && !(await listShown()));
      await p.click("#av-desk-unread");
      await until("the first step", async () => (await listShown()) && !(await paneShown()));
      check((await p.inputValue("#av-desk-q")) === "crop", `${width}: the pane's own back is the results too`);
      await p.locator(".av-desk-hit").first().click();
      await until("the second step", paneShown);
      await p.click("#av-desk-open");
      await p.waitForSelector("#av-find");
      check(await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), `${width}: Open thread is the thread, its strip within the screen`);
      const strips = await p.evaluate(() => [...document.querySelectorAll("#av-find .av-find-step, #av-find .av-find-x")].map((e) => Math.min(e.getBoundingClientRect().width, e.getBoundingClientRect().height)));
      check(strips.length > 0 && strips.every((n) => n >= 44), `${width}: the strip's buttons are 44px to a finger (${strips.join(", ")})`);
      await shoot(p, `phone-${width}-03-thread`);
      // The thread list's head: the view's name whole; under 360px its own
      // magnifier gives way to the slim bar's.
      await p.goto(`${base}/w/${w.slug}`);
      await p.waitForSelector("#av-threads-view");
      const listHead = await p.evaluate(() => {
        const name = document.querySelector("#av-threads-view");
        const cut = [name, ...name.querySelectorAll("*")].some((e) => e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).overflow !== "visible");
        const door = document.getElementById("av-threads-search");
        return { cut, door: !!door && door.getBoundingClientRect().width > 0, words: name.innerText.trim() };
      });
      check(!listHead.cut && listHead.door === (width >= 360) && (await p.locator("#slim-search").count()) === 1, `${width}: the list's head does not cut the view's name (${listHead.words}); its magnifier ${listHead.door ? "shown" : "left to the slim bar"}`);
      // A doc opened from the Desk: its strip says which result it is.
      await p.goto(`${base}/w/${w.slug}/search?q=crop`);
      await p.waitForSelector(`#av-desk-r-d-${doc}`);
      await p.click(`#av-desk-r-d-${doc}`);
      await until("the second step", paneShown);
      await p.click("#av-desk-open");
      await p.waitForSelector("#av-find.is-doc");
      const docStrip = await p.evaluate(() => {
        const r = document.querySelector("#av-find .av-find-result .av-find-quiet");
        return { shown: !!r && r.getBoundingClientRect().width > 0, words: r?.innerText, fits: document.documentElement.scrollWidth <= window.innerWidth && [...document.querySelectorAll("#av-find *")].every((e) => e.getBoundingClientRect().right <= window.innerWidth + 1) };
      });
      check(docStrip.shown && /Result \d of 3/.test(docStrip.words) && docStrip.fits, `${width}: a doc's strip says which result it is, within the screen (${docStrip.words})`);
      await shoot(p, `phone-${width}-04-doc`);
      // A skill: tapped, the second step; opened, its page with the
      // strip; the browser's Back, the Desk again.
      await p.goto(`${base}/w/${w.slug}/search?q=tide`);
      await p.waitForSelector("#av-desk-r-s-tide-tables");
      check(await fits(), `${width}: the four chips and a skill's row fit the screen`);
      await p.click("#av-desk-r-s-tide-tables");
      await until("the second step", async () => (await paneShown()) && !(await listShown()));
      await p.waitForSelector("#av-desk-lead");
      const skillHead = await p.evaluate(() => {
        const t = document.getElementById("av-desk-title");
        const open = document.getElementById("av-desk-open").getBoundingClientRect();
        return { clipped: t.scrollWidth > t.clientWidth + 1, tag: document.querySelector(".av-desk-head-tag").innerText, open: [Math.round(open.width), Math.round(open.height)] };
      });
      check((await fits()) && !skillHead.clipped && skillHead.open[1] >= 44, `${width}: a skill in the second step: its name whole, ${skillHead.tag}, Open in Skills to a finger (${skillHead.open.join("x")})`);
      await shoot(p, `phone-${width}-05-skill`);
      await p.click("#av-desk-open");
      await p.waitForSelector("#av-find");
      await p.waitForSelector("#av-skill-body");
      const skillStrip = await p.evaluate(() => ({ fits: document.documentElement.scrollWidth <= window.innerWidth && [...document.querySelectorAll("#av-find *")].every((e) => e.getBoundingClientRect().right <= window.innerWidth + 1), words: document.querySelector("#av-find .av-find-result .av-find-quiet")?.innerText }));
      await until("which result", async () => /Result 1 of 2/.test(await p.locator("#av-find").innerText()));
      check(skillStrip.fits, `${width}: the skill's page with its strip, within the screen`);
      await shoot(p, `phone-${width}-06-skill-page`);
      await p.goBack();
      await p.waitForSelector("#av-desk");
      await until("the Desk again, on the skill", async () => (await p.evaluate(() => document.getElementById("av-desk-title")?.innerText)) === "tide-tables" && (await paneShown()));
      await p.goBack();
      await until("the results", async () => (await listShown()) && !(await paneShown()));
      check(true, `${width}: Back from the skill is the Desk reading it; Back again, the results`);
      // The first row is selected before it is tapped (its pane read
      // while hidden): tapped, the pane opens at the match all the same.
      for (const [kind, title] of [
        ["skills", "tide-tables"],
        ["docs", "Hull care"],
        ["threads", "long-thread-of-notes"],
      ]) {
        await p.goto(`${base}/w/${w.slug}/search?q=walrus&in=${kind}`);
        await p.waitForSelector(".av-desk-hit.is-sel");
        await until(`${kind}: the pane read under the results`, async () => (await p.evaluate(() => document.getElementById("av-desk-title")?.textContent)) === title && (await p.locator(".av-desk-pane.is-loading").count()) === 0);
        await p.locator(".av-desk-hit").first().click();
        await until("the second step", paneShown);
        await until(
          `${width}: ${kind}: the match on screen`,
          () =>
            p.evaluate(() => {
              const pane = document.getElementById("av-desk-pane");
              const box = pane.getBoundingClientRect();
              const within = (r) => r.top >= box.top - 1 && r.bottom <= box.bottom + 1;
              const ringed = pane.querySelector(".av-msg.is-found");
              if (ringed) return within(ringed.getBoundingClientRect());
              return [...(CSS.highlights.get("av-found") || [])].some((r) => pane.contains(r.startContainer) && within(r.getBoundingClientRect()));
            }),
          4000,
        );
      }
      check(true, `${width}: the first row tapped opens the pane at its match (a skill, a doc, a thread)`);
      if (width === 320) {
        // The first row's skill, read while its pane was hidden, then
        // synced away: tapped, it is said gone, not shown from memory.
        await p.goto(`${base}/w/${w.slug}/search?q=walrus&in=skills`);
        await p.waitForSelector(".av-desk-hit.is-sel");
        await until("the pane read under the results", async () => (await p.evaluate(() => document.getElementById("av-desk-title")?.textContent)) === "tide-tables" && (await p.locator(".av-desk-pane.is-loading").count()) === 0);
        await agent("/skills/sync", { commit: "3323456789abcdef0123456789abcdef01234567", skills: skills.slice(1, 2).map((k) => ({ name: k.name, sha256: crypto.createHash("sha256").update(k.body).digest("hex"), body: k.body })) });
        await p.locator(".av-desk-hit").first().click();
        await p.waitForSelector("#av-desk-gone");
        await until("the results again, without it", async () => (await listShown()) && !(await paneShown()) && (await p.locator(".av-desk-hit").count()) === 0);
        check(/tide-tables is no longer here/.test((await p.locator("#av-desk-gone").innerText()).replace(/\s+/g, " ")), `${width}: a removed skill's first row tapped: said gone, its old text not shown`);
      }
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
