// The chat smoke (playwright/lanes.txt, lane 1, after test-signin): a
// workspace's page against the real server. An owner and a member of one
// workspace in two browsers (1280 and 390, then swapped) and a third
// account that is a member of nothing; the deployer's key minted in the
// page (Connect agent); the agent driven over its own API with that key
// (fetch). The agent's message live in both browsers; a person's image
// and reaction; a card the member cannot ship and the server refuses
// them, the owner ships, `approved` and `spend`; a release with who
// recorded it; a form answered in the browser and read by the agent; a
// mock grid posted by the agent and reviewed by the member (picked, noted,
// kept across a reload, sent, read by the agent); a long screenshot in
// the viewer (full width, scrolling inside the stage, fitted by the
// toggle, the next image fitted, the page behind still) and as a grid's
// cell (the dock stays put, the ends clear of the arrows and the map);
// the archive card (the chip, checking, ready, the tap, the archived
// thread's head, unarchive; not ready and Archive anyway; no agent
// answering); the list's views and the threads' search; unread and the bell; pin and archive; another workspace's list and
// topics; the unknown page for the stranger and for a thread id that
// names nothing. Dark (the one scheme). It throws on the first thing that
// is wrong.
//
// It runs on a server of its own on a fresh lane database
// (playwright/lib/guard.js):
//
//   bin/check --smokes                  # or --browser: the lane, made fresh
//   PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/test-chat/test.js
//
// The member is made by one INSERT into `memberships` on that lane
// database (psql, as bin/smoke-dbs reaches Postgres): there is no door
// that adds a member until invites (PR 7). The guard has already refused
// any database that is not a fresh lane's. Screenshots go to
// playwright/screenshots/test-chat (or $SHOTS).
const { BASE: base, launch, serverUp, stableBox, stableProp, fieldOk } = require("../lib/browser");
const { frameHolds } = require("../lib/frame");
const { execFileSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const database = process.env.AVELINE_DEV_DATABASE;
const shots = process.env.SHOTS || path.join(__dirname, "..", "screenshots", "test-chat");
fs.mkdirSync(shots, { recursive: true });

function check(ok, what) {
  if (!ok) throw new Error(`FAILED: ${what}`);
  console.log(`  ok  ${what}`);
}

function sql(statement) {
  return execFileSync("psql", ["-qtA", "-d", database, "-c", statement], { encoding: "utf8" }).trim();
}

// A tiny PNG (a 2x2 blue square) for the person's attachment.
const png = path.join(shots, "attach.png");
fs.writeFileSync(
  png,
  Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGNkYPjPwMDAxMDAwMDAAAAZBAEBn8aqTQAAAABJRU5ErkJggg==", "base64"),
);

// A screenshot of a page `width` by `height` (a full page's, when it is
// taller than a screen): numbered bands, so a still shows how far down
// the viewer is.
async function pageShot(browser, width, height) {
  const ctx = await browser.newContext({ viewport: { width, height: Math.min(height, 800) }, colorScheme: "dark" });
  const p = await ctx.newPage();
  const bands = Array.from({ length: Math.ceil(height / 200) }, (_, i) => {
    const h = Math.min(200, height - i * 200);
    return `<div style="box-sizing:border-box;height:${h}px;padding:16px 24px;border-top:2px solid #3a4150;background:${i % 2 ? "#1b1f27" : "#232936"}">Section ${i + 1}: ${i * 200}px down a ${width} by ${height} page</div>`;
  }).join("");
  await p.setContent(`<body style="margin:0;color:#e8eaf0;font:20px/1.4 sans-serif">${bands}</body>`);
  const shot = await p.screenshot({ fullPage: true });
  await ctx.close();
  return shot;
}

// The viewer's stage as it is drawn: its box, the image's, how far it is
// scrolled and how much there is, its mode.
async function stageNow(page) {
  await stableBox(page, ".av-viewer-img");
  return page.evaluate(() => {
    const stage = document.querySelector("#av-viewer-stage");
    const r = stage.getBoundingClientRect();
    const i = stage.querySelector(".av-viewer-img").getBoundingClientRect();
    return {
      mode: stage.dataset.mode,
      left: r.left, top: r.top, width: r.width, height: r.height, bottom: r.bottom,
      img: { left: i.left, top: i.top, width: i.width, height: i.height, bottom: i.bottom },
      scrollTop: stage.scrollTop, scrollHeight: stage.scrollHeight, clientHeight: stage.clientHeight,
    };
  });
}

// What must not move behind or over a scrolling image: the document, the
// thread's log, and the viewer's own controls.
async function around(page, selectors) {
  const boxes = [];
  for (const sel of selectors) boxes.push(`${sel} ${await box(page, sel)}`);
  const scrolls = await page.evaluate(() => [window.scrollY, document.querySelector("#av-log").scrollTop].join(","));
  return `${boxes.join(" | ")} | ${scrolls}`;
}

const scrolledTo = (page, holds, what, arg = null) =>
  page.waitForFunction(holds, arg, { timeout: 8000 }).catch(() => {
    throw new Error(`FAILED: waited for ${what}`);
  });

// A long screenshot in the viewer (docs/client.md, "The image viewer"),
// as `reader` sees it: `ids` are a full page's shot (`w` by `h`) and an
// ordinary one, one after the other in the thread.
async function longShotWalk(reader, tag, [tallId, plainId], [w, h]) {
  const narrow = reader.viewportSize().width < 600;
  await reader.waitForSelector(`#av-thumb-${tallId}`, { timeout: 8000 });
  await reader.click(`#av-thumb-${tallId}`);
  await reader.waitForSelector('#av-viewer-stage[data-mode="full"]');
  const still = ["#av-viewer-mode", "#av-viewer-x", "#av-viewer-count", "#av-viewer-next", ".av-viewer-frame"];
  const before = await around(reader, still);
  const opened = await stageNow(reader);
  const fullWidth = Math.min(w, opened.width);
  // The rule (Viewer.sizing): fitted it would be under half that width.
  check((w * opened.height) / h < fullWidth / 2, `(fitted, the long shot would be ${Math.round((w * opened.height) / h)}px wide of ${fullWidth})`);
  check(Math.abs(opened.img.width - fullWidth) <= 1, `a long screenshot opens at its full width (${Math.round(opened.img.width)}px in a ${Math.round(opened.width)}px stage)`);
  check(Math.abs(opened.img.height - (fullWidth * h) / w) <= 1 && opened.scrollHeight > opened.clientHeight, `and the stage scrolls (${opened.scrollHeight}px in ${opened.clientHeight}px)`);
  check(opened.scrollTop === 0 && Math.abs(opened.img.top - opened.top) <= 1, "from its top");
  check((await reader.getAttribute("#av-viewer-mode", "aria-pressed")) === "true" && (await reader.getAttribute("#av-viewer-mode", "aria-disabled")) === "false", "the toggle says full width is on");
  check((await reader.locator(".av-viewer-pos-thumb").isVisible()), "a thumb says there is more below");
  await shoot(reader, `${tag}-09d-long-top`);
  // The wheel scrolls the image, in the stage.
  await reader.mouse.move(opened.left + opened.width / 2, opened.top + opened.height / 2);
  await reader.mouse.wheel(0, 500);
  await scrolledTo(reader, () => document.querySelector("#av-viewer-stage").scrollTop >= 400, "the wheel to scroll the image");
  check(true, "the wheel scrolls the image");
  // The keys, with the focus on the dialog: End, Home, PageDown, Space.
  await reader.keyboard.press("End");
  await scrolledTo(reader, () => { const s = document.querySelector("#av-viewer-stage"); return Math.abs(s.scrollTop + s.clientHeight - s.scrollHeight) <= 1; }, "End to reach the bottom");
  const ended = await stageNow(reader);
  check(Math.abs(ended.img.bottom - ended.bottom) <= 1, "End reaches the image's last line, at the stage's foot");
  await shoot(reader, `${tag}-09e-long-bottom`);
  await reader.keyboard.press("Home");
  await scrolledTo(reader, () => document.querySelector("#av-viewer-stage").scrollTop === 0, "Home to reach the top");
  await reader.keyboard.press("PageDown");
  await scrolledTo(reader, () => document.querySelector("#av-viewer-stage").scrollTop > 100, "PageDown to scroll");
  const paged = (await stageNow(reader)).scrollTop;
  await reader.keyboard.press("Space");
  await reader.waitForFunction((was) => document.querySelector("#av-viewer-stage").scrollTop > was, paged, { timeout: 8000 });
  check(true, "Home, PageDown and Space scroll it from the dialog");
  // Tab reaches the stage after the bar; there the browser scrolls it.
  await reader.focus("#av-viewer-x");
  await reader.keyboard.press("Tab");
  await reader.waitForFunction(() => document.activeElement?.id === "av-viewer-stage");
  check((await reader.getAttribute("#av-viewer-stage", "aria-label")) === "The image at full width: it scrolls", "the scrolling stage takes the focus and says what it is");
  await reader.keyboard.press("Home");
  await scrolledTo(reader, () => document.querySelector("#av-viewer-stage").scrollTop === 0, "Home on the stage to reach the top");
  // (The browser glides there: the next key once it has come to rest.)
  await stableProp(reader, "#av-viewer-stage", "scrollTop");
  await reader.keyboard.press("PageDown");
  await scrolledTo(reader, () => document.querySelector("#av-viewer-stage").scrollTop > 100, "PageDown on the stage to scroll");
  const once = await stableProp(reader, "#av-viewer-stage", "scrollTop");
  check(once < opened.clientHeight, `a key on the focused stage scrolls once, not twice (${Math.round(once)}px of a ${opened.clientHeight}px screen)`);
  check((await around(reader, still)) === before, "nothing else moved: the bar, the arrows, the stage's frame, the thread behind");
  // The toggle fits it; F brings full width back.
  await reader.click("#av-viewer-mode");
  await reader.waitForSelector('#av-viewer-stage[data-mode="fit"]');
  const fit = await stageNow(reader);
  check(fit.img.height <= fit.height + 1 && fit.img.top >= fit.top - 1 && fit.scrollTop === 0, `the toggle fits it whole in the stage (${Math.round(fit.img.width)} by ${Math.round(fit.img.height)}px)`);
  check((await reader.getAttribute("#av-viewer-mode", "aria-pressed")) === "false", "and says so");
  check((await around(reader, still)) === before, "the toggle moved nothing but the image");
  await shoot(reader, `${tag}-09f-long-fitted`);
  // The next image opens as the rule says: fitted, with nothing to choose.
  await reader.keyboard.press("ArrowRight");
  await reader.waitForFunction((id) => document.querySelector(".av-viewer-img")?.getAttribute("src")?.endsWith(`/files/${id}`), plainId);
  await reader.waitForSelector('#av-viewer-stage[data-mode="fit"]');
  const plain = await stageNow(reader);
  check(plain.scrollHeight <= plain.clientHeight && plain.img.height <= plain.height + 1, "the next image, an ordinary one, opens fitted");
  check((await reader.getAttribute("#av-viewer-mode", "aria-disabled")) === "true" && (await box(reader, "#av-viewer-mode")) === before.split(" | ")[0].replace("#av-viewer-mode ", ""), "its toggle has nothing to choose, in the same box");
  await reader.keyboard.press("f");
  await reader.keyboard.press("PageDown");
  await reader.keyboard.press("ArrowLeft");
  // Back on the long one: the mode chosen for it is gone, the rule's again, from the top.
  await reader.waitForFunction((id) => document.querySelector(".av-viewer-img")?.getAttribute("src")?.endsWith(`/files/${id}`), tallId);
  await reader.waitForSelector('#av-viewer-stage[data-mode="full"]');
  check((await stageNow(reader)).scrollTop === 0, "back on the long one, it is at full width again, from its top");
  await reader.keyboard.press("f");
  await reader.waitForSelector('#av-viewer-stage[data-mode="fit"]');
  await reader.keyboard.press("f");
  await reader.waitForSelector('#av-viewer-stage[data-mode="full"]');
  check(true, "F fits it and brings full width back");
  if (narrow) {
    // A finger: a drag up the image scrolls it (the browser's own scroll).
    const client = await reader.context().newCDPSession(reader);
    const x = Math.round(opened.left + opened.width / 2);
    await client.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x, y: 600 }] });
    for (const y of [560, 500, 420, 340, 260]) await client.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x, y }] });
    await client.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
    await scrolledTo(reader, () => document.querySelector("#av-viewer-stage").scrollTop > 100, "a touch drag to scroll the image");
    check(true, "a finger's drag scrolls it");
    await client.detach();
  }
  check((await around(reader, still)) === before, "and still nothing else moved");
  await reader.keyboard.press("Escape");
  await reader.waitForSelector(".av-viewer", { state: "detached" });
}

