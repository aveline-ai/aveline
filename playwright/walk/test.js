// A walk through PR 1 in a real browser, against a dev server of yours
// (the dev routes read the mailed sign-in): sign in by code and by link,
// the username at first sign-in, a workspace made, a reload, log out, log
// out everywhere; at
// 390 and 1280 wide, light and dark; plus stills at 320 and 844x390.
//
//   PORT=4780 node playwright/walk/test.js
//
// Screenshots go to $SHOTS (default /tmp/aveline-v2-pr1). Not yet a smoke
// suite (PR 8 brings those); it throws on the first thing that is wrong.
const { chromium } = require("playwright");
const fs = require("fs");

const base = `http://localhost:${process.env.PORT || 4780}`;
const shots = process.env.SHOTS || "/tmp/aveline-v2-pr1";
fs.mkdirSync(shots, { recursive: true });
const run = Date.now().toString(36);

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

async function box(page, selector) {
  const b = await page.locator(selector).boundingBox();
  return b && [Math.round(b.x), Math.round(b.y), Math.round(b.width), Math.round(b.height)].join(",");
}

async function shoot(page, name) {
  await page.screenshot({ path: `${shots}/${name}.png`, fullPage: false });
}

async function context(browser, { width, height, scheme }) {
  const ctx = await browser.newContext({ viewport: { width, height }, colorScheme: scheme });
  if (scheme === "dark") {
    await ctx.addCookies([{ name: "avl_scheme", value: "dark", url: base }]);
  }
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
  check((await page.getAttribute("html", "data-theme")) === scheme, `${tag}: the first frame wears ${scheme}`);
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
  await shoot(page, `${tag}-03-check-your-email`);
  const mail = await lastLogin(page, email);
  await page.fill("#signin-code", mail.code);
  await page.waitForSelector("#signin-win");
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
  await page.waitForSelector("#workspace-empty");
  check(page.url().endsWith(`/w/walk-${tag}-${run}`), `${tag}: the workspace lives at /w/walk-${tag}-${run}`);
  check((await page.textContent("#workspace-role")) === "Owner", `${tag}: its maker is its owner`);
  await shoot(page, `${tag}-08-workspace`);

  // Reload: still signed in, still the workspace.
  await page.reload();
  await page.waitForSelector("#workspace-empty");
  check((await page.textContent("#workspace-name")) === `Walk ${tag} ${run}`, `${tag}: a reload keeps the workspace`);
  check((await page.title()) === `Walk ${tag} ${run} · Aveline`, `${tag}: the tab says its name`);
  const barBox = await box(page, ".av-bar");
  await page.click("#ws-button");
  await page.waitForSelector("#ws-new");
  check((await box(page, ".av-bar")) === barBox, `${tag}: the workspace menu floats`);
  await shoot(page, `${tag}-09-workspace-menu`);
  await page.keyboard.press("Escape");
  await page.click("#account-button");
  check((await page.textContent("#account-username")) === chosen, `${tag}: the account menu names ${chosen}`);
  await shoot(page, `${tag}-10-account-menu`);

  // Log out.
  await page.click("#account-logout");
  await page.waitForSelector("#signin-email");
  check(!(await page.content()).includes(email), `${tag}: no email on the page after logging out`);

  // The scheme toggle flips in place and moves nothing.
  const before = await box(page, "#page");
  await page.click(scheme === "dark" ? "#scheme-light" : "#scheme-dark");
  const flipped = scheme === "dark" ? "light" : "dark";
  await page.waitForFunction((t) => document.documentElement.getAttribute("data-theme") === t, flipped);
  check((await box(page, "#page")) === before, `${tag}: the scheme flips without moving anything`);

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
  // Phone portrait at 320 and landscape at 844x390, light and dark.
  for (const [width, height] of [[320, 640], [844, 390]]) {
    for (const scheme of ["light", "dark"]) {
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
      await page.waitForSelector("#workspace-empty");
      const fits = await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
      check(fits, `${tag}: no sideways scroll on a workspace with a long name`);
      await shoot(page, `${tag}-workspace`);
      await page.click("#ws-button");
      await page.waitForSelector("#ws-new");
      await shoot(page, `${tag}-workspace-menu`);
      await ctx.close();
    }
  }
}

(async () => {
  const browser = await chromium.launch();
  try {
    for (const width of [390, 1280]) {
      for (const scheme of ["light", "dark"]) {
        await walk(browser, { width, height: width === 390 ? 844 : 800, scheme });
      }
    }
    await stills(browser);
    console.log(`all walks passed; screenshots in ${shots}`);
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
