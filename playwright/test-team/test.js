// The team smoke (playwright/lanes.txt, lane 1): a workspace's people
// against the real server. An owner (1280) makes an invite link in
// Settings; a second browser (390, signed out) opens it, signs up there by
// the six-digit code (the link held on the start, no next) and joins as a
// member at /invite/continue (no token in the address).
// Team: the owner promotes the member and the card's Ship it appears in
// the member's open thread with no reload; a demote takes it away. The
// member asks for an agent of their own, the owner reads it in the bell
// (its badge gone, after a reload too) and approves it in
// Settings, the member reveals the key once (with the CLI's login line)
// and a line written with it reads as "<them>'s agent", AGENT. The owner
// removes the member: the member's browser lands home with one line. The
// last owner cannot demote or leave, said plainly. The owner uploads the
// workspace's logo in Settings: the switcher and the member's open page
// show it, the member has no control, a stranger's fetch is the unknown
// answer, Remove brings the mark back. The owner makes the workspace their
// default on home's list: a fresh load of / opens it, home inside the app
// still lists, cleared it lists again. News in another workspace: the
// closed switcher's dot (the phone's menu button's too), the row's badge,
// the number that workspace's bell says, nothing moved by either; switched
// to, it is gone, and back again it is there until it is read; a person
// removed from a workspace with another's page open loses both. A note the
// owner leaves the member lights the dot on the member's page elsewhere by
// itself, and read on another page of theirs it goes by itself. The top bar is drawn from 1024
// (all six sections in its row, room for the longest names); at 1023, 900
// and 768 it is the phone's slim bar and drawer. Dark (the one scheme). It throws on the first
// thing that is wrong.
//
// The lane's server runs SIGNUP=open (one server for the lane: a setting
// per smoke would need a server per smoke), so the sign-up here proves the
// flow and that the link rides on the start, not that an invite-only
// instance lets the holder in (the server's tests do: test/aveline/sign_in).
//
//   bin/check --smokes                  # or --browser: the lane, made fresh
//   PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/test-team/test.js
//
// Screenshots go to playwright/screenshots/test-team (or $SHOTS).
const { BASE: base, launch, serverUp } = require("../lib/browser");
const { frameHolds, rowHolds } = require("../lib/frame");
const fs = require("fs");
const path = require("path");

const shots = process.env.SHOTS || path.join(__dirname, "..", "screenshots", "test-team");
fs.mkdirSync(shots, { recursive: true });

// A 1x1 PNG: the logo the owner uploads.
const onePixelPng = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