// A whole variant picked (docs/client.md, "A review of a grid"): the
// member picks one from its name in the thread and takes it back; skims a
// variant's pages and across (a variant that lacks the page: its nearest
// one) with its name in one place; picks it by key and by button, from
// none and from some; mixes in one page and a note; sends; and the agent
// reads one line for the variant, every cell in the structure.
async function wholeWalk(reader, tag, { gridId, files, owner, agent, where }) {
  const [calmHome, , calmSettings, boldSettings] = files;
  const narrow = reader.viewportSize().width < 600;
  const press = (sel) => (narrow ? reader.tap(sel) : reader.click(sel));
  const whole = (value) => reader.waitForFunction((v) => document.querySelector("#av-viewer-whole")?.getAttribute("aria-pressed") === v, value, { timeout: 8000 });
  const bar = (n) => reader.waitForFunction((k) => document.querySelectorAll(".av-viewer-map-cell.is-whole").length === k, n, { timeout: 8000 });
  const line = `#av-review-line-${gridId}`;
  const says = (words) => reader.waitForFunction(([sel, w]) => document.querySelector(sel)?.textContent === w, [line, words], { timeout: 8000 });

  // From the thread.
  const pick = `#av-grid-pick-${gridId}-0`;
  await reader.locator(pick).scrollIntoViewIfNeeded();
  const inThread = ["#av-log .av-grid", pick, line];
  const heights = async () => JSON.stringify(await reader.evaluate((sels) => sels.map((sel) => document.querySelector(sel).getBoundingClientRect()).map((b) => [b.height, b.top].map(Math.round)), inThread));
  const still = await heights();
  check((await reader.textContent(pick)) === "Pick all 2", "over a variant's column in the thread, under its name: pick all of it");
  await press(pick);
  await says("Review in progress: 1 variant picked");
  check((await reader.textContent(pick)) === "Picked" && (await reader.locator(`.av-grid:has(#av-thumb-${calmHome}) .av-grid-thumb.is-picked`).count()) === 2, "picked there, it says so on the name and on both its thumbnails");
  check((await heights()) === still, "and nothing in the thread moved");
  await shoot(reader, `${tag}-09d-picked-in-thread`);
  await press(pick);
  await says("Pick one here, or open a mock to leave a note");
  check(true, "a second press takes it back");

  // Skimming: the name holds still.
  await press(`#av-thumb-${calmHome}`);
  await where(reader, "Calm \u00b7 Home");
  const held = [".av-viewer-name-page", "#av-viewer-whole", "#av-viewer-pick", "#av-viewer-note", "#av-viewer-tray", ".av-viewer-frame", "#av-viewer-mode"];
  const tops = async () => JSON.stringify(await reader.evaluate((sels) => sels.map((sel) => { const b = document.querySelector(sel).getBoundingClientRect(); return sel === ".av-viewer-name-page" ? [b.top, b.height] : [b.left, b.top, b.width, b.height]; }), held));
  const before = await tops();
  const name = await box(reader, ".av-viewer-name-variant");
  const size = await reader.evaluate(() => parseFloat(getComputedStyle(document.querySelector(".av-viewer-name-variant")).fontSize));
  check(size >= 20, `the variant's name is the bar's largest words (${size}px)`);
  await reader.keyboard.press("ArrowDown");
  await where(reader, "Calm \u00b7 Settings");
  check((await box(reader, ".av-viewer-name-variant")) === name, "down its pages, the variant's name does not move");
  await reader.keyboard.press("ArrowRight");
  await where(reader, "Bold \u00b7 Settings");
  await reader.keyboard.press("ArrowRight");
  await where(reader, "Paper \u00b7 Home");
  check(true, "across to a variant that lacks this page: its nearest one");
  check((await reader.textContent(".av-pick-whole-state")) === "1 page" && (await reader.getAttribute("#av-viewer-pick", "aria-disabled")) === "true", "a variant of one page offers one pick");
  check((await tops()) === before, "and nothing of the bar, the dock or the stage moved on the way");
  await reader.keyboard.press("ArrowLeft");
  await where(reader, "Bold \u00b7 Home");
  await reader.keyboard.press("ArrowLeft");
  await where(reader, "Calm \u00b7 Home");

  // By key, then by button; from none, from some, and back.
  await reader.keyboard.press("p");
  await whole("true");
  await bar(2);
  check((await reader.getAttribute("#av-viewer-pick", "aria-pressed")) === "true", "P picks the whole variant: its bar on the map, this page with it");
  await reader.keyboard.press("p");
  await whole("false");
  await bar(0);
  check(true, "P again clears its picks");
  await reader.keyboard.down("p");
  await whole("true");
  for (let i = 0; i < 3; i++) await reader.keyboard.down("p");
  await reader.keyboard.up("p");
  check((await reader.getAttribute("#av-viewer-whole", "aria-pressed")) === "true", "held down, P is one press: its repeats change nothing");
  await reader.keyboard.press("p");
  await whole("false");
  await reader.keyboard.press("Shift+P");
  await whole("mixed");
  check((await reader.textContent(".av-pick-whole-state")) === "1 of 2 pages picked", "with just this page picked, the large button says how many");
  await press("#av-viewer-whole");
  await whole("true");
  check((await reader.textContent(".av-pick-whole-line")) === "Calm\u00a0picked", "a press then picks the rest");
  check((await tops()) === before, "in every state each button keeps its box");
  await shoot(reader, `${tag}-09e-variant-picked`);

  // On a phone the map is small until it is tapped; a cell tapped goes there.
  if (narrow) {
    const small = await stableBox(reader, "#av-viewer-map");
    check(small.width <= 48 && small.height <= 48, `the map takes ${Math.round(small.width)} by ${Math.round(small.height)} of the phone's mock`);
    await reader.tap("#av-viewer-map-open");
    await reader.waitForSelector("#av-viewer-map.is-open");
    const cell = await stableBox(reader, "#av-viewer-map .av-viewer-map-cell.is-on");
    check(cell.width >= 24 && cell.height >= 24, "tapped, its cells are a finger's size");
    await reader.tap(".av-viewer-map-away");
    await reader.waitForSelector("#av-viewer-map:not(.is-open)");
    check((await reader.locator(".av-viewer").count()) === 1, "a tap beside it puts it back, and the viewer stays");
    await reader.tap("#av-viewer-map-open");
    await reader.waitForSelector("#av-viewer-map.is-open");
    await reader.keyboard.press("Escape");
    await reader.waitForSelector("#av-viewer-map:not(.is-open)");
    check((await reader.locator(".av-viewer").count()) === 1, "and so does Escape");
    // On its side: the rows as tall as this grid's own pages leave room
    // for, and the small map clear of the right arrow.
    const upright = reader.viewportSize();
    await reader.setViewportSize({ width: 844, height: 390 });
    const aside = await stableBox(reader, "#av-viewer-map-open");
    const arrow = await stableBox(reader, "#av-viewer-next");
    check(aside.x + aside.width <= arrow.x, "on its side the map stands clear of the right arrow");
    await reader.tap("#av-viewer-map-open");
    await reader.waitForSelector("#av-viewer-map.is-open");
    const row = await stableBox(reader, "#av-viewer-map .av-viewer-map-cell.is-on");
    check(row.height >= 24, `there too a cell is a finger's size (${Math.round(row.width)} by ${Math.round(row.height)})`);
    // Back is the viewer's, as it is with the tray open: it closes whole.
    await reader.goBack();
    await reader.waitForSelector(".av-viewer", { state: "detached" });
    await reader.setViewportSize(upright);
    await press(`#av-thumb-${calmHome}`);
    await where(reader, "Calm \u00b7 Home");
    check((await reader.locator("#av-viewer-map.is-open").count()) === 0, "Back closes the viewer, the map with it");
    await reader.tap("#av-viewer-map-open");
    await reader.tap('#av-viewer-map [aria-label^="Bold, Settings"]');
    await reader.waitForSelector("#av-viewer-map:not(.is-open)");
  } else {
    await reader.click('#av-viewer-map [aria-label^="Bold, Settings"]');
  }
  await where(reader, "Bold \u00b7 Settings");

  // Mixed: one page of another, and a note on a page of the whole one.
  await press("#av-viewer-pick");
  await reader.waitForFunction(() => document.querySelector("#av-viewer-pick")?.getAttribute("aria-pressed") === "true");
  await reader.keyboard.press("ArrowLeft");
  await where(reader, "Calm \u00b7 Settings");
  await reader.fill("#av-viewer-note", "Keep this list");
  await reader.press("#av-viewer-note", "Enter");
  check((await reader.textContent(".av-review-count")) === "3", "the tray's button counts its rows: the variant, the page, the note");
  await press("#av-viewer-tray");
  await reader.waitForSelector("#av-review-tray");
  const rows = await reader.locator("#av-review-tray .av-review-row-go").allInnerTexts();
  check(
    rows.length === 3 && /^Calm, all 2 pages\s+Picked$/.test(rows[0]) && /^Calm \u00b7 Settings\s+Keep this list$/.test(rows[1]) && /^Bold \u00b7 Settings\s+Picked$/.test(rows[2]),
    "the tray: the whole variant one row, its noted page with the note, the single page its own",
  );
  check((await reader.textContent(".av-review-tray-tally")) === "1 variant and 1 page picked, 1 note", "and its tally says the same");
  await shoot(reader, `${tag}-09f-variant-tray`);
  await press("#av-tray-send");
  await reader.waitForSelector(".av-viewer", { state: "detached", timeout: 8000 });

  // What the agent reads, and what everyone sees.
  let heard;
  await until("the second review in the agent's inbox", async () => {
    heard = (await agent("GET", "/inbox?after=0")).messages.filter((m) => m.review)[1];
    return !!heard;
  });
  check(
    heard.text === `Review of the mocks in message ${gridId}\n1. picked | variant: "Calm" | all 2 pages\n2. picked | cell: "Calm" / "Settings" | note: "Keep this list"\n3. picked | cell: "Bold" / "Settings" | no note`,
    "the agent reads one line for the whole variant, then the noted page and the single one",
  );
  check(
    JSON.stringify(heard.review.items.map((i) => [i.file_id, i.picked, i.note])) === JSON.stringify([[calmHome, true, null], [calmSettings, true, "Keep this list"], [boldSettings, true, null]]),
    "and every cell in the structure, as before",
  );
  check(heard.approval === null && heard.kind === "text", "a message, and no approval");
  const row = `#av-review-item-${heard.id}-all-0`;
  await owner.waitForSelector(row, { timeout: 8000 });
  check(/^Calm, all 2 pages\s+Picked$/.test(await owner.locator(row).innerText()), "the owner's page shows the variant as one row");
  await owner.click(row);
  await where(owner, "Calm \u00b7 Home");
  await owner.keyboard.press("Escape");
  await owner.waitForSelector(".av-viewer", { state: "detached" });
  await owner.waitForFunction((sel) => `#${document.activeElement?.id}` === sel, row);
  check(true, "which opens on its first page, and takes the focus back");
}

// A grid that asks only for a look (docs/client.md, "A grid that only
// shows"): a before and an after. Nothing picks: no control in the thread
// or the viewer, no key. Until a note is written nothing asks to be sent;
// a note written is sent as notes, and the agent reads the same `review`
// shape with nothing picked and words that say neither picked nor not. A
// pick sent anyway (another client) is refused, and the pick grid in the
// same thread is as it was.
async function lookWalk(reader, tag, { gridId, files, pickGridId, owner, agent, post, where, me }) {
  const [, afterDesktop, , afterPhone] = files;
  const line = `#av-review-line-${gridId}`;
  const says = (words) => reader.waitForFunction(([sel, w]) => document.querySelector(sel)?.textContent === w, [line, words], { timeout: 8000 });
  const table = `.av-grid:has(#av-thumb-${afterDesktop})`;
  const wayIn = "Open one to look closer or leave a note";

  await reader.waitForSelector(line, { timeout: 8000 });
  check((await reader.textContent(line)) === wayIn, "a look grid's foot says only what is true of it");
  check((await reader.locator(`${table} .av-grid-pick`).count()) === 0 && (await reader.locator(`${table} .av-grid-name`).count()) === 2, "no pick stands over its variants' names");
  check((await reader.locator(`#av-grid-pick-${pickGridId}-0`).count()) === 1, "the pick grid above it keeps its picks");
  check(!/pick/i.test(await reader.locator(`[data-msg-id="${gridId}"]`).innerText()), "and its card says nothing of picking");
  await reader.locator(line).scrollIntoViewIfNeeded();
  await shoot(reader, `${tag}-09h-look-card`);

  await reader.click(`#av-thumb-${afterDesktop}`);
  await reader.waitForSelector("#av-viewer-note");
  await where(reader, "After \u00b7 Desktop");
  check((await reader.locator("#av-viewer-whole, #av-viewer-pick, .av-viewer-dock .av-pick-circle").count()) === 0, "in the viewer there is the note and no pick");
  check(!(await reader.locator("#av-viewer-tray").isVisible()), "with no note written nothing offers to send");
  const boxes = async () => (await box(reader, "#av-viewer-note")) + " " + (await box(reader, ".av-viewer-frame"));
  const before = await boxes();
  await reader.keyboard.press("p");
  await reader.keyboard.press("Shift+P");
  await reader.keyboard.press("ArrowDown");
  await where(reader, "After \u00b7 Phone");
  check((await reader.locator(".av-viewer-map-cell.is-picked, .av-viewer-map-cell.is-whole").count()) === 0, "P and Shift+P pick nothing there (the arrows still move)");
  check((await reader.evaluate(() => Object.keys(localStorage).filter((k) => k.startsWith("av-review-")).length)) === 0, "and leave no draft");
  await reader.fill("#av-viewer-note", "The x is hard to hit");
  await reader.locator("#av-viewer-note").blur();
  await reader.waitForFunction(() => getComputedStyle(document.querySelector("#av-viewer-tray")).visibility === "visible");
  check((await boxes()) === before, "a note written brings the tray's button, and nothing moves");
  check((await reader.locator(".av-viewer-map-cell.has-note").count()) === 1, "the mini-map marks the note");
  await shoot(reader, `${tag}-09i-look-note`);
  await reader.keyboard.press("Escape");
  await reader.waitForSelector(".av-viewer", { state: "detached" });
  await says("1 note, not sent yet");
  check(true, "with the viewer closed the foot says a note is not sent yet");
  await reader.click(line);
  await reader.waitForSelector("#av-review-tray");
  check((await reader.textContent(".av-review-tray-title")) === "Your notes" && (await reader.textContent("#av-tray-send")) === "Send notes", "the tray is Your notes, and sends with Send notes");
  check(!/pick|review/i.test(await reader.locator("#av-review-tray").innerText()), "with no word of a pick or a review");
  await shoot(reader, `${tag}-09j-look-tray`);
  await reader.click("#av-tray-send");
  const sent = `.av-review-msg:has-text("Notes on the pictures")`;
  for (const [p, name] of [[reader, "member"], [owner, "owner"]]) {
    await p.waitForSelector(sent, { timeout: 8000 });
    const words = await p.locator(sent).innerText();
    check(/After \u00b7 Phone/.test(words) && /The x is hard to hit/.test(words) && !/Picked/.test(words), `the notes land on the ${name}'s page, with no Picked mark`);
  }
  await reader.waitForSelector(".av-viewer", { state: "detached" });
  await says(wayIn);
  check(true, "sent, the foot is the way in again");
  await shoot(reader, `${tag}-09k-look-sent`);

  const heard = (await agent("GET", "/inbox?after=0")).messages.filter((m) => m.review && m.review.grid_message_id === gridId);
  check(heard.length === 1 && heard[0].text === `Notes on the pictures in message ${gridId}\n1. cell: "After" / "Phone" | note: "The x is hard to hit"`, "the agent reads the notes in words that say neither picked nor not picked");
  check(
    JSON.stringify(heard[0].review) ===
      JSON.stringify({ grid_message_id: gridId, items: [{ variant: 1, page: 1, variant_name: "After", page_name: "Phone", file_id: afterPhone, picked: false, note: "The x is hard to hit" }], comment: null }),
    "and the same review shape as any, nothing picked",
  );

  // A comment alone, its note removed since: the tray's button stays, the only way back to it.
  await reader.click(`#av-thumb-${afterDesktop}`);
  await reader.waitForSelector("#av-viewer-note");
  await reader.fill("#av-viewer-note", "Soon gone");
  await reader.locator("#av-viewer-note").blur();
  await reader.click("#av-viewer-tray");
  await reader.waitForSelector("#av-review-tray");
  await reader.fill("#av-tray-comment", "Good to go.");
  await reader.click(`#av-tray-clear-${afterDesktop}`);
  await reader.click("#av-tray-x");
  await reader.waitForSelector("#av-review-tray", { state: "detached" });
  check((await reader.locator("#av-viewer-tray").isVisible()) && (await reader.getAttribute("#av-viewer-tray", "aria-label")) === "Your notes: a comment", "a comment left alone keeps the way back to the tray");
  await reader.click("#av-viewer-tray");
  await reader.waitForSelector("#av-review-tray");
  check((await reader.inputValue("#av-tray-comment")) === "Good to go.", "which opens on it");
  await reader.click("#av-tray-discard");
  await reader.waitForSelector("#av-review-tray", { state: "detached" });
  await reader.waitForFunction(() => getComputedStyle(document.querySelector("#av-viewer-tray")).visibility === "hidden");
  check(true, "discarded, nothing offers to send again");
  await reader.keyboard.press("Escape");
  await reader.waitForSelector(".av-viewer", { state: "detached" });

  // A kept draft of picks alone (an older copy, another program's) is forgotten by this browser.
  const kept = `av-review-${me}-${gridId}`;
  await reader.evaluate(([k, a]) => localStorage.setItem(k, JSON.stringify({ v: 1, marks: [{ image: a, picked: true, note: "" }], comment: "", id: "" })), [kept, afterDesktop]);
  await reader.reload();
  await reader.waitForSelector(line, { timeout: 8000 });
  await reader.waitForFunction((k) => localStorage.getItem(k) === null, kept, { timeout: 8000 });
  check((await reader.textContent(line)) === wayIn, "a kept draft of picks alone is forgotten: the key is cleared and the foot is the way in");

  // Another client sends a pick all the same.
  for (const [items, what] of [
    [[{ image_id: afterDesktop, picked: true }], "a pick"],
    [[{ image_id: afterDesktop, picked: true, note: "And a note" }], "a pick with a note"],
    [[{ image_id: afterDesktop, note: "Fine" }, { image_id: afterPhone, picked: true }], "a pick after a note"],
  ]) {
    const res = await post({ items });
    check(res.status === 422 && /this grid asks for no pick/.test(res.body), `${what} sent for a look grid is refused in words`);
  }
  const still = (await agent("GET", "/inbox?after=0")).messages.filter((m) => m.review && m.review.grid_message_id === gridId);
  check(still.length === 1 && (await owner.locator(sent).count()) === 1, "and nothing of it is written or shown");
}

