// The chat smoke (playwright/lanes.txt, lane 1, after test-signin): a
// workspace's page against the real server. An owner and a member of one
// workspace in two browsers (1280 and 390, then swapped) and a third
// account that is a member of nothing; the deployer's key minted in the
// page (Connect agent); the agent driven over its own API with that key
// (fetch). The agent's message live in both browsers; a person's image
// and reaction; a card the member cannot ship and the server refuses
// them, the owner ships, `approved` and `spend`; a release with who
// recorded it; a form answered in the browser and read by the agent;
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
// `visible` px and sits `offset` px down the layout viewport (the browser
// panned it to keep the caret in view), while the layout viewport
// (innerHeight, 100dvh) keeps its height; the visual viewport says so (its
// resize and its scroll). A real keyboard cannot be emulated; this is what
// workspace.js reads of one. `null` puts the viewport back.
async function keyboard(page, visible, offset = 0) {
  await page.evaluate(([h, top]) => {
    const vv = window.visualViewport;
    if (h === null) {
      delete vv.height;
      delete vv.offsetTop;
    } else {
      Object.defineProperty(vv, "height", { configurable: true, get: () => h });
      Object.defineProperty(vv, "offsetTop", { configurable: true, get: () => top });
    }
    vv.dispatchEvent(new Event("resize"));
    vv.dispatchEvent(new Event("scroll"));
  }, [visible, offset]);
  const want = visible === null ? "" : `${visible}px`;
  await until(`--av-vh to be "${want}"`, () => page.evaluate((v) => document.documentElement.style.getPropertyValue("--av-vh") === v, want));
}

// In an open thread on a phone, with the keyboard up: the frame sits
// exactly on the visual viewport (so the document has nothing to scroll
// and cannot carry the composer away), the composer sits on the keyboard,
// and a document that does scroll is put back at its top. The same with
// the visual viewport panned down the layout one: the bar at the top of
// what the reader sees, the composer at its bottom. With the keyboard down
// again, the page is the screen's height as before.
async function keyboardWalk(page, tag) {
  const top = (b) => Math.round(b.y);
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
  // The visual viewport panned 60px down the layout one.
  const offset = 60;
  await keyboard(page, visible, offset);
  await until(`the frame's top to follow the view (${offset}px)`, () => page.evaluate((o) => Math.round(document.querySelector(".av-shell").getBoundingClientRect().top) === o, offset));
  const frame = await stableBox(page, ".av-shell");
  check(top(frame) === offset, `with the view panned ${offset}px, the frame's top is where the view starts`);
  check(bottom(frame) === offset + visible, `and its bottom where the view ends (${offset + visible}px)`);
  check(top(await stableBox(page, ".av-slim")) === offset, "the bar is at the top of what the reader sees");
  check(bottom(await stableBox(page, "#av-foot")) === offset + visible, "and the composer sits on the keyboard");
  await shoot(page, `${tag}-keyboard-panned`);
  await keyboard(page, null);
  const after = await stableBox(page, ".av-shell");
  check(top(after) === 0 && bottom(after) === full, "with the keyboard down, the frame is the screen again");
  check((await box(page, "#av-foot")) === before, "and the composer is where it was");
  check((await page.evaluate(() => document.documentElement.classList.contains("av-fit"))) === false, "and the root no longer says a keyboard is up");
}

// The viewport readout (assets/js/workspace/viewport_debug.js; temporary):
// drawn only when the address asks, kept for the tab, and taken away.
async function readoutWalk(page) {
  await page.waitForSelector(".av-bar");
  check((await page.locator("#av-vv-readout").count()) === 0, "no viewport readout unless asked");
  await page.goto(`${base}/?vv=1`);
  await page.waitForSelector("#av-vv-readout");
  const words = await page.locator("#av-vv-readout").innerText();
  check(/vv \d+x\d+/.test(words) && /kb pin/.test(words), "?vv=1 draws the viewport readout, and the keyboard's fit is on");
  await page.goto(`${base}/`);
  await page.waitForSelector("#av-vv-readout");
  check(true, "and the tab keeps it");
  await page.goto(`${base}/?vv=0`);
  await page.waitForSelector(".av-bar");
  check((await page.locator("#av-vv-readout").count()) === 0, "?vv=0 takes it away");
}

// `?kb=native` (as temporary as the readout): the keyboard's fit is off for
// that tab, so under the same keyboard the frame stays the screen's height
// and nothing is pinned. In a tab of its own (the choice is the tab's), so
// the walk's page keeps its fit and its socket.
async function nativeWalk(ctx, url) {
  const page = await ctx.newPage();
  await page.goto(`${url}?kb=native&vv=1`);
  await page.waitForSelector("#av-foot");
  const full = await page.evaluate(() => window.innerHeight);
  await page.evaluate((h) => {
    const vv = window.visualViewport;
    Object.defineProperty(vv, "height", { configurable: true, get: () => h });
    Object.defineProperty(vv, "offsetTop", { configurable: true, get: () => 60 });
    vv.dispatchEvent(new Event("resize"));
    vv.dispatchEvent(new Event("scroll"));
  }, full - 336);
  // The readout draws on the same events: once it shows the keyboard's
  // height, the fit has had its turn too.
  await until("the readout to show the keyboard", () => page.evaluate((h) => new RegExp(`x${h} off 60`).test(document.getElementById("av-vv-readout").textContent), full - 336));
  const frame = await stableBox(page, ".av-shell");
  const root = await page.evaluate(() => [document.documentElement.classList.contains("av-fit"), document.documentElement.style.getPropertyValue("--av-vh")]);
  check(Math.round(frame.y) === 0 && Math.round(frame.height) === full && root[0] === false && root[1] === "", "?kb=native: under the same keyboard the frame stays the screen's height, nothing pinned");
  check(/kb native/.test(await page.locator("#av-vv-readout").innerText()), "and the readout says so");
  await page.close();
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
  const heads = await member.page.locator(".av-group-head").allInnerTexts();
  check(heads.some((h) => /The deployer/.test(h) && /AGENT/.test(h)), "it is the deployer's, marked AGENT");
  check(heads.some((h) => /OWNER/.test(h) && !/AGENT/.test(h)), "the owner's line, to the member, wears OWNER, not AGENT");
  await shoot(owner.page, `${tag}-02-agent-live-owner`);
  await shoot(member.page, `${tag}-03-agent-live-member`);

  // The phone's keyboard, in the open thread.
  await keyboardWalk(ownerWidth < 600 ? owner.page : member.page, tag);
  await nativeWalk((ownerWidth < 600 ? owner : member).ctx, `${base}/w/${wa.slug}/t/${threadId}`);
  await readoutWalk(stranger.page);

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
