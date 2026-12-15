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
// kept across a reload, sent, read by the agent);
// unread and the bell; pin and archive; another workspace's list and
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
const { BASE: base, launch, serverUp, stableBox } = require("../lib/browser");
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
  // posts a real 2 by 2 grid; the member picks a cell, moves, notes
  // another, closes the viewer (the grid's line says the review is in
  // progress), reloads (the draft is still there) and sends; the review
  // lands live on both pages, a row of it opens that cell, the agent's
  // inbox holds the line with its words and its structure, and a stranger
  // gets nothing.
  await until("the owner's page, loaded again, to be subscribed to the thread", () => owner.joined.filter((t) => t === threadTopic).length >= 2);
  const mocks = new FormData();
  mocks.set("thread_id", String(threadId));
  mocks.set("text", "Two looks, two pages.");
  mocks.set(
    "grid",
    JSON.stringify({
      variants: ["Calm", "Bold"],
      pages: ["Home", "Settings"],
      cells: [
        { variant: "Calm", page: "Home", image: 0 },
        { variant: "Bold", page: "Home", image: 1 },
        { variant: "Calm", page: "Settings", image: 2 },
        { variant: "Bold", page: "Settings", image: 3 },
      ],
    }),
  );
  for (let i = 0; i < 4; i++) mocks.append("images[]", new Blob([fs.readFileSync(png)], { type: "image/png" }), `mock-${i}.png`);
  const gridRes = await fetch(`${base}/api/workspaces/${wa.slug}/agent/messages`, { method: "POST", headers: { authorization: `Bearer ${key}` }, body: mocks });
  check(gridRes.status === 200, "the agent posts a 2 by 2 grid of mocks through its key");
  const gridMessage = (await gridRes.json()).message;
  const gridId = gridMessage.id;
  const [calmHome, boldHome] = gridMessage.file_ids;
  const reviewer = member.page;
  const lineSel = `#av-review-line-${gridId}`;
  const where = (p, name) => p.waitForFunction((n) => document.querySelector(".av-viewer-where-names")?.textContent === n, name, { timeout: 8000 });
  const pressed = (p, value) => p.waitForFunction((v) => document.querySelector("#av-viewer-pick")?.getAttribute("aria-pressed") === v, value, { timeout: 8000 });
  await reviewer.waitForSelector(lineSel, { timeout: 8000 });
  check((await reviewer.textContent(lineSel)) === "Open a mock to pick it or leave a note", "the grid lands live for the member, with the way in to a review under it");
  const lineBox = await box(reviewer, lineSel);
  await reviewer.click(`#av-thumb-${calmHome}`);
  await reviewer.waitForSelector("#av-viewer-pick");
  await where(reviewer, "Calm \u00b7 Home");
  const pickBox = await box(reviewer, "#av-viewer-pick");
  const stageBox = await box(reviewer, ".av-viewer-frame");
  await reviewer.click("#av-viewer-pick");
  await pressed(reviewer, "true");
  check((await box(reviewer, "#av-viewer-pick")) === pickBox, "Pick, pressed, keeps its box");
  await reviewer.click("#av-viewer-next");
  await where(reviewer, "Bold \u00b7 Home");
  await pressed(reviewer, "false");
  check((await reviewer.inputValue("#av-viewer-note")) === "", "the next cell starts with no note of its own");
  await reviewer.fill("#av-viewer-note", "Too loud for a first screen");
  await reviewer.press("#av-viewer-note", "ArrowLeft");
  await reviewer.press("#av-viewer-note", "p");
  check((await reviewer.textContent(".av-viewer-where-names")) === "Bold \u00b7 Home", "an arrow in the note moves the caret, not the cell");
  check((await reviewer.inputValue("#av-viewer-note")) === "Too loud for a first scree" + "pn", "and P there is a letter");
  await reviewer.fill("#av-viewer-note", "Too loud for a first screen");
  await reviewer.press("#av-viewer-note", "Escape");
  await reviewer.waitForFunction(() => document.activeElement?.id === "av-viewer-root");
  check((await reviewer.locator(".av-viewer").count()) === 1, "Escape in the note leaves the field; the viewer stays");
  // The note with the focus: two lines on a narrow screen, growing upward; nothing beside it moves.
  const noteBox = (await box(reviewer, "#av-viewer-note")).split(",").map(Number);
  await reviewer.focus("#av-viewer-note");
  const narrow = reviewer.viewportSize().width < 600;
  await reviewer.waitForFunction((h) => Math.round(document.querySelector("#av-viewer-note").getBoundingClientRect().height) === h, narrow ? 66 : 44);
  const grown = (await box(reviewer, "#av-viewer-note")).split(",").map(Number);
  check(
    grown[0] === noteBox[0] && grown[2] === noteBox[2] && grown[1] + grown[3] === noteBox[1] + noteBox[3],
    narrow ? "with the focus the note is two lines tall, grown upward from the same foot" : "with the focus the note keeps its one line on a wide screen",
  );
  check((await box(reviewer, "#av-viewer-pick")) === pickBox && (await box(reviewer, ".av-viewer-frame")) === stageBox, "and neither Pick nor the image's stage moved");
  await reviewer.press("#av-viewer-note", "Enter");
  await reviewer.waitForFunction(() => document.activeElement?.id === "av-viewer-root");
  check((await reviewer.inputValue("#av-viewer-note")) === "Too loud for a first screen", "Enter in the note leaves the field and writes no line break");
  check((await box(reviewer, "#av-viewer-note")).split(",")[3] === String(noteBox[3]), "and the note is one line again");
  await reviewer.keyboard.press("p");
  await pressed(reviewer, "true");
  await reviewer.keyboard.press("p");
  await pressed(reviewer, "false");
  check(true, "P picks and unpicks the open cell");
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
  check((await reviewer.textContent(lineSel)) === "Review in progress: 1 picked, 1 note", "with the viewer closed, the grid's line says the review is in progress");
  check((await box(reviewer, lineSel)).split(",")[3] === lineBox.split(",")[3], "the line keeps its height");
  await reviewer.reload();
  await reviewer.waitForSelector(`${lineSel}.is-draft`, { timeout: 8000 });
  check((await reviewer.textContent(lineSel)) === "Review in progress: 1 picked, 1 note", "after a reload the draft is still there");
  const draftId = await reviewer.evaluate(() => JSON.parse(localStorage.getItem(Object.keys(localStorage).find((k) => k.startsWith("av-review-")))).id);
  check(/^[0-9a-f]{32}$/.test(draftId), "kept with an id of its own, random");
  await until("the member's page, loaded again, to be subscribed to the thread", () => member.joined.filter((t) => t === threadTopic).length >= 2);
  check((await owner.page.locator(`${lineSel}.is-draft`).count()) === 0, "the draft is the member's alone: the owner's page shows none");
  // A second tab of the member's on the same thread reads the same kept draft.
  const secondTab = await member.ctx.newPage();
  await secondTab.goto(reviewer.url());
  await secondTab.waitForSelector(`${lineSel}.is-draft`, { timeout: 8000 });
  check((await secondTab.textContent(lineSel)) === "Review in progress: 1 picked, 1 note", "a second tab shows the same draft");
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
  check((await reviewer.textContent(lineSel)) === "Open a mock to pick it or leave a note", "sent, the draft is gone from the grid's line");
  check((await reviewer.evaluate(() => Object.keys(localStorage).filter((k) => k.startsWith("av-review-")).length)) === 0, "and from this browser");
  await secondTab.waitForFunction((sel) => document.querySelector(sel)?.textContent === "Open a mock to pick it or leave a note", lineSel, { timeout: 8000 });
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
  await owner.page.click("#av-archived");
  await owner.page.waitForSelector(`a[href$='/t/${other.thread.id}']`);
  check(true, "Show archived brings it back");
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
  if (await owner.page.locator("#nav-open").isVisible()) await owner.page.click("#nav-open");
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
    console.log(`test-chat passed; screenshots in ${shots}`);
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
