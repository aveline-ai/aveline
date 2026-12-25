// The sign-in smoke (playwright/lanes.txt, lane 1): sign in by code and
// by link through the dev mailbox, the username at first sign-in, the
// session cookie, a workspace made, a reload, log out, log out everywhere,
// a stranger at the workspace's address; at 390 and 1280 wide, dark (the
// one scheme); plus stills at 320 and 844x390. It throws on the first thing that
// is wrong.
//
// It runs on a server of its own on a fresh database (playwright/lib/guard.js):
//
//   bin/check --smokes                  # or --browser: the lane, made fresh
//   PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/test-signin/test.js
//
// The server is a dev build (the dev routes read the mailed sign-in), whose
// SIGNUP defaults to open, so the smoke makes its own accounts; production's
// closed default does not reach it. Screenshots go to
// playwright/screenshots/test-signin (or $SHOTS).
const { BASE: base, launch, serverUp, stableBox } = require("../lib/browser");
const fs = require("fs");
const path = require("path");

const shots = process.env.SHOTS || path.join(__dirname, "..", "screenshots", "test-signin");
fs.mkdirSync(shots, { recursive: true });
const run = Date.now().toString(36);

// Over plain http (dev) the session cookie cannot be Secure, so it is not
// the __Host- one (lib/aveline_web/session_cookie.ex).
const SESSION_COOKIE = "avl_session";

// What a signed-out person reads, per SIGNUP (docs/identity.md, "Sign-up
// mode"): the same for every address, an account's or not.
const PRIVATE_NOTE = "Sign in with your email: we send a link and a code, no password.";
const WORDS = {
  open: {
    lede: "Aveline: where a project's people and its agents work together.",
    note: "New or returning, it's the same: we email you a link and a code. No password.",
    sent: (email) => `We sent a link and a code to ${email}.`,
  },
  invite: {
    lede: "This Aveline is private: people join by an owner's invite link.",
    note: PRIVATE_NOTE,
    sent: (email) => `If ${email} has an account here, a link and a code are on their way.`,
  },
  closed: {
    lede: "This Aveline is private: its operator makes the accounts.",
    note: PRIVATE_NOTE,
    sent: (email) => `If ${email} has an account here, a link and a code are on their way.`,
  },
};

function check(ok, what) {
  if (!ok) throw new Error(`FAILED: ${what}`);
  console.log(`  ok  ${what}`);
}

async function lastLogin(page, email) {
  for (let i = 0; i < 50; i++) {
    const res = await page.request.get(`${base}/dev/last-login`);
    if (res.ok()) {
      const body = await res.json();
      if (body.email === email) return body;
    }
    await page.waitForTimeout(100);
  }
  throw new Error(`no sign-in mail for ${email}`);
}

// Its box once drawn and still (playwright/lib/browser.js: never a box
// taken mid-layout, never a missing element read as "no box").
async function box(page, selector) {
  const b = await stableBox(page, selector);
  return [Math.round(b.x), Math.round(b.y), Math.round(b.width), Math.round(b.height)].join(",");
}

// Inside a workspace the switcher and the account are the top bar's; on a
// phone the switcher is in the slim bar, or, for a reader in one
// workspace, in the drawer behind the menu button.
async function workspaceMenu(page) {
  if (!(await page.locator("#workspace-button").isVisible()) && (await page.locator("#nav-open").isVisible())) {
    await page.click("#nav-open");
    await page.waitForSelector(".av-shell.is-drawer #workspace-button");
  }
}

async function shoot(page, name) {
  await page.screenshot({ path: `${shots}/${name}.png`, fullPage: false });
}

async function context(browser, { width, height, scheme }) {
  const ctx = await browser.newContext({ viewport: { width, height }, colorScheme: scheme });
  return ctx;
}