function check(ok, what) {
  if (!ok) throw new Error(`FAILED: ${what}`);
  console.log(`  ok  ${what}`);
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

async function shoot(page, name) {
  await page.waitForTimeout(200); // lint-ok: lets a transition settle before a still, asserts nothing
  await page.screenshot({ path: `${shots}/${name}.png` });
}

async function contextFor(browser, width) {
  const ctx = await browser.newContext({ viewport: { width, height: width < 600 ? 844 : 800 }, colorScheme: "dark", hasTouch: width < 600 });
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  return { ctx, page, errors };
}

async function csrfOf(who) {
  const me = await (await who.page.request.get(`${base}/papi/me`)).json();
  who.csrf = me.csrf;
  who.user = me.user;
  return me;
}

async function papi(who, method, pathname, body) {
  const res = await who.page.request.fetch(`${base}${pathname}`, {
    method,
    headers: { "x-csrf-token": who.csrf, "content-type": "application/json" },
    data: body === undefined ? undefined : body,
  });
  return { status: res.status(), json: await res.json().catch(() => null) };
}

async function lastLogin(page, email) {
  for (let i = 0; i < 80; i++) {
    const res = await page.request.get(`${base}/dev/last-login`);
    if (res.ok()) {
      const body = await res.json();
      if (body.email === email) return body;
    }
    await page.waitForTimeout(100); // lint-ok: polls the dev mailbox, asserts nothing
  }
  throw new Error(`no sign-in mail for ${email}`);
}

// A section of the workspace: the drawer's row on a phone, the bar's tab
// on a wide screen.
async function section(page, key) {
  if (await page.locator("#nav-open").isVisible()) {
    await page.click("#nav-open");
    await page.click(`#nav-${key}`);
  } else {
    await page.click(`#nav-${key}`);
  }
}

// The page reads the threads again (`cause`); the server answers at once,
// and the page has the answer when the returned function is called, which
// then looks (`look`). A list read after that one (a role change asks for
// it again) is newer and would put right what the late one did, so it is
// held until the look is done, and waited for: a route taken off with an
// answer on its way has the answer throw.
async function lateList(page, slug, cause) {
  const held = () => {
    let letGo;
    const gate = new Promise((done) => (letGo = done));
    return { gate, letGo };
  };
  const late = held();
  const newer = held();
  let asked = 0;
  let read = false;
  let came = false;
  await page.route((url) => url.pathname === `/papi/workspaces/${slug}`, async (route) => {
    const first = (asked += 1) === 1;
    const response = await route.fetch();
    if (first) read = true;
    await (first ? late : newer).gate;
    await route.fulfill({ response });
    if (first) came = true;
  });
  await cause();
  await until("the list to be read", async () => read);
  return async (look) => {
    late.letGo();
    await until("the late list", async () => came);
    // Two frames: drawn, if it were to be.
    await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
    await look();
    newer.letGo();
    // This route is the page's only one.
    await page.unrouteAll({ behavior: "wait" });
  };
}

async function main() {
  await serverUp();
  const browser = await launch();
  const id = Date.now().toString(36);
  try {
    // ---- The owner, a workspace, the deployer's key (for a card).
    const owner = await contextFor(browser, 1280);
    await owner.page.goto(`${base}/dev/login-as/${encodeURIComponent(`owner-${id}@example.com`)}?to=/`);
    await owner.page.waitForSelector("#home");
    await csrfOf(owner);
    const made = await papi(owner, "POST", "/papi/workspaces", { name: `Team ${id}`, slug: `team-${id}` });
    check(made.status === 200, "the owner makes a workspace");
    const ws = made.json.workspace;
    const minted = await papi(owner, "POST", `/papi/workspaces/${ws.slug}/agents/deployer`, {});
    check(minted.status === 200, "the owner mints the deployer's key");
    const agentWith = (key) => async (method, pathname, body) => {
      const res = await fetch(`${base}/api/workspaces/${ws.slug}/agent${pathname}`, {
        method,
        headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
        body: body ? JSON.stringify(body) : undefined,
      });
      const text = await res.text();
      if (!res.ok) throw new Error(`agent ${method} ${pathname}: ${res.status} ${text}`);
      return JSON.parse(text);
    };
    const deployer = agentWith(minted.json.key);

    // ---- The invite link, made in Settings, shown once.
    await owner.page.goto(`${base}/w/${ws.slug}/settings`);
    await owner.page.waitForSelector("#settings-invites");
    await owner.page.waitForSelector("#invite-none");
    // The skeleton (playwright/lib/frame.js): the settings have no rail,
    // and the bar's row is where it is in every section.
    await frameHolds(owner.page, check, "Settings", { whole: true });
    await owner.page.click("#invite-create");
    await owner.page.waitForSelector("#invite-link");
    const link = await owner.page.inputValue("#invite-link");
    check(link.startsWith(`${base}/invite/`), "Create link shows the link, once, with Copy");
    await owner.page.waitForSelector("#invite-current");
    check(/made by/.test(await owner.page.textContent("#invite-current")), "the open link says who made it and when it stops");
    await owner.page.locator("#settings-invites").scrollIntoViewIfNeeded();
    await shoot(owner.page, "01-owner-invite-link");

    // ---- The member signs up through it at 390 and joins.
    const member = await contextFor(browser, 390);
    const email = `member-${id}@example.com`;
    let startBody = null;
    member.page.on("request", (r) => {
      if (r.url().endsWith("/papi/auth/start")) startBody = r.postDataJSON();
    });
    await member.page.goto(link);
    await member.page.waitForSelector("#signin-email");
    check((await member.page.textContent("#invite-title")) === `Join Team ${id}`, "the invite page names the workspace");
    check(
      (await member.page.textContent("#invite-lede")) === `You've been invited to Team ${id}. Sign in with your email to join it.`,
      "the invite page says they were invited, to which workspace, and that signing in joins it"
    );
    await shoot(member.page, "02-member-invite-signed-out");
    await member.page.fill("#signin-email", email);
    await member.page.keyboard.press("Enter");
    await member.page.waitForSelector("#signin-code");
    const token = link.split("/invite/")[1];
    check(startBody && startBody.invite === token && !("next" in startBody), "the start carries the link, and no next");
    const mail = await lastLogin(member.page, email);
    await member.page.fill("#signin-code", mail.code);
    await member.page.waitForSelector("#signin-continue");
    await member.page.click("#signin-continue");
    await member.page.waitForSelector("#invite-join");
    check(member.page.url() === `${base}/invite/continue`, "signed in, the join page is /invite/continue: no token in the address");
    await shoot(member.page, "03-member-invite-join");
    await member.page.click("#invite-join");
    await member.page.waitForURL(new RegExp(`/w/${ws.slug}$`));
    await member.page.waitForSelector("#av-inbox");
    await csrfOf(member);
    const memberName = member.user.username;
    check(true, `${memberName} joined through the link, into the workspace`);
    await member.page.goto(link);
    await member.page.waitForSelector("#invite-already");
    check(true, "the link again: already a member, with a way in");
    await member.page.click("#invite-open");
    await member.page.waitForSelector("#av-inbox");
    await section(member.page, "team");
    await member.page.waitForURL(new RegExp(`/w/${ws.slug}/team$`));
    await member.page.locator(".av-member-row", { hasText: "(you)" }).click();
    await member.page.waitForSelector("#av-member-leave");
    check((await member.page.locator("#av-member-promote, #av-member-demote, #av-member-remove").count()) === 0, "a member's own row: Leave, and no owner's controls");
    check((await member.page.locator("#av-team-invite").count()) === 0, "a member's Team has no way to invite links");
    await shoot(member.page, "03b-member-team-own-row");

    // ---- Team: the owner's rail and the member picked.
    await owner.page.goto(`${base}/w/${ws.slug}`);
    await owner.page.waitForSelector("#av-inbox");
    await section(owner.page, "team");
    await owner.page.waitForURL(new RegExp(`/w/${ws.slug}/team$`));
    await owner.page.waitForSelector(".av-member-row >> nth=1");
    const rows = await owner.page.locator(".av-member-row").allInnerTexts();
    check(rows.some((r) => r.includes(memberName) && /MEMBER/.test(r) && r.includes("invited by")), "the rail: the member, their role, who invited them");
    check(rows.some((r) => r.includes("(you)") && /OWNER/.test(r)), "the reader is marked");
    await frameHolds(owner.page, check, "Team, nobody picked");
    await owner.page.waitForSelector("#av-team-events");
    check(/joined/.test(await owner.page.textContent("#av-team-events")), "the owner reads who joined");
    await shoot(owner.page, "04-owner-team");
    // Where invite links are made, from Team: a quiet link to Settings.
    check((await owner.page.textContent("#av-team-invite")) === "Invite people", "an owner's Team points to where invite links are made");
    await owner.page.click("#av-team-invite");
    await owner.page.waitForURL(new RegExp(`/w/${ws.slug}/settings$`));
    await owner.page.waitForSelector("#settings-invites");
    check(true, "Invite people opens Settings, with Members and invites");
    await section(owner.page, "team");
    await owner.page.waitForSelector(".av-member-row >> nth=1");

    // A thread of the member's with a card waiting: no Ship it for a member.
    await member.page.goto(`${base}/w/${ws.slug}`);
    await member.page.click("#av-new");
    await member.page.fill("#av-input", "Can the logo be bigger?");
    await member.page.click("#av-send");
    await member.page.waitForURL(/\/t\/\d+$/);
    const threadId = Number(member.page.url().split("/").pop());
    const card = await deployer("POST", "/approvals", { thread_id: threadId, title: "Ship it", body: "A bigger logo.", ref: `deploy-${"ab".repeat(20)}` });
    const cardId = card.message.id;
    await member.page.waitForSelector(`[data-msg-id='${cardId}']`, { timeout: 8000 });
    check((await member.page.locator(`#av-ship-${cardId}`).count()) === 0, "a member has no Ship it");

    // Promote: Ship it appears in the member's open thread, no reload.
    const memberRow = owner.page.locator(".av-member-row", { hasText: memberName });
    await memberRow.click();
    await owner.page.waitForSelector("#av-member-promote");
    const middles = await owner.page.evaluate(() => ["#av-member-promote", "#av-member-remove"].map((s) => { const b = document.querySelector(s).getBoundingClientRect(); return b.y + b.height / 2; }));
    check(Math.abs(middles[0] - middles[1]) <= 0.5, "Make an owner and Remove from the workspace stand on one line");
    const asMember = await lateList(member.page, ws.slug, () => deployer("POST", "/approvals", { thread_id: threadId, title: "Another", body: "b", ref: "another" }));
    await owner.page.click("#av-member-promote");
    await member.page.waitForSelector(`#av-ship-${cardId}`, { timeout: 8000 });
    check(true, "promoted: the member's Ship it appears live");
    await asMember(async () => check((await member.page.locator(`#av-ship-${cardId}`).count()) === 1, "and a list read before it, come after, does not take it away"));
    await shoot(member.page, "05-member-promoted-live");
    await owner.page.waitForSelector("#av-member-demote");
    const asOwner = await lateList(member.page, ws.slug, () => deployer("POST", "/approvals", { thread_id: threadId, title: "A third", body: "b", ref: "a-third" }));
    await owner.page.click("#av-member-demote");
    await until("Ship it to go", async () => (await member.page.locator(`#av-ship-${cardId}`).count()) === 0);
    check(true, "demoted: it goes, live");
    await asOwner(async () => check((await member.page.locator(`#av-ship-${cardId}`).count()) === 0, "nor does a late one bring it back"));

    // ---- The member's own agent: asked, approved, revealed once, used.
    await member.page.goto(`${base}/w/${ws.slug}/settings`);
    await member.page.waitForSelector("#av-agent-ask");
    check((await member.page.locator("#settings-invites").count()) === 0, "a member has no Members and invites");
    await member.page.click("#av-agent-ask");
    await member.page.click("#av-agent-confirm");
    await member.page.waitForSelector("#av-agent-asked");
    check(/waiting for an owner/.test(await member.page.textContent("#av-agent-asked")), "asked: waiting for an owner");
    await shoot(member.page, "06-member-asked");
    // The owner's bell says it, leads to where it is answered, and opened
    // has cleared its badge, after a reload too.
    await owner.page.goto(`${base}/w/${ws.slug}`);
    await owner.page.waitForSelector("#av-bell-count");
    await owner.page.click("#av-bell");
    const asking = owner.page.locator('.av-bell-item[data-kind="agent"]', { hasText: `${memberName} asked for an agent` });
    await asking.waitFor();
    check((await asking.locator(".av-bell-sub").innerText()).endsWith("· Agents"), "the owner's bell says who asked for an agent");
    await owner.page.waitForSelector("#av-bell-count", { state: "detached" });
    await shoot(owner.page, "07-owner-bell");
    await asking.click();
    await owner.page.waitForSelector("#av-agent-requests button[id^='av-req-approve-']");
    await owner.page.locator("#av-agent-requests").scrollIntoViewIfNeeded();
    await shoot(owner.page, "07-owner-request");
    const counted = owner.page.waitForResponse((r) => r.url().endsWith(`${ws.slug}/bell`));
    await owner.page.reload();
    check((await (await counted).json()).unread === 0, "opened, its badge is gone, and stays gone after a reload");
    await owner.page.waitForSelector("#av-agent-requests button[id^='av-req-approve-']");
    check((await owner.page.locator("#av-bell-count").count()) === 0, "with none drawn");
    await owner.page.locator("#av-agent-requests button[id^='av-req-approve-']").first().click();
    await member.page.waitForSelector("#av-agent-reveal", { timeout: 8000 });
    await member.page.click("#av-agent-reveal");
    await member.page.waitForSelector("#av-agent-token");
    const builderKey = await member.page.inputValue("#av-agent-token");
    check(builderKey.length > 20, "the member's key is shown once");
    const lines = await member.page.textContent("#av-agent-lines");
    check(lines.trim() === `aveline login --api-url ${base} --workspace ${ws.slug}`, "with the CLI's login line, not env lines");
    await member.page.locator("#av-agent-reveal-box").scrollIntoViewIfNeeded();
    await shoot(member.page, "08-member-key-once");
    await member.page.click("#av-agent-done");
    await member.page.waitForSelector("#av-route-mine");
    await member.page.click("#av-route-mine");
    await until("the route to be mine", async () => (await member.page.getAttribute("#av-route-mine", "aria-pressed")) === "true");

    const builder = agentWith(builderKey);
    const who = await builder("GET", "/whoami");
    check(who.agent.kind === "builder", "the key is a builder's (whoami)");
    await member.page.goto(`${base}/w/${ws.slug}`);
    await member.page.click("#av-new");
    await member.page.fill("#av-input", "Over to my agent");
    await member.page.click("#av-send");
    await member.page.waitForURL(/\/t\/\d+$/);
    const mine = Number(member.page.url().split("/").pop());
    await builder("POST", "/messages", { thread_id: mine, text: "Working on it locally." });
    await member.page.waitForFunction(() => /Working on it locally/.test(document.querySelector("#av-log")?.innerText || ""), null, { timeout: 8000 });
    const heads = await member.page.locator(".av-group-head").allInnerTexts();
    check(heads.some((h) => h.includes(`${memberName}'s agent`) && /AGENT/.test(h)), `the line is ${memberName}'s agent's, marked AGENT`);
    await shoot(member.page, "09-member-agent-line");

    // ---- The last owner: no demote, no leave.
    const ownerId = (await papi(owner, "GET", `/papi/workspaces/${ws.slug}/members`)).json.members.find((m) => m.role === "owner").id;
    await owner.page.goto(`${base}/w/${ws.slug}/team/${ownerId}`);
    await owner.page.waitForSelector("#av-member-demote");
    await frameHolds(owner.page, check, "Team, a member picked");
    await owner.page.click("#av-member-demote");
    await until("the refusal", async () => /always has an owner/.test((await owner.page.textContent("#av-member-error")) || ""));
    check(true, "the last owner cannot demote themselves, said plainly");
    await owner.page.click("#av-member-leave");
    await owner.page.click("#av-member-leave-yes");
    await until("the refusal", async () => /always has an owner/.test((await owner.page.textContent("#av-member-error")) || ""));
    check(true, "nor leave");
    await shoot(owner.page, "10-owner-last-owner");

    // ---- The workspace's logo: an owner uploads it in Settings; the
    // switcher shows it, the member's open page too (live), and the member
    // has no control; a stranger's fetch of it is the unknown answer;
    // Remove brings the workspace's letter back.
    const letter = async (page, box) => {
      const tile = page.locator(`${box} .av-logo.is-letter`).first();
      await tile.waitFor();
      return (await tile.innerText()).trim();
    };
    const initial = ws.name.trim().slice(0, 1).toUpperCase();
    const tileSrc = (page, box) => page.getAttribute(`${box} .av-logo img`, "src");
    const drawn = (page, box) => page.evaluate((sel) => { const i = document.querySelector(`${sel} .av-logo img`); return !!i && i.complete && i.naturalWidth > 0; }, box);
    await member.page.goto(`${base}/w/${ws.slug}`);
    await member.page.waitForSelector("#av-inbox");
    check((await letter(member.page, ".av-slim")) === initial && (await member.page.locator(".av-slim .av-logo img").count()) === 0, `with no logo the phone's bar shows the workspace's letter on its colour (${initial})`);
    // The phone's bar for a person in one workspace: the plain name, no caret, no button.
    check((await member.page.locator(".av-slim .av-hop, .av-slim #workspace-button, .av-slim .av-switch-chev").count()) === 0 && (await member.page.textContent("#slim-name")) === ws.name, "a person in one workspace has the plain name: no caret and no button");
    await owner.page.goto(`${base}/w/${ws.slug}/settings`);
    await owner.page.waitForSelector("#logo-upload:not([disabled])");
    check((await letter(owner.page, "#workspace-button")) === initial, "and so does the owner's switcher");
    check((await owner.page.locator("#logo-remove").count()) === 0, "with no logo there is nothing to remove");
    const [chooser] = await Promise.all([owner.page.waitForEvent("filechooser"), owner.page.click("#logo-upload")]);
    await chooser.setFiles({ name: "logo.png", mimeType: "image/png", buffer: Buffer.from(onePixelPng, "base64") });
    await owner.page.waitForSelector("#logo-remove");
    const logo = (await papi(owner, "GET", `/papi/workspaces/${ws.slug}/logo`)).json.logo;
    const logoPath = `/papi/workspaces/${ws.slug}/logo/${logo}`;
    await until("the owner's switcher to show the logo", async () => (await tileSrc(owner.page, "#workspace-button")) === logoPath && (await drawn(owner.page, "#workspace-button")));
    check(true, "an owner uploads a PNG in Settings and the switcher shows it at once");
    await frameHolds(owner.page, check, "Settings, with the workspace's logo in the switcher", { whole: true });
    check(/^Set by .+, just now\.$/.test(await owner.page.textContent("#logo-facts")), "Settings says who set it and when");
    await owner.page.locator("#settings-workspace").scrollIntoViewIfNeeded();
    await shoot(owner.page, "10a-owner-logo-set");
    await until("the member's bar to show the logo", async () => (await tileSrc(member.page, ".av-slim")) === logoPath && (await drawn(member.page, ".av-slim")));
    check(true, "the member's open page shows it too, with no reload");
    await member.page.goto(`${base}/w/${ws.slug}/settings`);
    await member.page.waitForSelector("#settings-agents");
    check((await member.page.locator("#settings-workspace, #logo-upload, #logo-remove").count()) === 0, "a member has no logo control");
    await csrfOf(member);
    const nothing = await member.page.request.get(`${base}/papi/nothing-here`);
    const unknown = { status: nothing.status(), body: await nothing.text() };
    const memberSet = await member.page.request.fetch(`${base}/papi/workspaces/${ws.slug}/logo`, {
      method: "POST",
      headers: { "x-csrf-token": member.csrf },
      multipart: { logo: { name: "logo.png", mimeType: "image/png", buffer: Buffer.from(onePixelPng, "base64") } },
    });
    check(memberSet.status() === unknown.status && (await memberSet.text()) === unknown.body, "a member's own upload gets the unknown answer");
    const stranger = await contextFor(browser, 1280);
    await stranger.page.goto(`${base}/dev/login-as/${encodeURIComponent(`stranger-${id}@example.com`)}?to=/`);
    await stranger.page.waitForSelector("#home");
    const theirs = await stranger.page.request.get(`${base}${logoPath}`);
    check(theirs.status() === unknown.status && (await theirs.text()) === unknown.body, "a stranger's fetch of the logo's address gets the unknown answer, byte for byte");
    const members = await member.page.request.get(`${base}${logoPath}`);
    check(members.status() === 200 && members.headers()["content-type"] === "image/png" && members.headers()["x-content-type-options"] === "nosniff", "a member's fetch is the image, as a PNG, never sniffed");
    await stranger.ctx.close();
    await owner.page.click("#logo-remove");
    await until("the letter to come back", async () => (await owner.page.locator("#workspace-button .av-logo.is-letter").count()) === 1 && (await owner.page.locator("#logo-remove").count()) === 0);
    check(/removed by/.test(await owner.page.textContent("#logo-facts")), "Remove brings the workspace's letter back, and says who removed it");
    await member.page.goto(`${base}/w/${ws.slug}`);
    await member.page.waitForSelector("#av-inbox");
    check((await letter(member.page, ".av-slim")) === initial, "for the member too");
    const gone = await owner.page.request.get(`${base}${logoPath}`);
    check(gone.status() === unknown.status && (await gone.text()) === unknown.body, "the removed logo's address names nothing, even for the owner");

    // ---- Which bar (decision 17). 1024 is the narrowest the top bar is
    // drawn: all seven sections in its row (the six and Search), with room for the longest
    // account name (rowHolds), starting at the split line. Under it, at
    // 1023, 900 and 768, the phone's slim bar: no row, and the menu
    // button's drawer holds the six sections, Settings and the account.
    await owner.page.setViewportSize({ width: 1024, height: 800 });
    await owner.page.goto(`${base}/w/${ws.slug}`);
    await owner.page.waitForSelector(".av-tabsbar > #nav-skills");
    await rowHolds(owner.page, check, "at 1024");
    await shoot(owner.page, "11-owner-1024-row");
    for (const width of [1023, 900, 768]) {
      await owner.page.setViewportSize({ width, height: 800 });
      await owner.page.waitForSelector("#nav-open");
      check((await owner.page.locator(".av-topbar, .av-tabsbar, #nav-more").count()) === 0, `at ${width} there is no top bar and no row: the slim bar`);
      check(await owner.page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), `at ${width} the page does not scroll sideways`);
      await owner.page.click("#nav-open");
      await owner.page.waitForSelector("#drawer");
      const held = await owner.page.locator("#drawer .av-drawer-rows > a").evaluateAll((rows) => rows.map((a) => a.id));
      check(
        ["inbox", "releases", "docs", "queries", "team", "skills"].every((k) => held.includes(`nav-${k}`)) && (await owner.page.locator("#drawer #nav-settings, #drawer #account-button").count()) === 2,
        `at ${width} the drawer holds the six sections, Settings and the account (${held.join(", ")})`,
      );
      if (width === 768) await shoot(owner.page, "11-owner-768-drawer");
      await owner.page.keyboard.press("Escape");
      await owner.page.waitForSelector("#drawer", { state: "detached" });
    }
    await owner.page.setViewportSize({ width: 1280, height: 800 });

    // ---- Remove: the member's browser goes home, with a line.
    await member.page.goto(`${base}/w/${ws.slug}`);
    await member.page.waitForSelector("#av-inbox");
    const memberId = (await papi(owner, "GET", `/papi/workspaces/${ws.slug}/members`)).json.members.find((m) => m.role === "member").id;
    await owner.page.goto(`${base}/w/${ws.slug}/team/${memberId}`);
    await owner.page.waitForSelector("#av-member-remove");
    await owner.page.click("#av-member-remove");
    await owner.page.click("#av-member-remove-yes");
    await member.page.waitForURL(`${base}/`, { timeout: 8000 });
    await member.page.waitForSelector("#home-notice");
    check(/no longer a member/.test(await member.page.textContent("#home-notice")), "removed: the member lands home with one line");
    await shoot(member.page, "12-member-removed-home");
    await owner.page.waitForSelector(".av-member-row");
    await until("the rail to lose them", async () => (await owner.page.locator(".av-member-row").count()) === 1);
    check(true, "the owner's rail has one member left");

    // ---- The default workspace: set on home's list, a fresh load of /
    // opens it; going home inside the app still shows the list; cleared,
    // a fresh load of / is the list again.
    await owner.page.goto(`${base}/w/${ws.slug}`);
    await owner.page.waitForSelector("#av-inbox");
    await owner.page.click("#workspace-button");
    await owner.page.click("#workspace-all");
    await owner.page.waitForSelector("#home-workspaces");
    const mark = `.av-place-item[data-slug="${ws.slug}"]`;
    check((await owner.page.textContent(`${mark} .av-place-default`)) === "Make default", "home's list offers to make a workspace the default");
    const before = await owner.page.locator(`${mark} .av-place-default`).boundingBox();
    await owner.page.click(`${mark} .av-place-default`);
    await owner.page.waitForSelector(`${mark}.is-default`);
    const after = await owner.page.locator(`${mark} .av-place-default`).boundingBox();
    check((await owner.page.textContent(`${mark} .av-place-default`)) === "Default", "the default is marked");
    check(before.x === after.x && before.y === after.y && before.width === after.width && before.height === after.height, "and its control did not move or change size");
    await shoot(owner.page, "13-owner-home-default");
    await owner.page.goto(`${base}/`);
    await owner.page.waitForSelector("#av-inbox");
    check(owner.page.url() === `${base}/w/${ws.slug}`, "a fresh load of / opens the default workspace");
    await owner.page.click("#workspace-button");
    await owner.page.waitForSelector("#workspace-menu");
    // (Its tile, a letter when there is no logo, is drawn and not said.)
    const rowSays = await owner.page.locator(`#workspace-menu [data-slug="${ws.slug}"]`).evaluate((row) => [...row.children].filter((e) => !e.classList.contains("av-logo")).map((e) => e.textContent).join("").trim());
    check(rowSays === ws.name, "the switcher's menu says the workspace's name: no default, no role");
    await owner.page.click("#workspace-all");
    await owner.page.waitForSelector("#home-workspaces");
    check(owner.page.url() === `${base}/` && (await owner.page.locator("#home-new").isVisible()), "going home inside the app still shows the list, and New workspace");
    await owner.page.click(`${mark} .av-place-default`);
    await owner.page.waitForSelector(`${mark}:not(.is-default)`);
    await owner.page.goto(`${base}/`);
    await owner.page.waitForSelector("#home-workspaces");
    check(owner.page.url() === `${base}/`, "cleared: a fresh load of / is the list again");

    // ---- News in another workspace. The owner reads all there is in the
    // first one, opens it with no other to switch to (nothing is asked),
    // then makes a second and is there as three threads come in the first.
    const bellOf = async (slug, who = owner) => (await papi(who, "GET", `/papi/workspaces/${slug}/bell`)).json;
    const readAll = async (slug, who = owner) => {
      const items = (await bellOf(slug, who)).items.map((i) => ({ subject: i.subject, at_ms: i.latest_ms }));
      await papi(who, "POST", `/papi/workspaces/${slug}/bell/read`, { items });
    };
    await readAll(ws.slug);
    let asked = 0;
    owner.page.on("request", (r) => (asked += new URL(r.url()).pathname === "/papi/me/news" ? 1 : 0));
    await owner.page.goto(`${base}/w/${ws.slug}`);
    await owner.page.waitForSelector("#av-inbox");
    await owner.page.click("#workspace-button");
    await owner.page.waitForSelector("#workspace-menu");
    check(asked === 0, "with one workspace nothing is asked of any other");
    const second = (await papi(owner, "POST", "/papi/workspaces", { name: `Second ${id}`, slug: `second-${id}` })).json.workspace;
    await papi(owner, "POST", "/papi/workspaces", { name: "The Northern Lighthouse Restoration and Keepers Society", slug: `long-${id}` });
    const dot = (page, button) => page.locator(`${button} .av-menu-dot.is-on`);
    const badge = (page, slug) => page.locator(`#workspace-menu [data-slug="${slug}"] .av-count`);
    const boxes = (page, selector) => page.locator(selector).evaluateAll((all) => JSON.stringify(all.map((e) => e.getBoundingClientRect())));

    // The answer held back: what is drawn before it is what stays.
    const holdNews = async () => {
      let letGo;
      const held = new Promise((done) => (letGo = done));
      await owner.page.unroute("**/papi/me/news");
      await owner.page.route("**/papi/me/news", async (route) => {
        await held;
        await route.continue();
      });
      return letGo;
    };
    let letGo = await holdNews();
    for (const n of [1, 2, 3]) await deployer("POST", "/messages", { title: `News ${n}`, text: "Something to read." });
    await owner.page.goto(`${base}/w/${second.slug}`);
    await owner.page.waitForSelector("#av-inbox");
    check((await owner.page.getAttribute("#workspace-button", "aria-label")) === `Workspace: ${second.name}`, "before the answer the switcher says its workspace");
    await owner.page.click("#workspace-button");
    await owner.page.waitForSelector("#workspace-menu");
    const parts = "#workspace-button, #workspace-button *:not(.av-menu-dot), #workspace-menu, #workspace-menu a, #workspace-menu .av-menu-name";
    const bare = await boxes(owner.page, parts);
    check((await badge(owner.page, ws.slug).count()) === 0, "and the open menu's rows stand, without a number");
    letGo();
    await badge(owner.page, ws.slug).waitFor();
    const says = (await bellOf(ws.slug)).unread;
    check(says === 3 && (await badge(owner.page, ws.slug).innerText()) === String(says), `the row's badge is what that workspace's bell says (${says})`);
    check((await owner.page.getAttribute(`#workspace-menu [data-slug="${ws.slug}"]`, "aria-label")) === `${ws.name}, 3 new`, "and a screen reader hears it");
    check((await badge(owner.page, second.slug).count()) === 0, "the workspace on screen has none");
    check(await dot(owner.page, "#workspace-button").isVisible(), "the switcher has the dot");
    check((await owner.page.getAttribute("#workspace-button", "aria-label")) === `Workspace: ${second.name}, news in another workspace`, "in words too");
    check((await boxes(owner.page, parts)) === bare, "and nothing moved as they came");
    await shoot(owner.page, "14-owner-news-elsewhere");

    // The phone: the switcher is in the bar, with its dot (or the other
    // workspace's own button and count, once it was opened here); the
    // same badge in its menu, which keeps within the screen.
    await owner.page.setViewportSize({ width: 390, height: 844 });
    await owner.page.keyboard.press("Escape");
    await owner.page.waitForSelector(".av-slim #workspace-button");
    await until("the news in the phone's bar", async () => (await dot(owner.page, ".av-slim #workspace-button").count()) === 1 || (await owner.page.locator(`.av-slim .av-hop[data-slug="${ws.slug}"] .av-count`).count()) === 1);
    check((await owner.page.locator("#nav-open .av-menu-dot").count()) === 0 && (await owner.page.getAttribute("#nav-open", "aria-label")) === "Menu", "a phone: the menu button has no dot of its own");
    await owner.page.waitForSelector("#workspace-menu", { state: "detached" });
    await owner.page.click("#workspace-button");
    await badge(owner.page, ws.slug).waitFor();
    check((await badge(owner.page, ws.slug).innerText()) === "3", "a phone: the switcher in the bar, the badge in its menu");
    const right = async (selector) => owner.page.locator(selector).evaluate((e) => e.getBoundingClientRect().right);
    const [count, menu] = [await right(`#workspace-menu [data-slug="${ws.slug}"] .av-count`), await right("#workspace-menu")];
    check(count < menu && menu <= 390 - 8, `and the menu keeps inside the screen, a long name cut before its badge (${count} < ${menu} <= 382)`);
    await shoot(owner.page, "15-owner-news-elsewhere-390");
    await owner.page.keyboard.press("Escape");

    // ---- The phone's bar: the other workspaces opened on this device,
    // one tap away (docs/client.md, "The phone's bar: the other
    // workspaces"). Nothing kept yet: one workspace opened is no button.
    const hop = (page, slug) => page.locator(`.av-slim .av-hop[data-slug="${slug}"]`);
    const kept = () => owner.page.evaluate(() => Object.keys(localStorage).filter((k) => k.startsWith("av-opened-")).map((k) => JSON.parse(localStorage.getItem(k)).length));
    await owner.page.evaluate(() => Object.keys(localStorage).filter((k) => k.startsWith("av-opened-")).forEach((k) => localStorage.removeItem(k)));
    await owner.page.goto(`${base}/w/${ws.slug}`);
    await owner.page.waitForSelector("#av-inbox");
    await until("the workspace to be kept as opened", async () => (await kept()).join() === "1");
    check((await owner.page.locator(".av-slim .av-hop").count()) === 0 && (await owner.page.locator(".av-slim #workspace-button .av-switch-chev").count()) === 1, "390: one workspace opened on this device: the switcher with its caret in the bar, and no button beside it");
    // The second, by the bar's own list: now the first has a button.
    await owner.page.click(".av-slim #workspace-button");
    await owner.page.waitForSelector("#workspace-menu");
    check((await owner.page.getAttribute("#workspace-button", "aria-expanded")) === "true" && (await owner.page.locator("#drawer").count()) === 0, "the name opens the list under the bar, with no drawer");
    await owner.page.click(`#workspace-menu [data-slug="${second.slug}"]`);
    await owner.page.waitForURL(new RegExp(`/w/${second.slug}$`));
    await hop(owner.page, ws.slug).waitFor();
    await until("its count", async () => (await hop(owner.page, ws.slug).locator(".av-count").count()) === 1);
    const first = await hop(owner.page, ws.slug).evaluate((e) => ({ w: e.getBoundingClientRect().width, h: e.getBoundingClientRect().height, name: e.getAttribute("aria-label"), count: e.querySelector(".av-count").textContent, tag: e.tagName }));
    check(first.w >= 44 && first.h >= 44 && first.name === `Switch to ${ws.name}, 3 new` && first.count === "3" && first.tag === "A", `the other workspace has a button in the bar: 44px, its count, "${first.name}"`);
    check((await owner.page.locator(".av-slim .av-hop").count()) === 1 && (await dot(owner.page, ".av-slim #workspace-button").count()) === 0, "one button, and the switcher's dot is not lit: the button says it");
    const barFits = () => owner.page.evaluate(() => {
      const right = (sel) => document.querySelector(sel).getBoundingClientRect().right;
      return document.documentElement.scrollWidth <= window.innerWidth && right(".av-slim .av-bell") <= window.innerWidth && right(".av-slim-where") <= document.querySelector("#slim-search").getBoundingClientRect().left;
    });
    check(await barFits(), "search and the bell keep their places, and nothing runs past the screen");
    await shoot(owner.page, "15a-owner-390-other-workspace");
    // One tap: the first workspace's threads; the second is the button now.
    await hop(owner.page, ws.slug).click();
    await owner.page.waitForURL(new RegExp(`/w/${ws.slug}$`));
    await owner.page.waitForSelector("#av-inbox");
    await hop(owner.page, second.slug).waitFor();
    check((await owner.page.textContent("#workspace-current")) === ws.name && (await hop(owner.page, ws.slug).count()) === 0 && (await hop(owner.page, second.slug).getAttribute("aria-label")) === `Switch to ${second.name}`, "a tap lands on that workspace's threads; the bar names it, and the one left is the button, with nothing unread");
    await owner.page.reload();
    await owner.page.waitForSelector("#av-inbox");
    await hop(owner.page, second.slug).waitFor();
    check((await kept()).join() === "2", "kept on the device: a reload has the button still");
    for (const width of [320, 390]) {
      await owner.page.setViewportSize({ width, height: 700 });
      check(await barFits(), `${width}: the bar holds`);
    }
    await owner.page.setViewportSize({ width: 1280, height: 800 });
    await owner.page.goto(`${base}/w/${second.slug}`);
    await dot(owner.page, "#workspace-button").waitFor();
    check(true, "a fresh page has the dot by itself, the menu never opened");

    // Switched: gone; and back, it is there until it is read.
    await owner.page.click("#workspace-button");
    await owner.page.click(`#workspace-menu [data-slug="${ws.slug}"]`);
    await owner.page.waitForURL(new RegExp(`/w/${ws.slug}$`));
    await dot(owner.page, "#workspace-button").waitFor({ state: "detached" });
    await owner.page.waitForFunction(() => document.querySelector("#av-bell-count")?.textContent === "3");
    await owner.page.click("#workspace-button");
    await owner.page.waitForSelector("#workspace-menu");
    check((await owner.page.locator("#workspace-menu .av-count").count()) === 0, "switched to, its badge and the dot are gone: its bell says it");
    letGo = await holdNews();
    await owner.page.click(`#workspace-menu [data-slug="${second.slug}"]`);
    await owner.page.waitForURL(new RegExp(`/w/${second.slug}$`));
    await dot(owner.page, "#workspace-button").waitFor();
    check(true, "left again, it has what its bell said, before the server is heard");
    letGo();
    await readAll(ws.slug);
    await owner.page.click("#workspace-button");
    await dot(owner.page, "#workspace-button").waitFor({ state: "detached" });
    check((await owner.page.locator("#workspace-menu .av-count").count()) === 0, "read elsewhere: the menu opens, and it is gone");

    // By itself, on a clock of the smoke's: once a minute, nothing while
    // the tab is hidden, at once when it is seen again.
    const timed = await owner.ctx.newPage();
    let asks = 0;
    let answers = 0;
    const isNews = (r) => new URL(r.url()).pathname === "/papi/me/news";
    timed.on("request", (r) => (asks += isNews(r) ? 1 : 0));
    timed.on("response", (r) => (answers += isNews(r) ? 1 : 0));
    await timed.clock.install();
    const look = (hidden) =>
      timed.evaluate((h) => {
        Object.defineProperty(document, "hidden", { value: h, configurable: true });
        Object.defineProperty(document, "visibilityState", { value: h ? "hidden" : "visible", configurable: true });
        document.dispatchEvent(new Event("visibilitychange"));
      }, hidden);
    const line = timed.waitForEvent("websocket");
    await timed.goto(`${base}/w/${second.slug}`);
    await timed.waitForSelector("#av-inbox");
    await until("the first ask", async () => (await timed.clock.runFor(1000), answers === 1));
    await until("the next", async () => (await timed.clock.runFor(1000), answers === 2));
    await look(true);
    await until("what is on its way to land", async () => answers === asks);
    const sofar = asks;
    const hint = (await line).waitForEvent("framereceived", (f) => /"me","look"/.test(String(f.payload)));
    await deployer("POST", "/messages", { title: "Later", text: "Something more." });
    await hint;
    await timed.clock.runFor(300000);
    check(asks === sofar, "a hidden tab asks nothing in five minutes, not for news either");
    await look(false);
    await until("the ask as it is seen again", async () => answers === sofar + 1);
    await dot(timed, "#workspace-button").waitFor();
    check(asks === sofar + 1, "seen again, it asks once and shows the dot");
    await readAll(ws.slug);
    const menuAsks = timed.waitForRequest((r) => isNews(r) && new URL(r.url()).search === "");
    await timed.click("#workspace-button");
    await menuAsks;
    await dot(timed, "#workspace-button").waitFor({ state: "detached" });
    check(true, "and of them all as the menu opens: read elsewhere, the dot is gone");
    await timed.close();

    // Removed from a workspace while a page of another is open: its badge
    // and the dot go by themselves. (Its row stays until the page is
    // loaded again; pressed, it leads home, which says so.)
    await member.page.setViewportSize({ width: 1280, height: 800 });
    const own = (await papi(member, "POST", "/papi/workspaces", { name: `Own ${id}`, slug: `own-${id}` })).json.workspace;
    const again = (await papi(owner, "POST", `/papi/workspaces/${ws.slug}/invites`, {})).json;
    const accepted = await papi(member, "POST", `/papi/invites/${again.token}/accept`, {});
    check(accepted.status === 200, "the member has a workspace of their own, and is let into the first again");

    // At once: two pages of theirs left alone, one in each workspace. A
    // note the owner leaves them in the first reaches the page in the second
    // within seconds, the menu never touched, and goes as it is read on the
    // other page.
    await readAll(ws.slug, member);
    const apart = await member.ctx.newPage();
    await apart.setViewportSize({ width: 1280, height: 800 });
    const asksOf = [];
    apart.on("request", (r) => isNews(r) && asksOf.push(new URL(r.url()).search));
    // Every ask of this page about its reader, with its time: said if the
    // step fails, so the cause can be read off.
    const began = Date.now();
    const timeline = [];
    const note = (what) => timeline.push(`${Date.now() - began} ${what}`);
    let firstAsked = 0;
    let listening = 0;
    apart.on("request", (r) => {
      if (isNews(r) && !firstAsked) firstAsked = Date.now();
      if (isNews(r) || new URL(r.url()).pathname === "/papi/me") note(`ask ${new URL(r.url()).pathname}${new URL(r.url()).search}`);
    });
    const heard = apart
      .waitForEvent("websocket")
      .then((socket) => socket.waitForEvent("framereceived", (f) => /"me","phx_reply",\{"status":"ok"/.test(String(f.payload))))
      .then(() => {
        listening = Date.now();
        note("listening");
      });
    const firstNews = apart.waitForResponse((r) => isNews(r.request()));
    await apart.goto(`${base}/w/${own.slug}`);
    await heard;
    await firstNews;
    // The page asks about all its workspaces a second after it is come to,
    // and its socket usually listens well before that. On a busy machine
    // the socket may begin to listen only after that ask has gone: then
    // the page asks about them all once more, rightly (a note that came
    // between the two was not heard; News.step, `Nudged []`). That ask is
    // the page's start, not the note's: it is waited for here, so that
    // what is counted from `quiet` on is what the note alone made it ask.
    if (listening > firstAsked - 300) {
      note("listening came after the first ask: the ask about all is awaited");
      await apart.waitForResponse((r) => isNews(r.request()), { timeout: 8000 }).catch(() => note("no second ask about all came"));
    }
    const quiet = asksOf.length;
    note(`quiet (${quiet} asked)`);
    const reading = await member.ctx.newPage();
    await reading.goto(`${base}/w/${ws.slug}`);
    await reading.waitForSelector("#av-inbox");
    const told = (await papi(owner, "POST", `/papi/workspaces/${ws.slug}/threads`, { text: `@${memberName} this is for you` })).json;
    note("told (the owner's note is posted)");
    const since = Date.now();
    await dot(apart, "#workspace-button").waitFor({ timeout: 6000 });
    const took = Date.now() - since;
    check(took < 6000, `news in another workspace lights the dot by itself (${took} ms)`);
    check(asksOf.slice(quiet).every((q) => q === `?workspace=${ws.slug}`), `only that workspace was asked about (${asksOf.slice(quiet).join(" ")}) [${timeline.join(" | ")}]`);
    await apart.click("#workspace-button");
    check((await badge(apart, ws.slug).innerText()) === String((await bellOf(ws.slug, member)).unread), "and the badge is that workspace's bell");
    await apart.keyboard.press("Escape");
    await reading.goto(`${base}/w/${ws.slug}/t/${told.thread.id}`);
    const read = Date.now();
    await dot(apart, "#workspace-button").waitFor({ state: "detached", timeout: 8000 });
    check(true, `read on another page, it goes by itself (${Date.now() - read} ms)`);
    await reading.close();
    await apart.close();

    await deployer("POST", "/messages", { title: "For everybody", text: "One more." });
    await member.page.goto(`${base}/w/${own.slug}`);
    await dot(member.page, "#workspace-button").waitFor();
    await member.page.click("#workspace-button");
    await badge(member.page, ws.slug).waitFor();
    check(Number(await badge(member.page, ws.slug).innerText()) > 0, "its news is said on a page of their own");
    await member.page.keyboard.press("Escape");
    const removed = await papi(owner, "DELETE", `/papi/workspaces/${ws.slug}/members/${memberId}`);
    check(removed.status === 200, "the owner removes them, their page of the other still open");
    // The answer about their workspaces no longer names it: who they are
    // is asked again, and it goes from the switcher, with no reload.
    await dot(member.page, "#workspace-button").waitFor({ state: "detached", timeout: 15000 });
    await until("the workspace to go from the switcher", async () => {
      await member.page.keyboard.press("Escape");
      if (!(await member.page.locator("#workspace-button").isVisible()) && (await member.page.locator("#nav-open").isVisible())) await member.page.click("#nav-open");
      await member.page.click("#workspace-button");
      await member.page.waitForSelector("#workspace-menu");
      return (await member.page.locator(`#workspace-menu [data-slug="${ws.slug}"]`).count()) === 0;
    });
    check((await member.page.locator(".av-hop").count()) === 0, "the dot goes by itself, and the workspace from the switcher (and the bar's buttons)");
    await member.page.keyboard.press("Escape");

    // ---- Last, as it asks the most of the server: every page come to
    // asks what the reader's other workspaces have, and an account is let
    // twenty such asks a minute (docs/api.md, "News in your workspaces").
    // These hops, done earlier, used that up for the steps about news
    // after them, which then heard "That's a lot at once" (429) and
    // waited a minute they did not have.
    // One spot under the thumb goes there and back: the first button (the
    // workspace last come from) is in one place whatever the length of the
    // name beside it, and with one button or two. A long name and a short
    // one, the same coordinates six times, at 390 and at 768.
    const long = (await papi(owner, "POST", "/papi/workspaces", { name: `Northern Lighthouse Field Operations ${id}`, slug: `northern-${id}` })).json.workspace;
    const firstSlot = () => owner.page.locator(".av-slim .av-hops .av-hop").first().evaluate((e) => { const r = e.getBoundingClientRect(); return { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2), slug: e.dataset.slug }; });
    const settled = async (slug) => {
      await until(`the hop to land on ${slug} (at ${owner.page.url()})`, async () => new URL(owner.page.url()).pathname === `/w/${slug}`);
      // lint-ok: the buttons take no tap for 400 ms after one; the next tap must come after it
      await owner.page.waitForTimeout(500);
      await owner.page.waitForSelector(".av-slim .av-hops:not(.is-held) .av-hop");
    };
    for (const width of [390, 768]) {
      await owner.page.setViewportSize({ width, height: 700 });
      await owner.page.goto(`${base}/w/${ws.slug}`);
      await owner.page.waitForSelector(".av-slim .av-hop");
      const oneButton = await firstSlot();
      await owner.page.goto(`${base}/w/${long.slug}`);
      await owner.page.waitForSelector(".av-slim .av-hop + .av-hop");
      const spot = await firstSlot();
      check(spot.slug === ws.slug && spot.x === oneButton.x, `${width}: the first button is where it was with one button, now there are two and the name is long (x ${oneButton.x}, ${spot.x})`);
      const went = [];
      const places = [];
      for (let tap = 0; tap < 6; tap++) {
        const expected = tap % 2 === 0 ? ws.slug : long.slug;
        await owner.page.mouse.click(spot.x, spot.y);
        await settled(expected);
        went.push(new URL(owner.page.url()).pathname.split("/")[2]);
        places.push((await firstSlot()).x);
      }
      check(went.join() === [ws.slug, long.slug, ws.slug, long.slug, ws.slug, long.slug].join(), `${width}: six taps on one spot go between the last two workspaces, there and back`);
      check(places.every((x) => x === spot.x), `${width}: and the button never moved (${places.join()})`);
      check(await barFits(), `${width}: the bar holds with two buttons and a long name`);
      const targets = await owner.page.evaluate(() => {
        const box = (e) => e.getBoundingClientRect();
        const hops = [...document.querySelectorAll(".av-slim .av-hop")].map(box).sort((a, b) => a.left - b.left);
        const badge = [...document.querySelectorAll(".av-slim .av-hop .av-count")].every((c) => box(c).right <= box(c.closest(".av-hop")).right && box(c).top >= box(c.closest(".av-hop")).top);
        return { between: hops[1].left - hops[0].right, search: box(document.querySelector("#slim-search")).left - hops[1].right, badge };
      });
      check(targets.between >= 8 && targets.search >= 8 && targets.badge, `${width}: 8px between the buttons and before search, each count inside its button (${targets.between}, ${targets.search})`);
    }
    // A double tap is one switch: the second tap, on the button now under
    // the same spot, is not taken.
    const twice = await firstSlot();
    const from = new URL(owner.page.url()).pathname.split("/")[2];
    await owner.page.mouse.click(twice.x, twice.y);
    await owner.page.mouse.click(twice.x, twice.y, { delay: 20 });
    await settled(twice.slug);
    // lint-ok: the held time must pass before saying no second switch came
    await owner.page.waitForTimeout(600);
    check(new URL(owner.page.url()).pathname.split("/")[2] === twice.slug && twice.slug !== from, "a double tap on a button is one switch, not there and back");
    await owner.page.mouse.click(twice.x, twice.y);
    await settled(from);
    check(true, "and a tap after that goes back");

    // Going back and forth for a while: twenty-five hops within a minute,
    // by somebody new (the owner's asks of the last minute are the steps
    // above, and an account has twenty). A hop does not ask what the other
    // workspaces have: the answer held is kept while it cools, and all are
    // asked about when its pause is over. So none is refused; and
    // something new in the other workspace still shows on its button,
    // while hopping and after.
    const hopper = await contextFor(browser, 390);
    await hopper.page.goto(`${base}/dev/login-as/${encodeURIComponent(`hopper-${id}@example.com`)}?to=/`);
    await hopper.page.waitForSelector("#home");
    await csrfOf(hopper);
    const hopHome = (await papi(hopper, "POST", "/papi/workspaces", { name: `Hop ${id}`, slug: `hop-${id}` })).json.workspace;
    const pass = (await papi(owner, "POST", `/papi/workspaces/${ws.slug}/invites`, {})).json;
    check((await papi(hopper, "POST", `/papi/invites/${pass.token}/accept`, {})).status === 200, "somebody new, in a workspace of their own and the owner's");
    const newsOf = [];
    hopper.ctx.on("response", (r) => isNews(r.request()) && newsOf.push(r.status()));
    await hopper.page.goto(`${base}/w/${hopHome.slug}`);
    await hopper.page.waitForSelector("#av-inbox");
    await hopper.page.goto(`${base}/w/${ws.slug}`);
    await hopper.page.waitForSelector(`.av-slim .av-hops .av-hop[data-slug="${hopHome.slug}"]`);
    const thumb = await hopper.page.locator(".av-slim .av-hops .av-hop").first().evaluate((e) => ({ x: Math.round(e.getBoundingClientRect().left + 22), y: Math.round(e.getBoundingClientRect().top + 22) }));
    const unreadOn = async () => Number(((await hop(hopper.page, ws.slug).getAttribute("aria-label")) || "").match(/, (\d+) new$/)?.[1] || 0);
    const shows = async (what) => {
      const before = await unreadOn();
      const since = Date.now();
      await deployer("POST", "/messages", { title: what, text: "Something new." });
      await until(`${what}: the count on the button to grow`, async () => (await unreadOn()) > before);
      return Date.now() - since;
    };
    const hopsBegan = Date.now();
    let during = 0;
    for (let tap = 0; tap < 25; tap++) {
      const to = tap % 2 === 0 ? hopHome.slug : ws.slug;
      await hopper.page.mouse.click(thumb.x, thumb.y);
      await until(`hop ${tap + 1} to land on ${to}`, async () => new URL(hopper.page.url()).pathname === `/w/${to}`);
      // lint-ok: the buttons take no tap for 400 ms after one; the next tap must come after it
      await hopper.page.waitForTimeout(500);
      await hopper.page.waitForSelector(".av-slim .av-hops:not(.is-held) .av-hop");
      if (tap === 12) during = await shows("While hopping");
    }
    const hopsTook = Date.now() - hopsBegan;
    check(hopsTook < 60000, `twenty-five hops in a minute (${Math.round(hopsTook / 1000)} s)`);
    check(!newsOf.includes(429) && newsOf.length <= 8, `and no ask about the other workspaces was refused: ${newsOf.length} asked, not one a hop (${newsOf.join(" ")})`);
    check(during < 8000, `something new in the other workspace shows on its button while hopping (${during} ms)`);
    const afterwards = await shows("After hopping");
    check(afterwards < 8000 && !newsOf.includes(429), `and after (${afterwards} ms; ${newsOf.length} asked in all)`);
    check(hopper.errors.length === 0, `no page errors for the one hopping (${hopper.errors.join("; ")})`);
    await hopper.ctx.close();
    await owner.page.setViewportSize({ width: 1280, height: 800 });

    for (const [w, name] of [[owner, "owner"], [member, "member"]]) {
      check(w.errors.length === 0, `no page errors for the ${name} (${w.errors.join("; ")})`);
    }
  } finally {
    await browser.close();
  }
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