// A long cell of a grid under review: it scrolls over the dock, which
// stays put; its ends stand clear of the grid's arrows and map; Up and
// Down are still the grid's. `ids`: the long cell, and a longish one (780
// by 2200) that a phone fits.
async function longCellWalk(reader, tag, [tallId, longishId]) {
  const narrow = reader.viewportSize().width < 600;
  await reader.waitForSelector(`#av-thumb-${tallId}`, { timeout: 8000 });
  await reader.click(`#av-thumb-${tallId}`);
  await reader.waitForSelector('#av-viewer-stage.in-grid[data-mode="full"]');
  const still = ["#av-viewer-whole", "#av-viewer-note", "#av-viewer-tray", ".av-viewer-dock", "#av-viewer-map", "#av-viewer-up", "#av-viewer-down", "#av-viewer-mode", ".av-viewer-frame"];
  check((await reader.locator("#av-viewer-pick").count()) === 0, "a grid of one page offers one pick, not two that do the same");
  const before = await around(reader, still);
  // Over the image's column: is `sel` clear of it, above or below?
  const clear = (sel, side) =>
    reader.evaluate(([s, where]) => {
      const el = document.querySelector(s).getBoundingClientRect();
      const img = document.querySelector(".av-viewer-img").getBoundingClientRect();
      if (el.right <= img.left || el.left >= img.right) return true;
      return where === "above" ? el.bottom <= img.top + 1 : el.top >= img.bottom - 1;
    }, [sel, side]);
  const top = await stageNow(reader);
  check(top.scrollHeight > top.clientHeight, "a long cell of a grid opens at full width and scrolls");
  check(await clear("#av-viewer-up", "above"), "at its top, the image's first line is clear of the up arrow");
  await shoot(reader, `${tag}-09g-long-cell`);
  await reader.keyboard.press("End");
  await scrolledTo(reader, () => { const s = document.querySelector("#av-viewer-stage"); return s.scrollTop > 0 && Math.abs(s.scrollTop + s.clientHeight - s.scrollHeight) <= 1; }, "End to reach the cell's bottom");
  check((await clear("#av-viewer-down", "below")) && (await clear("#av-viewer-map", "below")), "at its foot, the image's last line is clear of the down arrow and the map");
  const foot = (await stageNow(reader)).scrollTop;
  await reader.keyboard.press("ArrowDown");
  await reader.keyboard.press("ArrowUp");
  await reader.keyboard.press("p");
  await reader.waitForFunction(() => document.querySelector("#av-viewer-whole")?.getAttribute("aria-pressed") === "true");
  check((await stageNow(reader)).scrollTop === foot, "Up and Down are the grid's (one page here: nothing moves), never the scroll's");
  check((await around(reader, still)) === before, "the dock (the pick, the note, the tray's button), the map and the arrows stayed put");
  await reader.keyboard.press("p");
  await reader.waitForFunction(() => document.querySelector("#av-viewer-whole")?.getAttribute("aria-pressed") === "false");
  await shoot(reader, `${tag}-09h-long-cell-foot`);
  if (narrow) {
    // The keyboard, on a phone: the dock sits on it, the long cell still
    // scrolls, and the fitted cell beside it stays fitted (its stage is
    // short only while the keyboard is up).
    const visible = (await reader.evaluate(() => window.innerHeight)) - 336;
    await reader.focus("#av-viewer-note");
    await keyboard(reader, visible);
    const dock = await stableBox(reader, ".av-viewer-dock");
    check(Math.round(dock.y + dock.height) === visible, "with the keyboard up, the dock sits on it over a long cell");
    const up = await stageNow(reader);
    check(up.mode === "full" && up.scrollHeight > up.clientHeight && Math.round(up.bottom) < visible, "and the cell still scrolls above it");
    await shoot(reader, `${tag}-09i-long-cell-keyboard`);
    // The arrows are away while the note is written: the field is left first.
    await reader.press("#av-viewer-note", "Enter");
    await reader.waitForSelector(".av-viewer.is-noting", { state: "detached" });
    // The scroll place across a note: the stage is taller for a moment as
    // the field takes the focus (the bar gone, the keyboard not yet up),
    // which clamps a scroll near the end. Left, the cell is where it was.
    await keyboard(reader, null);
    await scrolledTo(reader, (at) => Math.abs(document.querySelector("#av-viewer-stage").scrollTop - at) <= 1, "the cell to be back at its very end", foot);
    check(Math.abs((await stageNow(reader)).scrollTop - foot) <= 1, "a note written at a long cell's very end leaves it at its end");
    // Near the end, and dragged while writing: back where it was, moved by the drag.
    const rowAt = () => reader.evaluate(() => { const s = document.querySelector("#av-viewer-stage"); return Math.round(s.getBoundingClientRect().top - s.querySelector(".av-viewer-img").getBoundingClientRect().top); });
    await reader.evaluate((at) => { document.querySelector("#av-viewer-stage").scrollTop = at; }, foot - 120);
    await scrolledTo(reader, (at) => Math.abs(document.querySelector("#av-viewer-stage").scrollTop - at) <= 1, "the cell to be 120px short of its end", foot - 120);
    const row = await rowAt();
    await reader.focus("#av-viewer-note");
    await reader.waitForSelector(".av-viewer.is-noting");
    await keyboard(reader, visible);
    await until("the band to start at the row that was at the stage's top", async () => Math.abs((await rowAt()) - row) <= 1);
    check(Math.abs((await rowAt()) - row) <= 1, `while the note is written the picture's band starts at the row that was at the top (${row}px down the image)`);
    // A drag while writing, as the stage hears one: by hand (the wheel).
    await reader.mouse.move(reader.viewportSize().width / 2, 60);
    await reader.mouse.wheel(0, -60);
    await until("the drag to be taken", async () => Math.abs((await rowAt()) - (row - 60)) <= 1);
    await reader.press("#av-viewer-note", "Enter");
    await reader.waitForSelector(".av-viewer.is-noting", { state: "detached" });
    await keyboard(reader, null);
    await scrolledTo(reader, (at) => Math.abs(document.querySelector("#av-viewer-stage").scrollTop - at) <= 1, "the cell to be back, less the drag", foot - 180);
    check(Math.abs((await stageNow(reader)).scrollTop - (foot - 180)) <= 1, "left, the cell is where it was, moved by the 60px dragged while writing");
    // One long drag by a finger while writing (real touches, through the
    // browser's own scroll: after the first moves the pointer is cancelled
    // and only touch events go on). All of it counts, not its first seconds.
    const from = foot - 400;
    await reader.evaluate((at) => { document.querySelector("#av-viewer-stage").scrollTop = at; }, from);
    await scrolledTo(reader, (at) => Math.abs(document.querySelector("#av-viewer-stage").scrollTop - at) <= 1, "the cell to be 400px short of its end", from);
    const rowFrom = await rowAt();
    await reader.focus("#av-viewer-note");
    await reader.waitForSelector(".av-viewer.is-noting");
    await keyboard(reader, visible);
    const scrollNow = () => reader.evaluate(() => document.querySelector("#av-viewer-stage").scrollTop);
    await until("the band to be where the cell was", async () => Math.abs((await rowAt()) - rowFrom) <= 1 && Math.abs((await scrollNow()) - rowFrom) <= 1);
    const lasted = await longDrag(reader, { x: reader.viewportSize().width / 2, y: 300, by: -160, ms: 4400 });
    let last = -1;
    await until("the drag's scroll to rest", async () => { const at = await scrollNow(); const still = at === last; last = at; return still; });
    const dragged = Math.round(last - rowFrom);
    check(lasted > 4000 && dragged > 100, `a finger dragged the picture ${dragged}px in one drag of ${Math.round(lasted)}ms while the note was written`);
    await reader.press("#av-viewer-note", "Enter");
    await reader.waitForSelector(".av-viewer.is-noting", { state: "detached" });
    await keyboard(reader, null);
    await scrolledTo(reader, (at) => Math.abs(document.querySelector("#av-viewer-stage").scrollTop - at) <= 1, `the cell to be back, on by the whole ${dragged}px drag`, from + dragged);
    check(Math.abs((await scrollNow()) - (from + dragged)) <= 1, "left, the cell is where it was, moved by the whole of the drag, not its first three seconds");
    await reader.click("#av-viewer-next");
    await reader.waitForFunction((id) => document.querySelector(".av-viewer-img")?.getAttribute("src")?.endsWith(`/files/${id}`), longishId);
    await reader.waitForSelector('#av-viewer-stage[data-mode="fit"]');
    await reader.focus("#av-viewer-note");
    await keyboard(reader, null);
    await keyboard(reader, visible);
    await reader.waitForSelector('.av-viewer.is-noting #av-viewer-stage[data-mode="full"]');
    const short = await stageNow(reader);
    check((780 * short.height) / 2200 < Math.min(780, short.width) / 2, `(over the keyboard the stage is ${Math.round(short.height)}px: a fresh look would open this at full width)`);
    check(short.mode === "full", "while its note is written a fitted cell is at its full width over the keyboard");
    await reader.press("#av-viewer-note", "Enter");
    await reader.waitForSelector(".av-viewer.is-noting", { state: "detached" });
    await reader.waitForSelector('#av-viewer-stage[data-mode="fit"]');
    const left = await stageNow(reader);
    check(left.mode === "fit" && left.img.height <= left.height + 1, "the note left, it is fitted again while the keyboard is still up (the keyboard is no change of size)");
    await keyboard(reader, null);
    check((await stageNow(reader)).mode === "fit", "and when it goes");
    await reader.keyboard.press("Escape");
    await reader.waitForFunction(() => document.activeElement?.id === "av-viewer-root");
  }
  await reader.keyboard.press("Escape");
  await reader.waitForSelector(".av-viewer", { state: "detached" });
}

// The note being written on a phone, measured: the field, what is over
// and beside it, and the picture's room.
function noteNow(page) {
  return page.evaluate(() => {
    const r = (sel) => document.querySelector(sel).getBoundingClientRect();
    const shown = (sel) => { const el = document.querySelector(sel); if (!el) return false; const b = el.getBoundingClientRect(); return b.width > 0 && b.height > 0; };
    const note = document.querySelector("#av-viewer-note");
    const n = r("#av-viewer-note");
    const frame = r(".av-viewer-frame");
    const img = r(".av-viewer-img");
    const done = r("#av-viewer-note-done");
    const cancel = r("#av-viewer-note-cancel");
    return {
      top: n.top, bottom: n.bottom, width: n.width, left: n.left,
      font: parseFloat(getComputedStyle(note).fontSize),
      fits: note.scrollHeight <= note.clientHeight + 1 && note.scrollWidth <= note.clientWidth + 1,
      dockBottom: Math.round(r(".av-viewer-dock").bottom),
      hidden: !shown(".av-viewer-bar") && !shown("#av-viewer-whole") && !shown("#av-viewer-pick") && !shown("#av-viewer-tray") && !shown("#av-viewer-map") && !shown("#av-viewer-next"),
      ways: shown("#av-viewer-note-done") && shown("#av-viewer-note-cancel"),
      above: done.bottom <= n.top && cancel.bottom <= n.top,
      beside: cancel.right <= n.left && done.left >= n.right,
      on: document.querySelector(".av-review-noting-on").textContent,
      room: Math.round(frame.height),
      frameTop: Math.round(frame.top),
      imgTop: Math.round(img.top - frame.top),
      mode: document.querySelector("#av-viewer-stage").dataset.mode,
    };
  });
}

// The note read back at rest on a phone: the words drawn over the field.
function readBack(page) {
  return page.evaluate(() => {
    const read = document.querySelector(".av-review-note-read");
    const cs = getComputedStyle(read);
    return {
      words: read.textContent,
      width: read.getBoundingClientRect().width,
      font: parseFloat(cs.fontSize),
      ellipsis: cs.display === "block" && cs.textOverflow === "ellipsis",
      more: read.scrollWidth > read.clientWidth,
      fieldClear: getComputedStyle(document.querySelector("#av-viewer-note")).color === "rgba(0, 0, 0, 0)",
    };
  });
}

// A phone on its side (667 by 375, touched): the fault was the same there
// (the note 152px between this page's pick and the tray's button, the
// picture 26px high with the keyboard up). At rest the dock is its one
// row; written in, with about 150px left, it is Cancel, the field and
// Done in one row with the picture over it.
async function sidewaysNote(browser, email, url, fileId, tag) {
  const ctx = await browser.newContext({ viewport: { width: 667, height: 375 }, colorScheme: "dark", hasTouch: true, isMobile: true });
  const page = await ctx.newPage();
  await page.goto(`${base}/dev/login-as/${encodeURIComponent(email)}?to=${encodeURIComponent(new URL(url).pathname)}`);
  await page.waitForSelector(`#av-thumb-${fileId}`, { timeout: 8000 });
  await page.click(`#av-thumb-${fileId}`);
  await page.waitForSelector("#av-viewer-note");
  const rest = (await box(page, ".av-viewer-dock")).split(",").map(Number);
  check(rest[3] === 60, `on its side the dock at rest is its one row (${rest[3]}px of 375)`);
  await page.focus("#av-viewer-note");
  await page.waitForSelector(".av-viewer.is-noting");
  const visible = 150;
  await keyboard(page, visible);
  const words = "Too loud: the header shouts over the tabs, and the list under it starts too low.";
  await page.fill("#av-viewer-note", words);
  await page.waitForFunction(() => Math.round(document.querySelector("#av-viewer-note").getBoundingClientRect().height) === 66);
  await until("the stage to end on the note's dock", () =>
    page.evaluate(() => document.querySelector("#av-viewer-stage").dataset.mode === "full" && Math.abs(document.querySelector(".av-viewer-frame").getBoundingClientRect().bottom - document.querySelector(".av-viewer-dock").getBoundingClientRect().top) <= 1),
  );
  const w = await noteNow(page);
  check(w.top >= 0 && Math.round(w.bottom) <= visible && w.dockBottom === visible, `on its side, with the keyboard up, the note is inside the ${visible}px left, its dock on the keyboard (${Math.round(w.top)} to ${Math.round(w.bottom)})`);
  check(w.font >= 16 && w.width > 300, `in ${w.font}px type and ${Math.round(w.width)}px wide`);
  check(w.fits, "two lines of it, every word seen");
  check(w.hidden && w.ways && w.beside, "the dock is one row: Cancel, the field, Done; no bar, pick, tray, map or arrow");
  check(w.room >= 64 && w.frameTop === 0 && w.mode === "full", `the picture has the ${w.room}px over it, at its full width`);
  await shoot(page, `${tag}-09p-note-sideways`);
  await page.click("#av-viewer-note-done");
  await page.waitForSelector(".av-viewer.is-noting", { state: "detached" });
  await keyboard(page, null);
  await until("the dock to be its one row again", async () => (await box(page, ".av-viewer-dock")) === rest.join(","));
  const back = await readBack(page);
  check(back.words === words && back.ellipsis && back.more && back.fieldClear, "left, the note reads back in its line with an ellipsis");
  await ctx.close();
}

// One touch drag, as a finger makes it: real touch events (the browser's
// own input, not synthetic pointer events), `by` px down the screen over
// `ms`, in steady steps, slow at the end so nothing glides on. Answers
// how long it lasted.
async function longDrag(page, { x, y, by, ms }) {
  const cdp = await page.context().newCDPSession(page);
  const steps = Math.round(ms / 100);
  const start = Date.now();
  await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x, y }] });
  for (let i = 1; i <= steps; i += 1) {
    // The drag's pace is what is under test: a move every 100ms for over four seconds.
    await new Promise((r) => setTimeout(r, 100));
    await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x, y: y + (by * i) / steps }] });
  }
  await new Promise((r) => setTimeout(r, 150));
  await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
  const lasted = Date.now() - start;
  await cdp.detach();
  return lasted;
}