async function walk(browser, { width, height, scheme }) {
  const tag = `${width}-${scheme}`;
  console.log(`walk ${tag}`);
  const email = `walk-${run}-${tag}@example.com`;
  const ctx = await context(browser, { width, height, scheme });
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));

  // Signed out: home offers the sign-in.
  await page.goto(`${base}/`);
  await page.waitForSelector("#signin-email");
  // The words follow the instance's sign-up mode, which the shell's me
  // carries (the other modes' words: assets/tests/SignInTest.elm).
  const mode = JSON.parse(await page.getAttribute("meta[name='me']", "content")).signup;
  const words = WORDS[mode];
  check(words, `${tag}: the shell names the sign-up mode (${mode})`);
  check((await page.textContent("#home-lede")) === words.lede, `${tag}: ${mode}: the home page's line`);
  check((await page.textContent("#signin-same")) === words.note, `${tag}: ${mode}: the line under the email`);
  await shoot(page, `${tag}-01-signed-out-home`);

  // The bar does not move when a menu opens.
  const pageBox = await box(page, "#page");
  await page.click("#account-button");
  await page.waitForSelector("#account-login");
  check((await box(page, "#page")) === pageBox, `${tag}: opening the account menu moves nothing`);
  await shoot(page, `${tag}-02-account-menu-signed-out`);
  await page.keyboard.press("Escape");

  // Sign in by code.
  await page.fill("#signin-email", email);
  await page.click("#signin-send");
  await page.waitForSelector("#signin-code");
  check((await page.textContent("#signin-sent")) === words.sent(email), `${tag}: ${mode}: check your email's line`);
  await shoot(page, `${tag}-03-check-your-email`);
  const mail = await lastLogin(page, email);
  await page.fill("#signin-code", mail.code);
  await page.waitForSelector("#signin-win");
  const cookies = await ctx.cookies(base);
  const session = cookies.find((c) => c.name === SESSION_COOKIE);
  check(session && session.httpOnly && session.sameSite === "Lax", `${tag}: the session rides in ${SESSION_COOKIE}, HttpOnly, SameSite=Lax`);
  check(!cookies.some((c) => decodeURIComponent(c.value).includes(email)), `${tag}: no cookie carries the email`);
  check(!(await page.content()).includes(email), `${tag}: the page never carries the email`);
  const given = await page.textContent("#username-name");
  check(/^user/.test(given), `${tag}: a new account is named (${given})`);
  await shoot(page, `${tag}-04-win-username`);

  // Choose a username.
  const chosen = `w${run}${width}${scheme[0]}`;
  const lineBox = await box(page, "#username");
  await page.click("#username-change");
  await page.waitForSelector("#username-field");
  check((await box(page, "#username")) === lineBox, `${tag}: Change keeps the username box still`);
  await page.fill("#username-field", chosen);
  await page.click("#username-save");
  await page.waitForFunction((n) => document.querySelector("#username-name")?.textContent === n, chosen);
  await shoot(page, `${tag}-05-username-chosen`);
  await page.click("#signin-continue");

  // Home, empty: make the first workspace.
  await page.waitForSelector("#home-empty");
  await shoot(page, `${tag}-06-home-empty`);
  await page.click("#home-create");
  await page.waitForSelector("#new-name");
  await page.fill("#new-name", `Walk ${tag} ${run}`);
  await shoot(page, `${tag}-07-new-workspace`);
  await page.click("#new-create");
  await page.waitForSelector("#workspace.av-chat");
  check(page.url().endsWith(`/w/walk-${tag}-${run}`), `${tag}: the workspace lives at /w/walk-${tag}-${run}`);
  check((await page.locator("#workspace-current, #slim-name").first().textContent()) === `Walk ${tag} ${run}`, `${tag}: the bar names the workspace`);
  await shoot(page, `${tag}-08-workspace`);

  // Reload: still signed in, still the workspace.
  await page.reload();
  await page.waitForSelector("#workspace.av-chat");
  check((await page.locator("#workspace-current, #slim-name").first().textContent()) === `Walk ${tag} ${run}`, `${tag}: a reload keeps the workspace`);
  check((await page.title()) === `Walk ${tag} ${run} · Chat`, `${tag}: the tab says its name`);
  const wsBox = await box(page, "#page");
  await workspaceMenu(page);
  check((await box(page, "#page")) === wsBox, `${tag}: the drawer (on a phone) floats over the page`);
  await page.click("#workspace-button");
  await page.waitForSelector("#workspace-new");
  check((await box(page, "#page")) === wsBox, `${tag}: the workspace switcher floats`);
  await shoot(page, `${tag}-09-workspace-menu`);
  await page.keyboard.press("Escape");
  await page.click("#account-button");
  check((await page.textContent("#account-username")) === chosen, `${tag}: the account menu names ${chosen}`);
  await shoot(page, `${tag}-10-account-menu`);

  // Log out.
  await page.click("#account-logout");
  await page.waitForSelector("#signin-email");
  const meAfter = await (await page.request.get(`${base}/papi/me`)).json();
  check(meAfter.user === null, `${tag}: Log out signs this browser out`);
  check(!(await page.content()).includes(email), `${tag}: no email on the page after logging out`);

  // Sign in by the mailed link, in another browser.
  const ctx2 = await context(browser, { width, height, scheme });
  const other = await ctx2.newPage();
  await other.goto(`${base}/`);
  await other.waitForSelector("#signin-email");
  await other.fill("#signin-email", email);
  await other.click("#signin-send");
  await other.waitForSelector("#signin-code");
  const linkMail = await lastLogin(other, email);
  const fresh = await ctx2.newPage();
  await fresh.goto(linkMail.link);
  await fresh.waitForSelector("#login-confirm");
  check((await fresh.textContent("#login-email")) === email, `${tag}: the link's page says who it is for`);
  await shoot(fresh, `${tag}-11-link-confirm`);
  await fresh.click("#login-confirm");
  await fresh.waitForSelector("#signin-win");
  check((await fresh.$("#username")) === null, `${tag}: a returning account is not offered a new name`);
  await fresh.click("#login-continue");
  await fresh.waitForSelector("#home-workspaces");
  check((await fresh.textContent("#home-workspaces")).includes(`Walk ${tag} ${run}`), `${tag}: home lists the workspace`);
  await shoot(fresh, `${tag}-12-home-with-workspace`);

  // Log out everywhere, from the account menu: this browser is signed out.
  await fresh.click("#account-button");
  await fresh.click("#account-logout-everywhere");
  await fresh.waitForSelector("#signin-email");
  const me = await (await fresh.request.get(`${base}/papi/me`)).json();
  check(me.user === null, `${tag}: Log out everywhere signs this browser out`);

  // A stranger at the workspace's address meets the unknown page.
  const stranger = await (await context(browser, { width, height, scheme })).newPage();
  const res = await stranger.goto(`${base}/w/walk-${tag}-${run}`);
  check(res.status() === 404, `${tag}: a stranger gets the unknown page (404)`);
  await stranger.waitForSelector("#not-found");

  check(errors.length === 0, `${tag}: no page errors (${errors.join("; ")})`);
  await ctx.close();
  await ctx2.close();
}

async function stills(browser) {
  // Phone portrait at 320 and landscape at 844x390, dark.
  for (const [width, height] of [[320, 640], [844, 390]]) {
    for (const scheme of ["dark"]) {
      const tag = `${width}x${height}-${scheme}`;
      const ctx = await context(browser, { width, height, scheme });
      const page = await ctx.newPage();
      await page.goto(`${base}/`);
      await page.waitForSelector("#signin-email");
      const wide = await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
      check(wide, `${tag}: no sideways scroll on home`);
      await shoot(page, `${tag}-home`);
      await page.goto(`${base}/dev/login-as/stills-${run}@example.com?to=/new`);
      await page.waitForSelector("#new-name");
      await shoot(page, `${tag}-new`);
      await page.fill("#new-name", `Stills ${tag} ${run} with a long workspace name to cut short`);
      await page.click("#new-create");
      await page.waitForSelector("#workspace.av-chat");
      const fits = await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
      check(fits, `${tag}: no sideways scroll on a workspace with a long name`);
      await shoot(page, `${tag}-workspace`);
      await workspaceMenu(page);
      await page.click("#workspace-button");
      await page.waitForSelector("#workspace-new");
      await shoot(page, `${tag}-workspace-menu`);
      await ctx.close();
    }
  }
}

(async () => {
  await serverUp();
  const browser = await launch();
  try {
    for (const width of [390, 1280]) {
      for (const scheme of ["dark"]) {
        await walk(browser, { width, height: width === 390 ? 844 : 800, scheme });
      }
    }
    await stills(browser);
    console.log(`test-signin passed; screenshots in ${shots}`);
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