// Polls a condition (no fixed sleep): resolves when it holds, throws after 8 s.
async function until(what, holds) {
  const end = Date.now() + 8000;
  while (Date.now() < end) {
    if (await holds()) return;
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error(`FAILED: waited for ${what}`);
}

// Its box once drawn and still (playwright/lib/browser.js: never a box
// taken mid-layout, never a missing element read as "no box").
async function box(page, selector) {
  const b = await stableBox(page, selector);
  return [Math.round(b.x), Math.round(b.y), Math.round(b.width), Math.round(b.height)].join(",");
}

// A browser: a context, a page, its errors, the socket topics it asked to
// join and left, and those the server answered ok (`joined`: subscribed,
// so a broadcast from then on reaches it).
async function browserFor(browser, width, email) {
  const ctx = await browser.newContext({ viewport: { width, height: width < 600 ? 844 : 800 }, colorScheme: "dark", hasTouch: width < 600 });
  const page = await ctx.newPage();
  const errors = [];
  const joins = [];
  const leaves = [];
  const joined = [];
  page.on("pageerror", (e) => errors.push(e.message));
  page.on("websocket", (ws) => {
    ws.on("framesent", (f) => {
      try {
        const [, , topic, event] = JSON.parse(String(f.payload));
        if (event === "phx_join") joins.push(topic);
        if (event === "phx_leave") leaves.push(topic);
      } catch (_) {}
    });
    ws.on("framereceived", (f) => {
      try {
        const [joinRef, ref, topic, event, payload] = JSON.parse(String(f.payload));
        if (event === "phx_reply" && joinRef !== null && joinRef === ref && payload && payload.status === "ok") joined.push(topic);
      } catch (_) {}
    });
  });
  await page.goto(`${base}/dev/login-as/${encodeURIComponent(email)}?to=/`);
  await page.waitForSelector(".av-bar, .av-shell");
  const me = await (await page.request.get(`${base}/papi/me`)).json();
  return { ctx, page, errors, joins, leaves, joined, csrf: me.csrf, user: me.user };
}

async function shoot(page, name) {
  await page.waitForTimeout(200);
  await page.screenshot({ path: `${shots}/${name}.png` });
}

// A phone's keyboard, as the page meets it: the visual viewport shrinks to
// `visible` px while the layout viewport (innerHeight, 100dvh) keeps its
// height, and the visual viewport says so (its resize). A real keyboard
// cannot be emulated; this is what workspace.js reads of one. `null` puts
// the viewport back.
async function keyboard(page, visible) {
  await page.evaluate((h) => {
    const vv = window.visualViewport;
    if (h === null) delete vv.height;
    else Object.defineProperty(vv, "height", { configurable: true, get: () => h });
    vv.dispatchEvent(new Event("resize"));
  }, visible);
  const want = visible === null ? "" : `${visible}px`;
  await until(`--av-vh to be "${want}"`, () => page.evaluate((v) => document.documentElement.style.getPropertyValue("--av-vh") === v, want));
}

// In an open thread on a phone, with the keyboard up: the frame is no
// taller than what is left above the keyboard (so the document has nothing
// to scroll and cannot carry the composer away), the composer sits on the
// keyboard, and a document that does scroll is put back at its top. With
// the keyboard down again, the page is the screen's height as before.
async function keyboardWalk(page, tag) {
  const bottom = (b) => Math.round(b.y + b.height);
  const full = await page.evaluate(() => window.innerHeight);
  const before = await box(page, "#av-foot");
  check(bottom(await stableBox(page, ".av-shell")) === full, "before the keyboard, the frame is the screen's height");
  const visible = full - 336;
  await keyboard(page, visible);
  check(bottom(await stableBox(page, ".av-shell")) === visible, `with the keyboard up, the frame ends on it (${visible}px), not under it`);
  const scrolled = await page.evaluate(() => {
    window.scrollTo(0, 9999);
    return [window.scrollY, document.body.scrollHeight];
  });
  check(scrolled[0] === 0 && scrolled[1] <= visible, `the document has nothing to scroll (scrollY ${scrolled[0]}, ${scrolled[1]}px of page in ${visible}px)`);
  check(bottom(await stableBox(page, "#av-foot")) === visible, "the composer sits on the keyboard");
  const composer = await stableBox(page, ".av-composer");
  check(bottom(composer) <= visible && bottom(composer) > visible - 40, "its field is just above the keyboard");
  await shoot(page, `${tag}-keyboard-up`);
  // Something makes the document taller than the screen and the browser
  // scrolls it (as Safari does to keep the caret in view): put back.
  const moved = await page.evaluate(() => {
    const tall = document.createElement("div");
    tall.id = "smoke-tall";
    tall.style.cssText = "position:absolute;top:3000px;left:0;width:1px;height:1px";
    document.body.appendChild(tall);
    window.scrollTo(0, 300);
    return window.scrollY;
  });
  check(moved === 300, "(the smoke's tall document scrolls)");
  await until("the scrolled document to be put back at its top", () => page.evaluate(() => window.scrollY === 0));
  check(true, "a document scrolled under the keyboard is put back at its top");
  await page.evaluate(() => document.getElementById("smoke-tall").remove());
  await keyboard(page, null);
  check(bottom(await stableBox(page, ".av-shell")) === full, "with the keyboard down, the frame is the screen's height again");
  check((await box(page, "#av-foot")) === before, "and the composer is where it was");
}

// The composer on a phone (docs/client.md, "The composer"): a person of
// their own in a workspace of their own, two threads. With the keyboard up
// (390 with 330 in view, 320 with 250) and 300 characters typed, the box
// and the send button are wholly in view, the frame has not scrolled and
// cannot be, and the thread is on its end with its strip; the Enter key
// says what it does; a tap on send keeps the caret in the box; words
// written in one thread are not in another's box, are back in their own,
// and are still there after a reload.
async function composerWalk(browser) {
  const id = Date.now().toString(36);
  console.log("walk composer");
  const who = await browserFor(browser, 390, `composer-${id}@example.com`);
  const page = who.page;
  const made = await papiPost(who, "/papi/workspaces", { name: `Words ${id}`, slug: `words-${id}` });
  check(made.status === 200, "a person makes a workspace of their own");
  const slug = JSON.parse(made.body).workspace.slug;
  const threads = [];
  for (const words of ["The first thread.", "The second thread."]) {
    await page.goto(`${base}/w/${slug}`);
    await page.click("#av-new");
    await page.fill("#av-input", words);
    await page.click("#av-send");
    await page.waitForURL(/\/t\/\d+$/);
    threads.push(Number(page.url().split("/").pop()));
    await page.waitForFunction((w) => (document.querySelector("#av-log")?.innerText || "").includes(w), words, { timeout: 8000 });
  }
  const [first, second] = threads;
  const value = () => page.inputValue("#av-input");
  const seen = (visible) =>
    page.evaluate((v) => {
      const r = (s) => document.querySelector(s).getBoundingClientRect();
      const i = r("#av-input");
      const b = r("#av-send");
      const log = document.getElementById("av-log");
      const frame = document.querySelector(".av-chat");
      frame.scrollTop = 50;
      return {
        box: i.top >= 0 && i.bottom <= v + 0.5,
        send: b.top >= 0 && b.bottom <= v + 0.5,
        frame: frame.scrollTop,
        doc: window.scrollY,
        strip: log.clientHeight,
        end: Math.round(log.scrollHeight - log.scrollTop - log.clientHeight),
        height: Math.round(i.height),
        inside: document.querySelector("#av-input").scrollHeight > document.querySelector("#av-input").clientHeight,
        chips: document.querySelector(".av-chips").offsetHeight > 0,
      };
    }, visible);
  const long = "Words typed on a phone, to see that the box grows only so far over the keyboard. ".repeat(4).slice(0, 300);
  const typed = async (width, height, visible, name) => {
    await page.setViewportSize({ width, height });
    await page.goto(`${base}/w/${slug}/t/${first}`);
    await page.waitForSelector("#av-log [data-msg-id]");
    await page.focus("#av-input");
    await keyboard(page, visible);
    // What gives way to the keyboard does so once the page has heard of it.
    await until("the box and the send button to be in view over the keyboard", async () => {
      const empty = await seen(visible);
      return empty.box && empty.send && empty.frame === 0;
    });
    check(true, `${width} wide with ${visible}px in view, nothing written: the box and the send button are in view`);
    await until("the chips to give way to the keyboard", async () => !(await seen(visible)).chips);
    const rested = await seen(visible);
    check(true, "the chips are away with the keyboard up and nothing written, so nothing moves when a message is begun or sent");
    await page.keyboard.type(long);
    await until("the box to be capped", async () => (await value()).length === 300 && (await seen(visible)).inside);
    await stableBox(page, "#av-input");
    const at = await seen(visible);
    check(at.box && at.send, `${width} wide with ${visible}px in view, 300 characters: the box (${at.height}px) and the send button are wholly in view`);
    check(at.frame === 0 && at.doc === 0, "the frame has not scrolled, and cannot be");
    check(at.strip >= 56 && at.end <= 1, `the thread keeps its strip (${at.strip}px) and is on its end`);
    check(!at.chips, "and they are away with something written");
    await page.fill("#av-input", "x");
    await until("the box at one line", async () => (await seen(visible)).height === rested.height);
    check((await seen(visible)).strip === rested.strip, `the first character moves nothing: the thread is as tall as with an empty box (${rested.strip}px)`);
    await shoot(page, `composer-${name}`);
    await page.fill("#av-input", "");
    await keyboard(page, null);
  };
  await typed(390, 844, 330, "390-330");
  await typed(320, 568, 250, "320-250");
  await page.setViewportSize({ width: 390, height: 844 });

  // Enter says what it does; a tap on send keeps the caret in the box.
  await page.goto(`${base}/w/${slug}/t/${first}`);
  await page.waitForSelector("#av-log [data-msg-id]");
  await page.focus("#av-input");
  await keyboard(page, 330);
  const finger = await page.evaluate(() => document.documentElement.dataset.pointer === "coarse");
  await until("the Enter key's hint", async () => (await page.getAttribute("#av-input", "enterkeyhint")) === (finger ? "enter" : "send"));
  check(true, `the Enter key says "${finger ? "enter" : "send"}", which is what it does here`);
  await page.keyboard.type("Sent with the keyboard up.");
  await page.tap("#av-send");
  await page.waitForFunction(() => (document.querySelector("#av-log")?.innerText || "").includes("Sent with the keyboard up."), null, { timeout: 8000 });
  await until("the box to be empty", async () => (await value()) === "");
  check(await page.evaluate(() => document.activeElement?.id === "av-input"), "a tap on send keeps the caret in the box, and the box is empty");
  await keyboard(page, null);

  // A draft for each thread.
  const key = (thread) => page.evaluate((end) => Object.keys(localStorage).filter((k) => k.startsWith("av-draft-") && k.endsWith(`-${end}`)).map((k) => localStorage.getItem(k))[0] ?? null, thread);
  const openFromList = async (thread) => {
    await page.click("#av-back");
    await page.click(`a[href$='/t/${thread}']`);
    await page.waitForFunction((t) => location.pathname.endsWith(`/t/${t}`) && !!document.querySelector("#av-input"), thread);
  };
  await page.fill("#av-input", "Kept for the first thread");
  await until("the first thread's words to be kept", async () => (await key(first)) === "Kept for the first thread");
  await openFromList(second);
  // lint-ok: an absence (the first thread's words must not come to this box); nothing to poll for
  await page.waitForTimeout(400);
  check((await value()) === "", "words written in one thread are not in another thread's box");
  await page.fill("#av-input", "Kept for the second");
  await openFromList(first);
  await until("the first thread's words to be back", async () => (await value()) === "Kept for the first thread");
  check(true, "back in the first thread, its own words are in the box");
  await page.reload();
  await page.waitForSelector("#av-input");
  await until("the words to be there after a reload", async () => (await value()) === "Kept for the first thread");
  check(true, "and they are still there after a reload");
  await page.goto(`${base}/w/${slug}/t/${second}`);
  await page.waitForSelector("#av-input");
  await until("the second thread's words", async () => (await value()) === "Kept for the second");
  check(true, "the second thread has its own");

  // At a desk: the caret in the first thread's box, the thread changes
  // without the caret leaving (the browser's Back) and a key arrives before
  // the box is drawn again. The key carries the first thread's words: they
  // stay the first thread's, in the box and on the device.
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.click(`a[href$='/t/${first}']`);
  await until("the first thread's box", async () => (await value()) === "Kept for the first thread");
  await page.focus("#av-input");
  await page.evaluate(() => history.back());
  await page.keyboard.type("x");
  await page.waitForFunction((t) => location.pathname.endsWith(`/t/${t}`), second);
  await until("the second thread's box to settle", async () => /^Kept for the secondx?$/.test(await value()));
  // lint-ok: an absence (the first thread's words must not come to this box after the key); nothing to poll for
  await page.waitForTimeout(400);
  check(/^Kept for the secondx?$/.test(await value()), `a key that arrives as the thread changes does not bring the last thread's words with it ("${await value()}")`);
  check(/^Kept for the secondx?$/.test(await key(second)) && /^Kept for the first threadx?$/.test(await key(first)), "and each thread's kept words are still its own");
  await page.fill("#av-input", "Kept for the second");
  await page.setViewportSize({ width: 390, height: 844 });

  // Two tabs on one thread: sent in one, the other's box (still holding
  // exactly those words) empties, so they cannot be sent again from there.
  const other = await who.ctx.newPage();
  await other.goto(`${base}/w/${slug}/t/${second}`);
  await other.waitForSelector("#av-input");
  await until("the other tab's box to hold the kept words", async () => (await other.inputValue("#av-input")) === "Kept for the second");
  await page.click("#av-send");
  await until("the sent words to be forgotten", async () => (await value()) === "" && (await key(second)) === null);
  check(/^Kept for the first threadx?$/.test(await key(first)), "sent, a thread's words are forgotten once the send is answered; the other thread's are kept");
  await until("the other tab's box to empty", async () => (await other.inputValue("#av-input")) === "");
  check(true, "a second tab still holding those words, never typed in there, follows: its box is empty");
  await shoot(page, "composer-drafts");

  // Typing with a second tab of the workspace open, and that tab slow to
  // hear (its main thread busy 150 ms, then 400 ms, at a time): every
  // letter stays, in the box and on the device. A tab that hears never
  // writes, so nothing older can come back to the tab being typed in.
  const text = "the quick brown fox jumps over the lazy dog and keeps going on";
  const stall = (tab, ms) =>
    tab.evaluate((busy) => {
      window.avStall = setInterval(() => {
        const end = performance.now() + busy;
        while (performance.now() < end);
      }, busy + 40);
    }, ms);
  for (const [where, thread] of [["another thread", first], ["the same thread", second]]) {
    await other.goto(`${base}/w/${slug}/t/${thread}`);
    await other.waitForSelector("#av-input");
    for (const ms of [150, 400]) {
      await page.fill("#av-input", "");
      await page.focus("#av-input");
      await stall(other, ms);
      await page.keyboard.type(text, { delay: 60 });
      const typed = await value();
      await other.evaluate(() => clearInterval(window.avStall));
      // lint-ok: an absence (nothing the other tab heard late may change this box); nothing to poll for
      await page.waitForTimeout(600);
      const after = await value();
      check(typed === text && after === text && (await key(second)) === text, `${text.length} letters typed with a second tab on ${where} stalled ${ms} ms at a time: every letter is there ("${after}")`);
    }
  }
  check((await other.inputValue("#av-input")) === "", "and the second tab's box was never filled by what it heard");
  await page.fill("#av-input", "");

  // Both tabs typing in the one thread, the second stalled 400 ms at a
  // time: each box keeps every letter of its own (the device keeps the
  // last writer's). Then the second tab's box is emptied: the first, which
  // still holds words, writes its own back, so a reload would not lose them.
  const theirs = "pack my box with five dozen liquor jugs and then a few more ok";
  await page.focus("#av-input");
  await other.focus("#av-input");
  await stall(other, 400);
  await Promise.all([page.keyboard.type(text, { delay: 60 }), other.keyboard.type(theirs, { delay: 60 })]);
  await other.evaluate(() => clearInterval(window.avStall));
  // lint-ok: an absence (nothing heard late may change either box); nothing to poll for
  await page.waitForTimeout(600);
  const both = [await value(), await other.inputValue("#av-input"), await key(second)];
  check(both[0] === text && both[1] === theirs && (both[2] === text || both[2] === theirs), `both tabs typing ${text.length} letters in one thread, one stalled: each box has every letter of its own ("${both[0]}" / "${both[1]}")`);
  await other.fill("#av-input", "");
  await until("the first tab's words to be written back", async () => (await key(second)) === text);
  check((await value()) === text, "the other tab's box emptied: the tab that still holds words writes its own back to the device");

  // The same words in both tabs, sent from one: the other's box empties
  // though it was typed in (one more tap would send them twice). Moved on
  // by a character, it is left, and its words are kept.
  await page.fill("#av-input", "Send me once");
  await until("the words to be kept", async () => (await key(second)) === "Send me once");
  await other.reload();
  await other.waitForSelector("#av-input");
  await until("the other tab to hold the words", async () => (await other.inputValue("#av-input")) === "Send me once");
  await other.click("#av-send");
  await until("the typed-in box with the same words to empty", async () => (await value()) === "" && (await key(second)) === null);
  check(true, "words sent from another tab are gone from a typed-in box that held exactly them");
  await page.fill("#av-input", "Keep me");
  await until("the words to be kept", async () => (await key(second)) === "Keep me");
  await other.reload();
  await other.waitForSelector("#av-input");
  await until("the other tab to hold the words", async () => (await other.inputValue("#av-input")) === "Keep me");
  await page.focus("#av-input");
  await page.keyboard.press("End");
  await page.keyboard.type("!");
  await other.fill("#av-input", "Keep me");
  await other.click("#av-send");
  await until("the moved-on box's words to be kept again", async () => (await key(second)) === "Keep me!");
  check((await value()) === "Keep me!", "a box that has moved on by one character is left, and its words are back on the device");
  await page.fill("#av-input", "");

  // A send that fails: the words are in the failed row, Retry and Discard
  // keep the caret in the box, and the device still keeps the words (apart
  // from the box's own), so a reload (a phone dropping the tab) brings them
  // back to the box. They never come to the box of another tab that is
  // open: the message has its Retry in the tab that sent it.
  // (the words of each entry, in order; null for no key)
  const unsent = (thread) =>
    page.evaluate((end) => {
      const kept = Object.keys(localStorage).filter((k) => k.startsWith("av-unsent-") && k.endsWith(`-${end}`)).map((k) => localStorage.getItem(k))[0];
      return kept ? JSON.stringify(JSON.parse(kept).map((e) => (typeof e === "string" ? e : e.words))) : null;
    }, thread);
  const posts = (route) => (route.request().method() === "POST" ? route.abort() : route.continue());
  await page.route(/\/papi\/.*\/threads\/\d+\/messages/, posts);
  await page.focus("#av-input");
  await keyboard(page, 330);
  await page.fill("#av-input", "Words to throw away");
  await page.tap("#av-send");
  await page.waitForSelector(".av-group.is-failed");
  await page.locator(".av-group.is-failed .av-link-btn", { hasText: "Discard" }).tap();
  await until("the discarded message to go", async () => (await page.locator(".av-group.is-failed").count()) === 0 && (await unsent(second)) === null);
  check(await page.evaluate(() => document.activeElement?.id === "av-input"), "a tap on Discard keeps the caret in the box, and the device forgets the words");
  await page.fill("#av-input", "Words the network lost");
  await page.tap("#av-send");
  await page.waitForSelector(".av-group.is-failed");
  check((await value()) === "" && (await key(second)) === null && (await unsent(second)) === JSON.stringify(["Words the network lost"]), "a send that fails leaves its words in its row, and the device still keeps them");
  const lostKey = await page.evaluate((end) => Object.keys(localStorage).find((k) => k.startsWith("av-unsent-") && k.endsWith(`-${end}`)), second);
  await page.locator(".av-group.is-failed .av-link-btn", { hasText: "Retry" }).tap();
  await page.waitForSelector(".av-group.is-failed");
  check(await page.evaluate(() => document.activeElement?.id === "av-input"), "a tap on Retry keeps the caret in the box");
  // lint-ok: an absence (the failed words must not come to the other tab's box); nothing to poll for
  await page.waitForTimeout(400);
  check((await other.inputValue("#av-input")) === "", "the failed message's words are not put in the box of another tab that is open");
  // The other tab's send fails too: the device keeps both, and each tab
  // takes away only its own.
  await other.route(/\/papi\/.*\/threads\/\d+\/messages/, posts);
  await other.fill("#av-input", "The second tab's lost words");
  await other.click("#av-send");
  await other.waitForSelector(".av-group.is-failed");
  await until("both tabs' unanswered words to be kept", async () => (await unsent(second)) === JSON.stringify(["Words the network lost", "The second tab's lost words"]));
  check(true, "a send that fails in each of two tabs: the device keeps both tabs' words");
  await other.locator(".av-group.is-failed .av-link-btn", { hasText: "Discard" }).click();
  await until("only the first tab's to be left", async () => (await unsent(second)) === JSON.stringify(["Words the network lost"]));
  check((await page.locator(".av-group.is-failed").count()) === 1, "discarded in the second tab, only its own entry goes; the first tab's is still kept and still has its Retry");
  await other.close();
  await shoot(page, "composer-failed");
  // In the list, the thread's row says a message of the reader's waits there.
  await keyboard(page, null);
  await page.click("#av-back");
  const row = `a[href$='/t/${second}']`;
  await page.waitForSelector(`${row} .av-unsent`);
  const mark = await page.evaluate((sel) => {
    const item = document.querySelector(sel);
    const sub = item.querySelector(".av-item-sub");
    const m = item.querySelector(".av-unsent").getBoundingClientRect();
    return { preview: item.querySelector(".av-item-preview")?.textContent, words: item.querySelector(".av-unsent").textContent, inside: m.right <= sub.getBoundingClientRect().right + 0.5 && sub.scrollWidth <= sub.clientWidth, others: document.querySelectorAll(".av-item .av-unsent").length };
  }, row);
  check(mark.words === "Not sent" && mark.inside && mark.others === 1 && mark.preview === "Words the network lost", `the thread's row in the list says Not sent and then the failed words, inside the row at 390, and no other row does ("${mark.preview}")`);
  await shoot(page, "composer-not-sent");
  await page.reload();
  await page.waitForSelector(`${row} .av-unsent`);
  check(true, "and still says so after a reload, while the words are kept");
  await page.click(row);
  await page.waitForSelector("#av-input");
  await until("the lost words to be back in the box", async () => (await value()) === "Words the network lost");
  check(true, "after a reload the words of the failed message are in their thread's box");
  await page.unroute(/\/papi\/.*\/threads\/\d+\/messages/, posts);
  await page.click("#av-send");
  await page.waitForFunction(() => (document.querySelector("#av-log")?.innerText || "").includes("Words the network lost"), null, { timeout: 8000 });
  await until("the words to be forgotten once sent", async () => (await key(second)) === null && (await unsent(second)) === null);
  check(true, "sent again, they are in the thread and forgotten by the device");

  // A reload while a send was on its way, and the server did take it (the
  // answer and the socket both lost): as the device would then hold it, the
  // words are kept as unanswered. The thread's log has them, a message of
  // the reader's just sent: they are forgotten, not put back to be sent twice.
  await page.evaluate(([k, v]) => localStorage.setItem(k, v), [lostKey, JSON.stringify(["Words the network lost", "Words never taken"])]);
  await page.reload();
  await page.waitForSelector("#av-input");
  await until("the words the thread already holds to be forgotten", async () => (await value()) === "Words never taken" && (await unsent(second)) === JSON.stringify(["Words never taken"]));
  const copies = await page.evaluate(() => [...document.querySelectorAll("#av-log .av-text")].filter((t) => t.textContent.trim() === "Words the network lost").length);
  check(copies === 1, "after a reload, unanswered words that the thread already holds are forgotten (one message, not two); the others are back in the box");
  await page.fill("#av-input", "");
  await until("the rest to be forgotten when the box is emptied", async () => (await unsent(second)) === null && (await key(second)) === null);

  // "Start a thread about ..." from the Desk, with words already kept for
  // a new thread: the search's words first, then the person's own.
  await page.goto(`${base}/w/${slug}`);
  await page.click("#av-new");
  await page.fill("#av-input", "My own beginning");
  await until("the new thread's words to be kept", async () => (await key(0)) === "My own beginning");
  await page.goto(`${base}/w/${slug}/search?q=zzunfound`);
  await page.click("#av-desk-none-thread");
  await until("the new thread's box to hold both", async () => (await page.locator("#av-input").count()) === 1 && (await value()) === "zzunfound\n\nMy own beginning");
  check(true, "a thread started about a search keeps the words already written for a new thread, after the search's");
  await page.fill("#av-input", "");
  await page.goto(`${base}/w/${slug}/t/${second}`);
  await page.waitForSelector("#av-input");

  // A phone on its side with an image waiting: the box and the send button
  // are still wholly over the keyboard.
  await page.setViewportSize({ width: 844, height: 390 });
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.click("#av-attach")]);
  await chooser.setFiles(png);
  await page.waitForSelector(".av-attachment");
  await page.focus("#av-input");
  await keyboard(page, 170);
  await page.keyboard.type(long);
  await until("the box and the send button to be over the keyboard", async () => {
    const at = await seen(170);
    return at.box && at.send && at.frame === 0;
  });
  const side = await page.evaluate(() => {
    const r = document.querySelector(".av-attachment").getBoundingClientRect();
    return { image: r.top >= 0 && r.bottom <= 170, strip: document.getElementById("av-log").clientHeight };
  });
  check(side.image, `on its side with 170px in view and an image waiting: the box, the send button and the image are wholly in view (thread ${side.strip}px)`);
  await shoot(page, "composer-side-image");
  await page.click(".av-attachment-x");
  await until("the thread's strip without the image", async () => (await page.evaluate(() => document.getElementById("av-log").clientHeight)) >= 56);
  check(true, "without the image the thread keeps its strip there");
  await page.fill("#av-input", "");
  await keyboard(page, null);
  await page.setViewportSize({ width: 390, height: 844 });
  check(who.errors.length === 0, `no page errors for the composer's walk (${who.errors.join(" | ")})`);
  await who.ctx.close();
}

async function papiPost(who, pathname, body) {
  const res = await who.page.request.post(`${base}${pathname}`, { headers: { "x-csrf-token": who.csrf, "content-type": "application/json" }, data: body });
  return { status: res.status(), body: await res.text() };
}

async function run(browser, ownerWidth, memberWidth) {
  const tag = `o${ownerWidth}-m${memberWidth}`;
  const id = Date.now().toString(36);
  console.log(`walk ${tag}`);

  const owner = await browserFor(browser, ownerWidth, `owner-${id}@example.com`);
  const member = await browserFor(browser, memberWidth, `member-${id}@example.com`);
  const stranger = await browserFor(browser, 390, `stranger-${id}@example.com`);

  // Two workspaces of the owner's; the member joins the first.
  const made = [];
  for (const name of [`Real ${id}`, `Second ${id}`]) {
    const r = await papiPost(owner, "/papi/workspaces", { name, slug: name.toLowerCase().replace(/\s+/g, "-") });
    check(r.status === 200, `the owner makes ${name}`);
    made.push(JSON.parse(r.body).workspace);
  }
  const [wa, wb] = made;
  const memberId = sql(`SELECT id FROM users WHERE email = 'member-${id}@example.com'`);
  sql(`INSERT INTO memberships (workspace_id, user_id, role, inserted_at, updated_at) VALUES ('${wa.id}', '${memberId}', 'member', now(), now())`);
  for (const who of [owner, member]) {
    who.csrf = (await (await who.page.request.get(`${base}/papi/me`)).json()).csrf;
  }

  // The workspace's settings: the owner mints the deployer's key there (the
  // account menu's Settings on a wide screen, the drawer's on a phone); a
  // member reads who manages it.
  const toSettings = async (p) => {
    await p.goto(`${base}/w/${wa.slug}`);
    await p.waitForSelector("#av-inbox");
    if (await p.locator("#nav-open").isVisible()) {
      await p.click("#nav-open");
      await p.click("#nav-settings");
      await p.waitForSelector("#av-settings");
      check(!(await p.locator(".av-shell").getAttribute("class")).includes("is-drawer"), "choosing Settings closes the drawer");
    } else {
      await p.click("#account-button");
      await p.click("#account-settings");
      await p.waitForSelector("#av-settings");
    }
    check(p.url().endsWith(`/w/${wa.slug}/settings`), "the settings live at /w/<slug>/settings");
  };
  await toSettings(owner.page);
  await owner.page.click("#av-connect-mint");
  await owner.page.click("#av-connect-confirm");
  await owner.page.waitForSelector("#av-connect-token");
  const key = await owner.page.inputValue("#av-connect-token");
  check(/^wsa_/.test(key), "the deployer's key is shown once, in the page");
  const lines = await owner.page.textContent("#av-connect-lines");
  check(lines.trim() === `aveline login --api-url ${base} --workspace ${wa.slug}`, "with the CLI's login line that configures an agent");
  await shoot(owner.page, `${tag}-01-settings-key`);
  await toSettings(member.page);
  check((await member.page.locator("#av-connect-mint").count()) === 0 && (await member.page.locator("#av-connect-owner-only").count()) === 1, "a member's settings say an owner manages the deployer");
  await member.page.goto(`${base}/w/${wa.slug}`);
  await member.page.waitForSelector("#av-inbox");
  const narrowMember = await member.page.locator("#nav-open").isVisible();
  if (narrowMember) await member.page.click("#nav-open");
  await member.page.waitForSelector("#nav-inbox");
  check((await member.page.locator("#nav-inbox .av-top-label, #nav-inbox .av-drawer-label").textContent()) === "Chat", "the first section is Chat");
  check((await member.page.locator("#nav-releases").count()) === 1, "Releases is its own section");
  if (narrowMember) await member.page.keyboard.press("Escape");
  const memberMint = await papiPost(member, `/papi/workspaces/${wa.slug}/agents/deployer`, {});
  check(memberMint.status === 404, "the server refuses a member the mint (the unknown answer)");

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
  const who = await agent("GET", "/whoami");
  check(who.agent.kind === "deployer", "the key is the deployer's (whoami)");

  // A person starts a thread; both browsers open it.
  await owner.page.goto(`${base}/w/${wa.slug}`);
  await owner.page.click("#av-new");
  await owner.page.fill("#av-input", "Can the tiles be bigger?");
  await owner.page.click("#av-send");
  await owner.page.waitForURL(/\/t\/\d+$/);
  const threadId = Number(owner.page.url().split("/").pop());
  // The skeleton (playwright/lib/frame.js), wherever the owner is at 1280:
  // one line under the rail's head and the content's, one even row of
  // sections starting at the split line.
  const skeleton = async (where) => {
    if (ownerWidth === 1280) await frameHolds(owner.page, check, where);
  };
  await owner.page.waitForSelector("#av-log");
  await skeleton("Chat, a thread open");
  await member.page.goto(`${base}/w/${wa.slug}/t/${threadId}`);
  await member.page.waitForSelector("#av-log");
  await until("the owner's socket to join", () => owner.joins.includes(`w:${wa.id}:lobby`) && owner.joins.includes(`w:${wa.id}:t:${threadId}`));
  check(true, "the owner's socket joined w:<id>:lobby and w:<id>:t:<thread>");
  // The agent writes only once both pages are subscribed to the thread (the
  // server answered their joins) and both have read it: a message written
  // before a join is answered reaches that page by its re-read, not live.
  const threadTopic = `w:${wa.id}:t:${threadId}`;
  await until("both pages' thread joins to be answered", () => owner.joined.includes(threadTopic) && member.joined.includes(threadTopic));
  for (const p of [owner.page, member.page]) {
    await p.waitForFunction(() => /Can the tiles be bigger/.test(document.querySelector("#av-log")?.innerText || ""), null, { timeout: 8000 });
  }

  // The agent writes: live in both browsers.
  await agent("POST", "/messages", { thread_id: threadId, text: "On it: bigger tiles, five a row." });
  for (const [p, name] of [[owner.page, "owner"], [member.page, "member"]]) {
    await p.waitForFunction(() => /five a row/.test(document.querySelector("#av-log")?.innerText || ""), null, { timeout: 8000 });
    check(true, `the agent's message lands live for the ${name}`);
  }
  // The tab says the workspace's name and the section, and nothing of the
  // thread: opening one, a message landing live and a rename leave it be.
  const tab = `Real ${id} \u00b7 Chat`;
  for (const [p, name] of [[owner.page, "owner"], [member.page, "member"]]) {
    check((await p.title()) === tab, `the ${name}'s tab says "${tab}" with a thread open and a message just landed`);
  }
  // The name's box is a text field as a phone needs it (docs/client.md,
  // "Text fields"): 44px under a finger over the head's two lines, with
  // nothing in the head moved; at a desk the 26px it was. Escape leaves
  // the name as it was; Enter saves.
  {
    const p = owner.page;
    const size = p.viewportSize();
    const headBox = () => p.evaluate(() => { const r = document.querySelector(".av-head").getBoundingClientRect(); return `${Math.round(r.top)}:${Math.round(r.height)}`; });
    const was = await p.locator("#av-title").textContent();
    const headWas = await headBox();
    await p.click("#av-title");
    await p.waitForSelector("#av-rename");
    if (size.width < 700) {
      for (const [width, height, visible] of [[size.width, size.height, 330], [320, 568, 250]]) {
        await p.setViewportSize({ width, height });
        const wrong = await fieldOk(p, "#av-rename", { visible });
        check(wrong.length === 0, `the thread's name box at ${width}, the keyboard up: 16px type, a 44px target, a name, its line seen (${wrong.join("; ")})`);
      }
      await p.setViewportSize(size);
      check((await headBox()) === headWas, `the head is where it was with the name's box open (${headWas}, ${await headBox()})`);
    } else {
      const drawn = await p.evaluate(() => { const c = getComputedStyle(document.querySelector("#av-rename")); return `${c.height} ${c.fontSize}`; });
      check(drawn === "26px 16px", `the thread's name box at a desk is drawn as it was (${drawn})`);
    }
    const typed = await p.evaluate(() => { const e = document.querySelector("#av-rename"); return [e.getAttribute("autocapitalize"), e.getAttribute("autocorrect"), e.getAttribute("spellcheck"), e.getAttribute("aria-label")].join(","); });
    check(typed === "none,off,false,Thread name", `a name is typed as it is: nothing capitalised or corrected (${typed})`);
    await p.fill("#av-rename", "Not this name");
    await p.press("#av-rename", "Escape");
    await p.waitForSelector("#av-rename", { state: "detached" });
    check((await p.locator("#av-title").textContent()) === was, "Escape leaves the name as it was");
  }
  await owner.page.click("#av-title");
  await owner.page.fill("#av-rename", "Bigger tiles");
  await owner.page.press("#av-rename", "Enter");
  for (const [p, name] of [[owner.page, "owner"], [member.page, "member"]]) {
    await p.waitForFunction(() => document.querySelector("#av-title")?.textContent === "Bigger tiles", null, { timeout: 8000 });
    check((await p.title()) === tab, `a rename leaves the ${name}'s tab saying "${tab}"`);
  }
  const heads = await member.page.locator(".av-group-head").allInnerTexts();
  check(heads.some((h) => /The deployer/.test(h) && /AGENT/.test(h)), "it is the deployer's, marked AGENT");
  check(heads.some((h) => /OWNER/.test(h) && !/AGENT/.test(h)), "the owner's line, to the member, wears OWNER, not AGENT");
  await shoot(owner.page, `${tag}-02-agent-live-owner`);
  await shoot(member.page, `${tag}-03-agent-live-member`);

  // The phone's keyboard, in the open thread.
  await keyboardWalk(ownerWidth < 600 ? owner.page : member.page, tag);

  // A person attaches an image and reacts.
  const [chooser] = await Promise.all([member.page.waitForEvent("filechooser"), member.page.click("#av-attach")]);
  await chooser.setFiles(png);
  await member.page.fill("#av-input", "Like this?");
  await member.page.click("#av-send");
  await owner.page.waitForSelector("#av-log img", { timeout: 8000 });
  check(true, "the member's image lands live for the owner");
  const firstAgent = await owner.page.locator("#av-log [data-msg-id]").nth(1).getAttribute("data-msg-id");
  await owner.page.locator(`#av-react-${firstAgent}`).click({ force: true });
  await owner.page.waitForSelector("#av-react-pick");
  await owner.page.locator("#av-react-pick button").first().click();
  await member.page.waitForSelector(".av-react", { timeout: 8000 });
  check(true, "the owner's reaction shows for the member");
  await shoot(member.page, `${tag}-04-image-reaction`);

  // A card: the member cannot ship; the owner taps; approved, spent.
  const sha = "1a2b3c4d5e6f708192a3b4c5d6e7f80912a3b4c5";
  const card = await agent("POST", "/approvals", { thread_id: threadId, title: "Ship 1a2b3c4", body: "Bigger tiles. The gate is green.", ref: `deploy-${sha}` });
  const cardId = card.message.id;
  await member.page.waitForSelector(`[data-msg-id='${cardId}']`, { timeout: 8000 });
  check((await member.page.locator(`#av-ship-${cardId}`).count()) === 0, "the member has no Ship it");
  check(/Waiting for/.test(await member.page.locator(`[data-msg-id='${cardId}']`).innerText()), "the member reads Waiting for an owner");
  const tap = await papiPost(member, `/papi/workspaces/${wa.slug}/messages/${cardId}/answer`, { answer: "approve" });
  check(tap.status === 404, "the server refuses the member's tap (the unknown answer)");
  check((await agent("GET", `/approvals/${cardId}`)).approval.state === "pending", "the card is still pending");
  await owner.page.waitForSelector(`#av-ship-${cardId}`, { timeout: 8000 });
  await shoot(owner.page, `${tag}-05-card-pending`);
  await owner.page.click(`#av-ship-${cardId}`);
  await owner.page.waitForSelector(`[data-msg-id='${cardId}'] .av-stamp`);
  const facts = (await agent("GET", `/approvals/${cardId}`)).approval;
  check(facts.state === "approved", "the agent's check says approved");
  check(/PERSON/.test(await owner.page.locator(`[data-msg-id='${cardId}'] .av-stamp`).innerText()), "the stamp names the approver, a person");
  await member.page.waitForSelector(`[data-msg-id='${cardId}'] .av-stamp`, { timeout: 8000 });
  check(true, "the member sees the stamp live");
  const spent = (await agent("POST", `/approvals/${cardId}/spend`)).approval;
  check(spent.spent === true || spent.state === "spent" || !!spent.spent_at_ms, "spend works");
  await shoot(owner.page, `${tag}-06-card-approved`);

  // A release, with who recorded it.
  await agent("POST", "/releases", { version: "v1", sha, text: "Bigger tiles.\nFive a row on a phone.", thread_ids: [threadId] });
  await owner.page.waitForFunction(() => /Live in v1/.test(document.querySelector("#av-log")?.innerText || ""), null, { timeout: 8000 });
  check(true, "the card says Live in v1");
  await owner.page.goto(`${base}/w/${wa.slug}/releases?v=v1`);
  await owner.page.waitForSelector("#av-rel-by");
  check(/Recorded by the deployer/.test(await owner.page.textContent("#av-rel-by")), "the release says who recorded it");
  await skeleton("Releases, a release open");
  await shoot(owner.page, `${tag}-07-release`);

  // A form, asked by the agent, answered in the browser.
  const form = await agent("POST", "/forms", {
    thread_id: threadId,
    intro: "One choice before I build it.",
    questions: [{ header: "Size", question: "How big a tile?", options: [{ label: "48px", recommended: true }, { label: "56px" }] }],
  });
  await owner.page.goto(`${base}/w/${wa.slug}/t/${threadId}`);
  const f = owner.page.locator(`#av-form-${form.form_id}`);
  await f.waitFor();
  await f.scrollIntoViewIfNeeded();
  await shoot(owner.page, `${tag}-08-form-open`);
  // Its "Other" box is a text field as a phone needs it (docs/client.md, "Text fields").
  if (owner.page.viewportSize().width < 700) {
    const other = `#av-form-${form.form_id} .av-form-other-input`;
    const size = owner.page.viewportSize();
    for (const [width, height, visible] of [[size.width, size.height, 330], [320, 568, 250]]) {
      await owner.page.setViewportSize({ width, height });
      const wrong = await fieldOk(owner.page, other, { visible });
      check(wrong.length === 0, `the form's Other box at ${width}, the keyboard up: 16px type, a 44px target, a name, the caret's line over the keyboard (${wrong.join("; ")})`);
    }
    await owner.page.setViewportSize(size);
    await owner.page.evaluate(() => document.activeElement?.blur());
    await f.scrollIntoViewIfNeeded();
  } else {
    const drawn = await owner.page.evaluate((s) => getComputedStyle(document.querySelector(s)).fontSize, `#av-form-${form.form_id} .av-form-other-input`);
    check(drawn === "12px", `the form's Other box at a desk is drawn as it was (${drawn} type)`);
  }
  await f.locator("[role=radio]:visible").first().click();
  await owner.page.locator(`#av-form-send-${form.form_id}`).click();
  await owner.page.waitForFunction(() => /Answered by/.test(document.querySelector("#av-log")?.innerText || ""), null, { timeout: 8000 });
  check(true, "the form is answered in the browser, by a person");
  const thread = await agent("GET", `/threads/${threadId}`);
  check(
    thread.messages.some((m) => m.kind === "form_answers"),
    "the agent reads the answered form and the answer",
  );
  await shoot(owner.page, `${tag}-09-form-answered`);

  // A mock grid, reviewed (docs/client.md, "A review of a grid"): the agent
  // posts a real grid, 2 by 2 and a third variant of one page; the member
  // picks a cell, moves, notes
  // another, closes the viewer (the grid's line says the review is in
  // progress), reloads (the draft is still there) and sends; the review
  // lands live on both pages, a row of it opens that cell, the agent's
  // inbox holds the line with its words and its structure, and a stranger
  // gets nothing.
  await until("the owner's page, loaded again, to be subscribed to the thread", () => owner.joined.filter((t) => t === threadTopic).length >= 2);
  const mocks = new FormData();
  mocks.set("thread_id", String(threadId));
  mocks.set("text", "Three looks, two pages.");
  mocks.set(
    "grid",
    JSON.stringify({
      variants: ["Calm", "Bold", "Paper"],
      pages: ["Home", "Settings"],
      cells: [
        { variant: "Calm", page: "Home", image: 0 },
        { variant: "Bold", page: "Home", image: 1 },
        { variant: "Calm", page: "Settings", image: 2 },
        { variant: "Bold", page: "Settings", image: 3 },
        { variant: "Paper", page: "Home", image: 4 },
      ],
    }),
  );
  for (let i = 0; i < 5; i++) mocks.append("images[]", new Blob([fs.readFileSync(png)], { type: "image/png" }), `mock-${i}.png`);
  const gridRes = await fetch(`${base}/api/workspaces/${wa.slug}/agent/messages`, { method: "POST", headers: { authorization: `Bearer ${key}` }, body: mocks });
  check(gridRes.status === 200, "the agent posts a grid of mocks with a missing cell through its key");
  const gridMessage = (await gridRes.json()).message;
  const gridId = gridMessage.id;
  const [calmHome, boldHome, calmSettings, boldSettings] = gridMessage.file_ids;
  const reviewer = member.page;
  const lineSel = `#av-review-line-${gridId}`;
  const where = (p, name) => p.waitForFunction((n) => [".av-viewer-name-variant", ".av-viewer-name-pagename"].map((c) => document.querySelector(c)?.textContent).join(" \u00b7 ") === n, name, { timeout: 8000 });
  const pressed = (p, value) => p.waitForFunction((v) => document.querySelector("#av-viewer-pick")?.getAttribute("aria-pressed") === v, value, { timeout: 8000 });
  await reviewer.waitForSelector(lineSel, { timeout: 8000 });
  check((await reviewer.textContent(lineSel)) === "Pick one here, or open a mock to leave a note", "the grid lands live for the member, with the way in to a review under it");
  const lineBox = await box(reviewer, lineSel);
  await reviewer.click(`#av-thumb-${calmHome}`);
  await reviewer.waitForSelector("#av-viewer-pick");
  await where(reviewer, "Calm \u00b7 Home");
  const pickBox = await box(reviewer, "#av-viewer-pick");
  const stageBox = await box(reviewer, ".av-viewer-frame");
  await reviewer.click("#av-viewer-pick");
  await pressed(reviewer, "true");
  check((await box(reviewer, "#av-viewer-pick")) === pickBox, "Just this page, pressed, keeps its box");
  await reviewer.click("#av-viewer-next");
  await where(reviewer, "Bold \u00b7 Home");
  await pressed(reviewer, "false");
  check((await reviewer.inputValue("#av-viewer-note")) === "", "the next cell starts with no note of its own");
  await reviewer.fill("#av-viewer-note", "Too loud for a first screen");
  await reviewer.press("#av-viewer-note", "ArrowLeft");
  await reviewer.press("#av-viewer-note", "p");
  await reviewer.press("#av-viewer-note", "Shift+P");
  check((await reviewer.textContent(".av-viewer-name-variant")) === "Bold", "an arrow in the note moves the caret, not the cell");
  check((await reviewer.inputValue("#av-viewer-note")) === "Too loud for a first scree" + "pPn", "and P there is a letter, with Shift or without");
  await reviewer.fill("#av-viewer-note", "Too loud for a first screen");
  await reviewer.press("#av-viewer-note", "Escape");
  await reviewer.waitForFunction(() => document.activeElement?.id === "av-viewer-root");
  check((await reviewer.locator(".av-viewer").count()) === 1, "Escape in the note leaves the field; the viewer stays");
  // The note with the focus. Wide: its one line, and nothing moves.
  const noteBox = (await box(reviewer, "#av-viewer-note")).split(",").map(Number);
  const narrow = reviewer.viewportSize().width < 600;
  if (!narrow) {
    await reviewer.focus("#av-viewer-note");
    await reviewer.waitForFunction(() => document.activeElement?.id === "av-viewer-note");
    check((await box(reviewer, "#av-viewer-note")) === noteBox.join(","), "with the focus the note keeps its one line on a wide screen");
    check((await box(reviewer, "#av-viewer-pick")) === pickBox && (await box(reviewer, ".av-viewer-frame")) === stageBox, "and neither Pick nor the image's stage moved");
    check(!(await reviewer.locator("#av-viewer-note-done").isVisible()), "nor is there a Done: Enter leaves it");
  } else {
    // A phone held upright: at rest the note is a row of its own, the
    // screen's width, one line. Written in, with the keyboard's room taken
    // (the visual viewport about what an iPhone leaves), the dock is the
    // note alone, on the keyboard, the viewer's bar away, and the picture
    // at its full width over it.
    const width = reviewer.viewportSize().width;
    const visible = 330;
    check(noteBox[2] === width - 20 && noteBox[3] === 44, `at rest the note is a row of its own, the screen's width less its margins, one line (${noteBox[2]} by ${noteBox[3]})`);
    await reviewer.focus("#av-viewer-note");
    await reviewer.waitForSelector(".av-viewer.is-noting");
    await keyboard(reviewer, visible);
    const three = "Too loud for a first screen: the header shouts over the tabs, and the list under it starts too low to read at a glance.";
    await reviewer.fill("#av-viewer-note", three);
    await reviewer.waitForFunction(() => Math.round(document.querySelector("#av-viewer-note").getBoundingClientRect().height) === 88);
    await until("the stage to end on the note's dock", () =>
      reviewer.evaluate(() => document.querySelector("#av-viewer-stage").dataset.mode === "full" && Math.abs(document.querySelector(".av-viewer-frame").getBoundingClientRect().bottom - document.querySelector(".av-viewer-dock").getBoundingClientRect().top) <= 1),
    );
    const written = await noteNow(reviewer);
    check(written.top >= 0 && Math.round(written.bottom) <= visible && written.dockBottom === visible, `with the keyboard up the note is inside what the keyboard leaves, its dock on the keyboard (${Math.round(written.top)} to ${Math.round(written.bottom)} of ${visible})`);
    check(written.font >= 16, `its type is ${written.font}px: iOS does not zoom the page`);
    check(written.width > 300 && Math.round(written.width) === width - 20 && Math.round(written.left) === 10, `it is the screen's width less its margins (${Math.round(written.width)}px)`);
    check(written.fits, "a note of three lines is three lines tall: every word of it is seen");
    check(written.hidden && written.ways && written.above && written.on === "Bold \u00b7 Home", "the dock is the note alone: what it is on, Cancel and Done over it, and no bar, pick, tray, map or arrow");
    check(written.room >= 120 && written.frameTop === 0 && written.mode === "full" && written.imgTop >= -1 && written.imgTop <= 1, `the picture is at its full width from the screen's top, in the ${written.room}px the note leaves it`);
    await shoot(reviewer, `${tag}-09n-note-keyboard`);
    // Cancel: the note as it was before this focus.
    await reviewer.click("#av-viewer-note-cancel");
    await reviewer.waitForFunction(() => document.activeElement?.id === "av-viewer-root");
    await reviewer.waitForSelector(".av-viewer.is-noting", { state: "detached" });
    check((await reviewer.inputValue("#av-viewer-note")) === "Too loud for a first screen", "Cancel leaves the field and puts the note back as it was");
    // Done: the note kept, and read back on the cell.
    await reviewer.focus("#av-viewer-note");
    await reviewer.waitForSelector(".av-viewer.is-noting");
    await reviewer.fill("#av-viewer-note", three);
    await reviewer.click("#av-viewer-note-done");
    await reviewer.waitForFunction(() => document.activeElement?.id === "av-viewer-root");
    await reviewer.waitForSelector(".av-viewer.is-noting", { state: "detached" });
    await keyboard(reviewer, null);
    await until("the dock to be back", async () => (await box(reviewer, "#av-viewer-pick")) === pickBox && (await box(reviewer, ".av-viewer-frame")) === stageBox);
    check((await reviewer.inputValue("#av-viewer-note")) === three, "Done leaves the field and keeps the note");
    const back = await readBack(reviewer);
    check(back.words === three && back.width > 300 && back.font >= 16 && back.ellipsis && back.more && back.fieldClear, "the note reads back on the cell: its start at the screen's width, with an ellipsis where there is more");
    check((await box(reviewer, "#av-viewer-note")) === noteBox.join(","), "in the box it had, and Pick, the tray's button and the image's stage are where they were");
    check(await reviewer.locator(".av-review-open-word").isVisible(), "the tray's button keeps its word beside this page's pick");
    await shoot(reviewer, `${tag}-09o-note-back`);
    // The same phone on its side, the keyboard leaving about 150px: one
    // row, Cancel and Done beside the field.
    await sidewaysNote(browser, `member-${id}@example.com`, reviewer.url(), boldHome, tag);
    await reviewer.focus("#av-viewer-note");
    await reviewer.waitForSelector(".av-viewer.is-noting");
    await reviewer.fill("#av-viewer-note", "Too loud for a first screen");
  }
  await reviewer.focus("#av-viewer-note");
  await reviewer.press("#av-viewer-note", "Enter");
  await reviewer.waitForFunction(() => document.activeElement?.id === "av-viewer-root");
  check((await reviewer.inputValue("#av-viewer-note")) === "Too loud for a first screen", "Enter in the note leaves the field and writes no line break");
  await until("the note to be at rest", async () => (await box(reviewer, "#av-viewer-note")) === noteBox.join(","));
  check(true, "and the note is in its box again");
  await reviewer.keyboard.press("Shift+P");
  await pressed(reviewer, "true");
  await reviewer.keyboard.press("Shift+P");
  await pressed(reviewer, "false");
  check(true, "Shift and P pick and unpick just the open page");
  await reviewer.keyboard.press("ArrowLeft");
  await where(reviewer, "Calm \u00b7 Home");
  await pressed(reviewer, "true");
  check(true, "moving back, the first cell is still picked");
  check((await reviewer.locator(".av-viewer-map-cell.is-picked").count()) === 1 && (await reviewer.locator(".av-viewer-map-cell.has-note").count()) === 1, "the mini-map marks the picked cell and the noted cell");
  check(
    (await reviewer.locator(".av-viewer-map-cell.is-picked .av-viewer-map-pick").isVisible()) && (await reviewer.locator(".av-viewer-map-cell.has-note .av-viewer-map-note").isVisible()),
    "each with a mark of its own shape",
  );
  await reviewer.click("#av-viewer-tray");
  await reviewer.waitForSelector("#av-review-tray");
  check((await box(reviewer, ".av-viewer-frame")) === stageBox, "the tray opens over the viewer: the image's stage does not move");
  check((await reviewer.locator("#av-review-tray .av-review-row").count()) === 2, "the tray lists the two cells marked");
  await shoot(reviewer, `${tag}-09a-review-tray`);
  await reviewer.keyboard.press("Escape");
  await reviewer.waitForSelector("#av-review-tray", { state: "detached" });
  check((await reviewer.locator(".av-viewer").count()) === 1, "Escape closes the tray first");
  await shoot(reviewer, `${tag}-09b-review-cell`);
  await reviewer.keyboard.press("Escape");
  await reviewer.waitForSelector(".av-viewer", { state: "detached" });
  await reviewer.waitForSelector(`${lineSel}.is-draft`);
  check((await reviewer.textContent(lineSel)) === "Review in progress: 1 page picked, 1 note", "with the viewer closed, the grid's line says the review is in progress");
  check((await box(reviewer, lineSel)).split(",")[3] === lineBox.split(",")[3], "the line keeps its height");
  await reviewer.reload();
  await reviewer.waitForSelector(`${lineSel}.is-draft`, { timeout: 8000 });
  check((await reviewer.textContent(lineSel)) === "Review in progress: 1 page picked, 1 note", "after a reload the draft is still there");
  const draftId = await reviewer.evaluate(() => JSON.parse(localStorage.getItem(Object.keys(localStorage).find((k) => k.startsWith("av-review-")))).id);
  check(/^[0-9a-f]{32}$/.test(draftId), "kept with an id of its own, random");
  await until("the member's page, loaded again, to be subscribed to the thread", () => member.joined.filter((t) => t === threadTopic).length >= 2);
  check((await owner.page.locator(`${lineSel}.is-draft`).count()) === 0, "the draft is the member's alone: the owner's page shows none");
  // A second tab of the member's on the same thread reads the same kept draft.
  const secondTab = await member.ctx.newPage();
  await secondTab.goto(reviewer.url());
  await secondTab.waitForSelector(`${lineSel}.is-draft`, { timeout: 8000 });
  check((await secondTab.textContent(lineSel)) === "Review in progress: 1 page picked, 1 note", "a second tab shows the same draft");
  await reviewer.click(lineSel);
  await reviewer.waitForSelector("#av-review-tray");
  check((await reviewer.locator("#av-review-tray .av-review-row").count()) === 2, "the line reopens the viewer's tray with both cells");
  await reviewer.fill("#av-tray-comment", "Calm, with Bold's colours toned down.");
  await reviewer.click("#av-tray-send");
  for (const [p, name] of [[reviewer, "member"], [owner.page, "owner"]]) {
    await p.waitForSelector(".av-review-msg", { timeout: 8000 });
    const words = await p.locator(".av-review-msg").innerText();
    check(/Calm, with Bold's colours toned down\./.test(words) && /Calm \u00b7 Home/.test(words) && /Picked/.test(words) && /Bold \u00b7 Home/.test(words) && /Too loud for a first screen/.test(words), `the review lands on the ${name}'s page: the comment, then each cell with its pick or its note`);
  }
  await reviewer.waitForSelector(".av-viewer", { state: "detached" });
  check((await reviewer.textContent(lineSel)) === "Pick one here, or open a mock to leave a note", "sent, the draft is gone from the grid's line");
  check((await reviewer.evaluate(() => Object.keys(localStorage).filter((k) => k.startsWith("av-review-")).length)) === 0, "and from this browser");
  await secondTab.waitForFunction((sel) => document.querySelector(sel)?.textContent === "Pick one here, or open a mock to leave a note", lineSel, { timeout: 8000 });
  check((await secondTab.locator(`${lineSel}.is-draft`).count()) === 0, "sent in one tab, the draft is dropped in the other: it cannot be sent again from there");
  await secondTab.close();
  await shoot(reviewer, `${tag}-09c-review-sent`);
  const reviewId = Number(await owner.page.locator("[data-msg-id]:has(.av-review-msg)").getAttribute("data-msg-id"));
  await owner.page.click(`#av-review-item-${reviewId}-1`);
  await owner.page.waitForSelector(".av-viewer");
  await where(owner.page, "Bold \u00b7 Home");
  check((await owner.page.locator(".av-viewer-img").getAttribute("src")).endsWith(`/files/${boldHome}`), "a row of the review opens the viewer on that cell of the grid");
  await owner.page.keyboard.press("Escape");
  await owner.page.waitForSelector(".av-viewer", { state: "detached" });
  await owner.page.waitForFunction((rid) => document.activeElement?.id === `av-review-item-${rid}-1`, reviewId);
  check(true, "and the focus comes back to the row");
  const heard = (await agent("GET", "/inbox?after=0")).messages.find((m) => m.id === reviewId);
  check(!!heard && heard.kind === "text" && heard.author === "user" && heard.role === "member" && heard.author_id === memberId && heard.name === member.user.username, "the agent's inbox holds the review as the member's message");
  check(
    heard.text === `Review of the mocks in message ${gridId}\n1. picked | cell: "Calm" / "Home" | no note\n2. not picked | cell: "Bold" / "Home" | note: "Too loud for a first screen"\nComment (the reviewer's words, 1 line):\n> Calm, with Bold's colours toned down.`,
    "its text says the review in plain words",
  );
  check(
    JSON.stringify(heard.review) ===
      JSON.stringify({
        grid_message_id: gridId,
        items: [
          { variant: 0, page: 0, variant_name: "Calm", page_name: "Home", file_id: calmHome, picked: true, note: null },
          { variant: 1, page: 0, variant_name: "Bold", page_name: "Home", file_id: boldHome, picked: false, note: "Too loud for a first screen" },
        ],
        comment: "Calm, with Bold's colours toned down.",
      }),
    "and its structure names each cell, its file, the pick and the note",
  );
  // The same draft sent again (a retry, a second tab): the review that stands, and nothing new.
  const reviewDoor = `/papi/workspaces/${wa.slug}/threads/${threadId}/grids/${gridId}/review`;
  const sentBody = {
    items: [{ image_id: calmHome, picked: true }, { image_id: boldHome, picked: false, note: "Too loud for a first screen" }],
    comment: "Calm, with Bold's colours toned down.",
    draft_id: draftId,
  };
  const resent = await papiPost(member, reviewDoor, sentBody);
  check(resent.status === 200 && JSON.parse(resent.body).message.id === reviewId, "the same draft sent again is answered with the review that stands");
  const edited = await papiPost(member, reviewDoor, { ...sentBody, comment: "Calm. And one more thing." });
  check(edited.status === 409 && JSON.parse(edited.body).error.code === "draft_sent", "the same draft's id with other words is refused (409), not dropped as sent");
  const after = (await agent("GET", "/inbox?after=0")).messages.filter((m) => m.review);
  check(after.length === 1 && after[0].id === reviewId, "and posts nothing twice");
  check((await owner.page.locator(".av-review-msg").count()) === 1, "the owner's page still shows one review");
  const strangerPost = await papiPost(stranger, `/papi/workspaces/${wa.slug}/threads/${threadId}/grids/${gridId}/review`, { comment: "Me too." });
  check(strangerPost.status === 404, "a stranger's review is refused (the unknown answer)");
  check((await stranger.page.request.get(`${base}/papi/workspaces/${wa.slug}/files/${calmHome}`)).status() === 404, "and a stranger is given none of the mocks");
  const otherGrid = await papiPost(member, `/papi/workspaces/${wa.slug}/threads/${threadId}/grids/${gridId}/review`, { items: [{ image_id: 999999999, picked: true }] });
  check(otherGrid.status === 422 && /not a cell of this grid/.test(otherGrid.body), "the server refuses an image that is no cell of this grid");

  await wholeWalk(reviewer, tag, { gridId, files: gridMessage.file_ids, owner: owner.page, agent, where });

  // Long screenshots (docs/client.md, "The image viewer"): the agent
  // posts a full page's shot and an ordinary one, then a grid of a long
  // cell beside a longish one; the member reads them.
  const posted = async (fields, files) => {
    const form = new FormData();
    for (const [k, v] of Object.entries(fields)) form.set(k, v);
    files.forEach((file, i) => form.append("images[]", new Blob([file], { type: "image/png" }), `shot-${i}.png`));
    const res = await fetch(`${base}/api/workspaces/${wa.slug}/agent/messages`, { method: "POST", headers: { authorization: `Bearer ${key}` }, body: form });
    if (res.status !== 200) throw new Error(`agent images: ${res.status} ${await res.text()}`);
    return (await res.json()).message.file_ids;
  };
  // A desktop's page for the reader at 1280, a phone's (at 2x) at 390.
  const long = memberWidth < 600 ? [780, 4800] : [1280, 3600];
  const shotIds = await posted({ thread_id: String(threadId), text: "The whole page, and the top of it." }, [await pageShot(browser, ...long), await pageShot(browser, 1280, 800)]);
  check(shotIds.length === 2, `the agent posts a full page's screenshot (${long.join(" by ")}) and an ordinary one`);
  await longShotWalk(reviewer, tag, shotIds, long);
  const cellIds = await posted(
    {
      thread_id: String(threadId),
      text: "The page, whole and on a phone.",
      grid: JSON.stringify({ variants: ["Whole", "Phone"], pages: ["Home"], cells: [{ variant: "Whole", page: "Home", image: 0 }, { variant: "Phone", page: "Home", image: 1 }] }),
    },
    [await pageShot(browser, ...long), await pageShot(browser, 780, 2200)],
  );
  await longCellWalk(reviewer, tag, cellIds);

  // A grid that asks only for a look: a before and an after.
  const lookRes = await fetch(`${base}/api/workspaces/${wa.slug}/agent/messages`, {
    method: "POST",
    headers: { authorization: `Bearer ${key}` },
    body: (() => {
      const form = new FormData();
      form.set("thread_id", String(threadId));
      form.set("text", "Built, not shipped: before and after.");
      const cells = [["Before", "Desktop"], ["After", "Desktop"], ["Before", "Phone"], ["After", "Phone"]].map(([variant, page], image) => ({ variant, page, image }));
      form.set("grid", JSON.stringify({ variants: ["Before", "After"], pages: ["Desktop", "Phone"], cells, ask: "look" }));
      for (let i = 0; i < 4; i++) form.append("images[]", new Blob([fs.readFileSync(png)], { type: "image/png" }), `shot-${i}.png`);
      return form;
    })(),
  });
  check(lookRes.status === 200, "the agent posts a grid that asks only for a look");
  const lookMessage = (await lookRes.json()).message;
  const badAsk = new FormData();
  badAsk.set("thread_id", String(threadId));
  badAsk.set("text", "x");
  badAsk.set("grid", JSON.stringify({ variants: ["A"], pages: ["P"], cells: [{ variant: "A", page: "P", image: 0 }], ask: "choose" }));
  badAsk.append("images[]", new Blob([fs.readFileSync(png)], { type: "image/png" }), "a.png");
  const badAskRes = await fetch(`${base}/api/workspaces/${wa.slug}/agent/messages`, { method: "POST", headers: { authorization: `Bearer ${key}` }, body: badAsk });
  check(badAskRes.status === 422 && /ask is pick \(people choose\) or look/.test(await badAskRes.text()), "an ask that is neither pick nor look is refused in words");
  await lookWalk(reviewer, tag, {
    gridId: lookMessage.id,
    files: lookMessage.file_ids,
    pickGridId: gridId,
    owner: owner.page,
    agent,
    post: (body) => papiPost(member, `/papi/workspaces/${wa.slug}/threads/${threadId}/grids/${lookMessage.id}/review`, body),
    where,
    me: memberId,
  });

  // The archive card (docs/client.md, "The archive card"): the chip, the
  // card checking, the agent's answer, a person's tap, the archived
  // thread's head, unarchive; then not ready and Archive anyway; then no
  // agent answering for ten minutes. The member (not the thread's maker,
  // not an owner) watches all of it and is never offered a button.
  {
    const done = await agent("POST", "/messages", { title: "Bigger tiles shipped", text: "Live in v1. Nothing else is open here." });
    const tid = done.thread.id;
    // Long enough to scroll on any screen here.
    for (const n of [1, 2, 3, 4]) await agent("POST", "/messages", { thread_id: tid, text: `Step ${n} of the work.\n\nWhat was built.\n\nWhat was checked.\n\nWhat is left.` });
    const cards = (page) => page.locator(".av-acard");
    const openBoth = async () => {
      for (const b of [owner, member]) {
        await b.page.goto(`${base}/w/${wa.slug}/t/${tid}`);
        await b.page.waitForSelector("#av-log");
      }
      await until("both pages to join the archive thread", () => [owner, member].every((b) => b.joined.includes(`w:${wa.id}:t:${tid}`)));
    };
    const lines = async () => (await agent("GET", "/inbox?after=0")).messages.filter((m) => m.thread_id === tid);
    const tapOf = (page, tap) => page.locator(`.av-acard [data-tap='${tap}']`);
    await openBoth();

    // The chip, second over the composer; pressed, the card is there at once.
    const chips = await owner.page.locator(".av-chips .av-chip").allInnerTexts();
    check(chips[1].trim() === "Archive?", `Archive? is the second chip (${chips.slice(0, 3).join(" | ")})`);
    await owner.page.locator(".av-chips .av-chip", { hasText: "Archive?" }).click();
    await owner.page.waitForSelector(".av-acard.is-checking");
    check(/Checking whether this thread is ready to archive/.test(await cards(owner.page).innerText()), "the chip makes the card, checking");
    await member.page.waitForSelector(".av-acard.is-checking", { timeout: 8000 });
    check((await member.page.locator(".av-acard button").count()) === 0, "the member, who may not archive and did not ask, has no button on it");
    check(/maker and the owners can archive/.test(await cards(member.page).innerText()), "and reads who can");
    let asked = (await lines()).filter((m) => m.kind === "archive_request");
    check(asked.length === 1 && asked[0].archive.state === "checking", "the agent hears it as a line of its own kind, naming the card");
    const cardId = asked[0].archive.card_id;
    check(!(await lines()).some((m) => m.kind === "text"), "and not as a person's text");
    // A second press goes to the card that is there.
    await owner.page.locator(".av-chips .av-chip", { hasText: "Archive?" }).click();
    const again = await papiPost(owner, `/papi/workspaces/${wa.slug}/threads/${tid}/archive-card`, {});
    check(again.status === 409 && JSON.parse(again.body).error.code === "archive_open", "a second Archive? is told of the card that is there (409)");
    check((await cards(owner.page).count()) === 1, "one live card a thread");
    await shoot(owner.page, `${tag}-15-archive-checking`);

    // The agent answers: ready. Live for both; only the owner may archive.
    await agent("POST", "/archive-cards", { thread_id: tid, summary: "Bigger tiles, five a row on a phone. Live in v1.", questions: ["How many tiles are in a row?", "Why did the tiles get bigger?"] });
    for (const b of [owner, member]) {
      await b.page.waitForSelector(".av-acard.is-ready", { timeout: 8000 });
      await b.page.waitForSelector(".av-acard.is-checking", { state: "detached", timeout: 8000 });
    }
    check(/Bigger tiles, five a row/.test(await cards(owner.page).innerText()), "the agent's answer fills the card live: the summary");
    check((await owner.page.locator(".av-acard .av-acard-chip").count()) === 2, "and its questions, as chips");
    check((await cards(owner.page).count()) === 1, "it is the same card, not a second one");
    check((await member.page.locator(".av-acard button").count()) === 0, "the member still has no button");
    const shown = (await owner.page.request.get(`${base}/papi/workspaces/${wa.slug}/threads/${tid}`).then((r) => r.json())).messages.map((m) => m.archive).filter(Boolean).pop();
    const memberTap = await papiPost(member, `/papi/workspaces/${wa.slug}/threads/${tid}/archive-cards/${cardId}/answer`, { answer: "archive", at: shown.at });
    check(memberTap.status === 404, "the server refuses the member's tap (the unknown answer)");
    const oldTap = await papiPost(owner, `/papi/workspaces/${wa.slug}/threads/${tid}/archive-cards/${cardId}/answer`, { answer: "archive", at: shown.at - 1 });
    check(oldTap.status === 409 && JSON.parse(oldTap.body).error.code === "changed", "a tap from a page that drew the card before the agent changed it is refused (409 changed)");
    check((await agent("GET", `/threads/${tid}`)).thread.archived === false, "the thread is still open");
    await shoot(owner.page, `${tag}-16-archive-ready`);
    await shoot(member.page, `${tag}-16-archive-ready-member`);

    // The owner taps Archive: the thread is archived, its record kept.
    check((await tapOf(owner.page, "archive").innerText()).trim() === "Archive", "the wide button says Archive");
    await tapOf(owner.page, "archive").click();
    await owner.page.waitForSelector(".av-acard.is-archived");
    await owner.page.waitForSelector("#av-arch-head");
    check(/Archived by/.test(await cards(owner.page).innerText()) && /PERSON/.test(await cards(owner.page).innerText()), "the card says who archived, a person");
    check((await owner.page.locator(".av-acard.is-archived .av-card-title").innerText()).trim() === "Thread archived", "its title says what became of it, and no longer asks");
    check(/Bigger tiles, five a row/.test(await owner.page.locator("#av-arch-head").innerText()), "the archived thread's head says the summary");
    check((await owner.page.locator("#av-arch-head .av-acard-chip").count()) === 2, "and the questions");
    check(/^Archived today by .+ messages/.test((await owner.page.locator("#av-arch-meta").innerText()).replace(/\s+/g, " ")), "its line says when, who and how many messages");
    check((await owner.page.locator(".av-chips .av-chip", { hasText: "Archive?" }).count()) === 0, "Archive? is not offered on an archived thread");
    await member.page.waitForSelector("#av-arch-head", { timeout: 8000 });
    check((await member.page.locator("#av-arch-edit").count()) === 0, "the member sees the head live, without Edit");
    const heardTap = (await lines()).filter((m) => m.kind === "archive_answer");
    check(heardTap.length === 1 && heardTap[0].archive.outcome === "archived" && heardTap[0].role === "owner", "the agent hears the tap: archived, by an owner");
    const read = await agent("GET", `/threads/${tid}`);
    check(read.thread.archived === true && read.record.summary === "Bigger tiles, five a row on a phone. Live in v1." && read.record.questions.length === 2, "the agent reads the thread's record");
    const dead = await fetch(`${base}/api/workspaces/${wa.slug}/agent/approvals/${shown.at}`, { headers: { authorization: `Bearer ${key}` } });
    check(dead.status === 404, "the card is no approval: the approval check finds nothing by its message");
    await owner.page.evaluate(() => (document.getElementById("av-log").scrollTop = 0));
    await shoot(owner.page, `${tag}-17-archived-head`);

    // Edit, live to the member's open page.
    await owner.page.click("#av-arch-edit");
    await owner.page.waitForSelector("#av-arch-questions");
    const sizes = await owner.page.evaluate(() => ["av-arch-summary", "av-arch-questions"].map((id) => parseFloat(getComputedStyle(document.getElementById(id)).fontSize)));
    check(sizes.every((px) => px >= 16), `the form's fields are 16px or more, so a phone does not zoom on focus (${sizes.join(", ")})`);
    await owner.page.fill("#av-arch-summary", "Bigger tiles: five a row on a phone, eight on a desk. Live in v1.");
    await owner.page.click("#av-arch-save");
    await owner.page.waitForSelector("#av-arch-form", { state: "detached" });
    await member.page.waitForFunction(() => /eight on a desk/.test(document.querySelector("#av-arch-head")?.innerText || ""), null, { timeout: 8000 });
    check(true, "an edit of the summary lands live for the member");

    // Two edits at once (the owner's other tab saves while this form is open):
    // theirs is shown under the fields, what was typed stays, Save then replaces it.
    await owner.page.click("#av-arch-edit");
    await owner.page.fill("#av-arch-summary", "Typed in this tab.");
    const drawn = (await owner.page.request.get(`${base}/papi/workspaces/${wa.slug}/threads/${tid}`).then((r) => r.json())).record.written.at_ms;
    const elsewhere = await papiPost(owner, `/papi/workspaces/${wa.slug}/threads/${tid}/record`, { summary: "Saved in the other tab.", questions: ["How many tiles are in a row?"], at: drawn });
    check(elsewhere.status === 200, "another tab saves the record first");
    const stale = await papiPost(owner, `/papi/workspaces/${wa.slug}/threads/${tid}/record`, { summary: "From the old one.", questions: [], at: drawn });
    check(stale.status === 409 && JSON.parse(stale.body).error.code === "record_changed", "a save made from the record before it is refused (409 record_changed)");
    await owner.page.waitForSelector("#av-arch-theirs", { timeout: 8000 });
    check(/Saved in the other tab\./.test(await owner.page.locator("#av-arch-theirs").innerText()), "the open form shows the other's words under its fields");
    check((await owner.page.inputValue("#av-arch-summary")) === "Typed in this tab.", "and keeps what was typed");
    await owner.page.fill("#av-arch-summary", "Bigger tiles: five a row on a phone, eight on a desk. Live in v1.");
    await owner.page.click("#av-arch-save");
    await owner.page.waitForSelector("#av-arch-form", { state: "detached" });
    check(/eight on a desk/.test(await owner.page.locator("#av-arch-head").innerText()), "Save, pressed with theirs in view, replaces it");

    // Opened afresh, an archived thread with a record starts at its head.
    await member.page.reload();
    await member.page.waitForSelector("#av-arch-head");
    const headBox = await stableBox(member.page, "#av-arch-head");
    const logNow = await member.page.evaluate(() => {
      const l = document.getElementById("av-log");
      return { top: l.getBoundingClientRect().top, scrollTop: l.scrollTop, more: l.scrollHeight - l.clientHeight };
    });
    check(logNow.more > 100, `the archived thread is longer than the screen (${logNow.more}px more)`);
    check(logNow.scrollTop === 0 && headBox.y >= logNow.top, "opened afresh it starts at its head, not at its newest message");

    // It left the open list; unarchive keeps the record.
    await member.page.goto(`${base}/w/${wa.slug}`);
    await member.page.waitForSelector(".av-item");
    check((await member.page.locator(`a[href$='/t/${tid}']`).count()) === 0, "the archived thread left the open list");

    // The views (docs/client.md, "The threads' views and search"): the
    // rail's title opens them; Archived shows the thread as its record's row.
    {
      const mp = member.page;
      check((await mp.locator("#av-archived").count()) === 0 && (await mp.locator("#av-threads-view").innerText()).trim() === "Open threads", "the list's title says Open threads, and there is no switch");
      await mp.click("#av-threads-view");
      await mp.waitForSelector("#av-threads-menu");
      const names = (await mp.locator("#av-threads-menu .av-menu-row").allInnerTexts()).map((s) => s.trim());
      check(names.join(" | ") === "Open threads | Archived | All threads", `the title opens the three views (${names.join(" | ")})`);
      // The focus moves on the page's next frame: waited for, not read at once.
      const focused = (id) => mp.waitForFunction((want) => document.activeElement && document.activeElement.id === want, id, { timeout: 8000 });
      await focused("av-threads-view-open");
      check(true, "the focus is on the view shown");
      await mp.keyboard.press("ArrowDown");
      await focused("av-threads-view-archived");
      check(true, "the arrows move among them");
      await mp.keyboard.press("Enter");
      const row = mp.locator(`a.is-record[href$='/t/${tid}']`);
      await row.waitFor();
      check((await mp.locator("#av-threads-view").innerText()).trim() === "Archived" && (await mp.locator("#av-threads-menu").count()) === 0, "Enter picks it: the menu closes and the title says Archived");
      const words = await row.innerText();
      check(/Bigger tiles shipped/.test(words) && /eight on a desk/.test(words) && /archived today/.test(words), `an archived thread's row is its record's: title, summary, the day (${words.replace(/\n/g, " / ")})`);
      check((await row.locator(".av-trow-q").count()) === 1 && /\?$/.test((await row.locator(".av-trow-q").innerText()).trim()), "and the first question it answers, as a chip");
      check((await mp.locator(".av-item:not(.is-record)").count()) === 0, "the archived view has no open thread");

      // Its summary rewritten elsewhere: the row follows, live.
      const at = (await owner.page.request.get(`${base}/papi/workspaces/${wa.slug}/threads/${tid}`).then((r) => r.json())).record.written.at_ms;
      const rewritten = await papiPost(owner, `/papi/workspaces/${wa.slug}/threads/${tid}/record`, { summary: "Bigger tiles: five a row on a phone, eight on a desk. Live in v1.", questions: ["How many tiles are in a row?", "Why did the tiles grow?", "Is it live?"], at });
      check(rewritten.status === 200, "the owner rewrites the questions");
      await mp.waitForFunction((id) => /\+2/.test(document.querySelector(`a.is-record[href$='/t/${id}'] .av-trow-n`)?.innerText || ""), tid, { timeout: 8000 });
      check(true, "the row follows live: the first question and +2");

      // The list has no search box: its Search button opens the Search Desk
      // set to threads, which finds the archived thread by its question
      // (test-search is the Desk's own smoke); Escape is the list as it was.
      check((await mp.locator("#av-threads-q").count()) === 0, "the thread list has no search box");
      await mp.click("#av-threads-search");
      await mp.waitForSelector("#av-desk-q");
      check((await mp.getAttribute("#av-desk-in-threads", "aria-pressed")) === "true", "its Search button opens the Search Desk, set to threads");
      await mp.fill("#av-desk-q", "why tiles grow");
      const hit = mp.locator(`#av-desk-r-t${tid}`);
      await hit.waitFor({ timeout: 8000 });
      check(/Why did the tiles grow\?/.test(await hit.innerText()) && (await hit.locator("mark").count()) >= 2, "the archived thread is found by its question, the words marked");
      await mp.keyboard.press("Escape");
      await mp.waitForSelector("#av-desk", { state: "detached" });
      await row.waitFor();
      check((await mp.locator("#av-threads-view").innerText()).trim() === "Archived", "Escape: the list is the view's, as it was left");
      await shoot(mp, `${tag}-17-archived-list`);

      // The agent finds it the same way, and is answered from its questions.
      const foundByAgent = await agent("GET", "/threads?archived=all&q=" + encodeURIComponent("why tiles grow"));
      check(foundByAgent.threads.length >= 1 && foundByAgent.threads[0].id === tid && foundByAgent.threads[0].matched_in.includes("question"), "the agent's search finds it, by a question");
      const answered = await agent("GET", "/doc-questions?q=" + encodeURIComponent("why tiles grow"));
      const fromThread = answered.questions.find((q) => q.kind === "thread" && q.thread_id === tid);
      check(!!fromThread && fromThread.ref === `#${tid}` && fromThread.archived === true, "and its questions answer from the thread, marked as one, with its reference");
      const archivedList = await agent("GET", "/threads?archived=1");
      check(archivedList.threads.some((t) => t.id === tid) && archivedList.threads.every((t) => t.archived), "the agent lists the archived threads alone");

      await mp.click("#av-threads-view");
      await mp.click("#av-threads-view-open");
      await mp.waitForSelector(".av-item:not(.is-record)");
      check((await mp.locator(`a[href$='/t/${tid}']`).count()) === 0, "Open threads again: it is not there");
      // A key pressed the moment the menu is opened, before the focus is
      // in it, is not lost (as the docs' views menu; `DocsMenus.onButtonKey`):
      // an arrow in the same task as the press that opens it moves down
      // from the view shown; Escape on the button with the menu drawn
      // closes it; Down on the closed button opens it.
      await mp.focus("#av-threads-view");
      await mp.evaluate(() => {
        const b = document.getElementById("av-threads-view");
        b.click();
        b.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true, cancelable: true }));
      });
      await focused("av-threads-view-archived");
      check(true, "an arrow pressed as the threads' menu opens, before the focus is in it, moves down from the view shown");
      await mp.evaluate(() => document.getElementById("av-threads-view").dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true, cancelable: true })));
      await mp.waitForSelector("#av-threads-menu", { state: "detached" });
      await focused("av-threads-view");
      check(true, "Escape on the button with the menu open closes it");
      await mp.keyboard.press("ArrowDown");
      await mp.waitForSelector("#av-threads-menu");
      await focused("av-threads-view-open");
      check(true, "and Down on the button opens the menu");
      await mp.keyboard.press("Escape");
      await mp.waitForSelector("#av-threads-menu", { state: "detached" });
    }
    await owner.page.click("#av-unarchive");
    await owner.page.waitForSelector("#av-arch-head", { state: "detached" });
    await owner.page.waitForSelector("#av-archive");
    const reopened = await agent("GET", `/threads/${tid}`);
    check(reopened.thread.archived === false && /eight on a desk/.test(reopened.record.summary), "unarchived: open again, the record kept");
    check((await cards(owner.page).count()) === 1 && (await owner.page.locator(".av-acard button").count()) === 0, "the old card stays, closed");

    // Not ready, and Archive anyway.
    await owner.page.locator(".av-chips .av-chip", { hasText: "Archive?" }).click();
    await owner.page.waitForSelector(".av-acard.is-checking");
    await agent("POST", "/archive-cards", { thread_id: tid, not_ready: true, open: ["A ship card is waiting for an owner."] });
    await owner.page.waitForSelector(".av-acard.is-not_ready", { timeout: 8000 });
    await owner.page.waitForSelector(".av-acard.is-checking", { state: "detached", timeout: 8000 });
    check(/A ship card is waiting for an owner\./.test(await owner.page.locator(".av-acard.is-not_ready").innerText()), "not ready: the card lists what is open");
    check((await tapOf(owner.page, "keep").innerText()).trim() === "Keep open" && (await tapOf(owner.page, "archive").innerText()).trim() === "Archive anyway", "Keep open is the wide button; Archive anyway beside it");
    await shoot(owner.page, `${tag}-18-archive-not-ready`);
    await tapOf(owner.page, "archive").click();
    await owner.page.waitForSelector("#av-arch-head");
    check(/eight on a desk/.test(await owner.page.locator("#av-arch-head").innerText()), "archived anyway: the thread keeps the summary it had");
    check((await lines()).filter((m) => m.kind === "archive_answer").pop().archive.outcome === "archived", "the agent hears that tap too");

    // No agent answers for ten minutes: Archive without a summary.
    const quiet = await agent("POST", "/messages", { title: "A quiet one", text: "Nothing came of this." });
    await owner.page.goto(`${base}/w/${wa.slug}/t/${quiet.thread.id}`);
    await owner.page.waitForSelector("#av-log");
    await owner.page.locator(".av-chips .av-chip", { hasText: "Archive?" }).click();
    await owner.page.waitForSelector(".av-acard.is-checking");
    check((await tapOf(owner.page, "archive").count()) === 0, "while it checks there is only Cancel");
    sql(`UPDATE archive_cards SET inserted_at = inserted_at - interval '11 minutes' WHERE thread_id = ${quiet.thread.id}`);
    await owner.page.reload();
    await owner.page.waitForSelector(".av-acard [data-tap='archive']", { timeout: 8000 });
    check(/No agent has answered for 10 minutes/.test(await cards(owner.page).innerText()), "ten minutes on, the card says no agent answered");
    check((await tapOf(owner.page, "archive").innerText()).trim() === "Archive without a summary", "and offers Archive without a summary");
    await shoot(owner.page, `${tag}-19-archive-no-agent`);
    await tapOf(owner.page, "archive").click();
    await owner.page.waitForSelector("#av-arch-head");
    const bare = await agent("GET", `/threads/${quiet.thread.id}`);
    check(bare.thread.archived === true && bare.record.summary === null && bare.record.questions.length === 0, "archived, with a record that has no summary");
    const late = await fetch(`${base}/api/workspaces/${wa.slug}/agent/archive-cards`, { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify({ thread_id: quiet.thread.id, summary: "Too late." }) });
    check(late.status === 409, "an agent answering after that is told the thread is archived (409)");
  }

  // Unread and the bell: the agent writes in another thread.
  const other = await agent("POST", "/messages", { title: "Release notes", text: "Shall I write the notes?" });
  await member.page.goto(`${base}/w/${wa.slug}`);
  await member.page.waitForSelector("#av-bell-count", { timeout: 8000 });
  check(true, "the member's bell counts the agent's news");
  await shoot(member.page, `${tag}-10-unread-bell`);
  await member.page.click("#av-bell");
  await member.page.waitForSelector("#av-bell-panel");
  await shoot(member.page, `${tag}-11-bell-panel`);
  await member.page.keyboard.press("Escape");
  const bellBefore = await box(member.page, "#av-bell");
  await agent("POST", "/messages", { thread_id: other.thread.id, text: "Still here." });
  // lint-ok: an absence (the bell must not move as the news lands); nothing to poll for
  await member.page.waitForTimeout(600);
  check((await box(member.page, "#av-bell")) === bellBefore, "the bell holds still as news lands");

  // Pin and archive.
  await owner.page.goto(`${base}/w/${wa.slug}`);
  await owner.page.waitForSelector(`#av-pin-${other.thread.id}`);
  if (ownerWidth === 1280) await owner.page.waitForSelector("#av-pane-empty");
  await skeleton("Chat, no thread picked");
  await owner.page.locator(`#av-pin-${other.thread.id}`).click({ force: true });
  await owner.page.waitForFunction((tid) => document.querySelector(`#av-pin-${tid}`)?.getAttribute("aria-pressed") === "true", other.thread.id);
  check(true, "a pin holds");
  await owner.page.goto(`${base}/w/${wa.slug}/t/${other.thread.id}`);
  await owner.page.click("#av-archive");
  await owner.page.goto(`${base}/w/${wa.slug}`);
  await owner.page.waitForSelector(".av-item");
  check((await owner.page.locator(`a[href$='/t/${other.thread.id}']`).count()) === 0, "an archived thread leaves the list");
  await owner.page.click("#av-threads-view");
  await owner.page.click("#av-threads-view-all");
  await owner.page.waitForSelector(`a.is-record[href$='/t/${other.thread.id}']`);
  check(/archived today/.test(await owner.page.locator(`a.is-record[href$='/t/${other.thread.id}']`).innerText()), "All threads brings it back, as an archived row: its title and the day");
  await shoot(owner.page, `${tag}-12-pin-archive`);

  // The numbers the top bar does not show are still in the phone's drawer:
  // the live version on Releases' row (the unread count's room beside Chat).
  if (await owner.page.locator("#nav-open").isVisible()) {
    await owner.page.click("#nav-open");
    await owner.page.waitForSelector("#drawer #nav-releases-count");
    check((await owner.page.textContent("#drawer #nav-releases-count")) === "v1", "the phone's drawer says the live version beside Releases");
    check((await owner.page.locator("#drawer #nav-inbox-count").count()) === 1, "and keeps the unread count's place beside Chat");
    await owner.page.keyboard.press("Escape");
    await owner.page.waitForSelector("#drawer", { state: "detached" });
  }

  // Another workspace: none of the first's threads, its own topics.
  // (On a phone a reader in one workspace has the switcher in the drawer; with more, in the bar.)
  if (!(await owner.page.locator("#workspace-button").isVisible()) && (await owner.page.locator("#nav-open").isVisible())) await owner.page.click("#nav-open");
  await owner.page.click("#workspace-button");
  await owner.page.click(`a[data-slug='${wb.slug}']`);
  await owner.page.waitForSelector(".av-list-empty");
  await until("the second workspace's lobby", () => owner.joins.includes(`w:${wb.id}:lobby`) && owner.leaves.includes(`w:${wa.id}:lobby`));
  check((await owner.page.locator(".av-item").count()) === 0, "the second workspace shows none of the first's threads");
  check(owner.joins.includes(`w:${wb.id}:lobby`) && owner.leaves.includes(`w:${wa.id}:lobby`), "its lobby joined, the first's left");
  await shoot(owner.page, `${tag}-13-second-workspace`);

  // The third account: the unknown page for the workspace and a thread.
  for (const p of [`/w/${wa.slug}`, `/w/${wa.slug}/t/${threadId}`]) {
    const res = await stranger.page.goto(`${base}${p}`);
    check(res.status() === 404, `a stranger at ${p} is answered 404`);
    await stranger.page.waitForSelector("#not-found");
  }
  check(true, "and sees the unknown page");
  await shoot(stranger.page, `${tag}-14-stranger`);
  // A member at a thread id that names nothing: the unknown page, no error.
  await member.page.goto(`${base}/w/${wa.slug}/t/999999`);
  await member.page.waitForSelector("#not-found");
  check(true, "a thread id that names nothing is the unknown page");

  for (const [name, b] of [["owner", owner], ["member", member], ["stranger", stranger]]) {
    check(b.errors.length === 0, `no page errors for the ${name} (${b.errors.join(" | ")})`);
    await b.ctx.close();
  }
}

(async () => {
  await serverUp();
  const browser = await launch();
  try {
    await run(browser, 1280, 390);
    await run(browser, 390, 1280);
    await composerWalk(browser);
    console.log(`test-chat passed; screenshots in ${shots}`);
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
