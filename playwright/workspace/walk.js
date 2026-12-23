// A walk through a workspace's page (PR 3, the client lift) in a real
// browser, against the stub (playwright/workspace/stub.js, started here on
// $STUB_PORT, default 4785) or, with $BASE, a server of yours. The socket
// is played here (Playwright's routeWebSocket): the Phoenix protocol's
// joins and heartbeats answered, the topics joined recorded, and a lobby
// line pushed to see the bell move.
//
//   node playwright/workspace/walk.js
//
// At 390, 320 and 1280 wide (and 844x390), dark (the one scheme); screenshots to
// $SHOTS (default /tmp/aveline-v2-pr3). Throws on the first thing wrong.
const { chromium } = require("playwright");
const fs = require("fs");

const shots = process.env.SHOTS || "/tmp/aveline-v2-topbar";
fs.mkdirSync(shots, { recursive: true });
const stubPort = Number(process.env.STUB_PORT || 4785);
const base = process.env.BASE || `http://localhost:${stubPort}`;
let resetStub = null;

function check(ok, what) {
  if (!ok) throw new Error(`FAILED: ${what}`);
  console.log(`  ok  ${what}`);
}

async function box(page, selector) {
  const b = await page.locator(selector).first().boundingBox();
  return b && [Math.round(b.x), Math.round(b.y), Math.round(b.width), Math.round(b.height)].join(",");
}

// The Phoenix socket, played: every join answered ok (and recorded),
// every heartbeat answered; `push(topic, event, payload)` sends a line.
async function playSocket(page) {
  const joins = [];
  const leaves = [];
  let socket = null;
  await page.routeWebSocket(/\/socket\/websocket/, (ws) => {
    socket = ws;
    ws.onMessage((raw) => {
      const [joinRef, ref, topic, event] = JSON.parse(String(raw));
      if (event === "phx_join") joins.push(topic);
      if (event === "phx_leave") leaves.push(topic);
      if (event === "phx_join" || event === "heartbeat" || event === "phx_leave") {
        ws.send(JSON.stringify([joinRef, ref, topic, "phx_reply", { status: "ok", response: {} }]));
      }
    });
  });
  return {
    joins,
    leaves,
    push: (topic, event, payload) => socket && socket.send(JSON.stringify([null, null, topic, event, payload])),
  };
}

async function shoot(page, tag, name) {
  await page.waitForTimeout(150);
  await page.screenshot({ path: `${shots}/${tag}-${name}.png` });
}

async function walk(browser, { width, height, scheme }) {
  const tag = `${width}x${height}-${scheme}`;
  if (resetStub) resetStub();
  const wide = width >= 1024;
  console.log(`walk ${tag}`);
  const ctx = await browser.newContext({ viewport: { width, height }, colorScheme: scheme, hasTouch: width < 1024 });
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  page.on("console", (m) => m.type() === "error" && !/WebSocket|socket/i.test(m.text()) && errors.push(m.text()));
  const sock = await playSocket(page);

  // The Inbox
  await page.goto(`${base}/w/acme`);
  await page.waitForSelector("#av-inbox .av-item");
  check((await page.title()) === "Acme · Chat", "the tab says the workspace's name, then the section");
  check((await page.locator("#workspace-current, #slim-name").first().textContent()) === "Acme", "the bar names the workspace");
  await page.waitForSelector("#av-bell-count");
  check(await page.locator("#av-bell-count").isVisible(), "the bell counts the agent's unread news");
  const narrow = await page.locator("#nav-open").isVisible();
  if (narrow) await page.click("#nav-open");
  await page.waitForSelector("#nav-inbox");
  check((await page.locator("#nav-inbox .av-top-label, #nav-inbox .av-drawer-label").textContent()) === "Chat", "the chat's entry says Chat");
  check((await page.locator("#nav-releases").count()) === 1, "Releases is its own entry");
  check(await page.locator("#nav-docs").count() === 0 && await page.locator("#nav-agent").count() === 0, "Docs and My agent are not drawn (Workspace.Sections)");
  if (narrow) {
    await page.keyboard.press("Escape");
    await page.waitForFunction(() => !document.querySelector(".av-shell.is-drawer"));
  } else {
    check((await page.locator("#nav-inbox").getAttribute("aria-current")) === "page", "the Chat entry is lit on the Chat");
    const fits = await page.evaluate(() => { const b = document.querySelector(".av-topbar"); return b.scrollWidth <= b.clientWidth; });
    check(fits, "the top bar's row fits without wrapping or scrolling");
  }
  await page.waitForTimeout(200);
  check(sock.joins.includes("w:11111111-2222-4333-8444-555555555555:lobby"), "the lobby joined is the workspace's: w:<id>:lobby");
  const bar0 = await box(page, "#page");
  const bell0 = await box(page, "#av-bell");
  await shoot(page, tag, "01-inbox");

  // The frame: on a phone the drawer (focus in, Escape out, focus back,
  // the page unmoved); wide, the switcher and the bell's panel.
  const page0 = await box(page, "#page");
  if (await page.locator("#nav-open").isVisible()) {
    await page.click("#nav-open");
    await page.waitForSelector(".av-shell.is-drawer");
    await page.waitForFunction(() => document.activeElement && document.activeElement.id === "workspace-button");
    check(true, "the drawer opens with focus on the switcher");
    check((await box(page, "#page")) === page0, "the page does not move as the drawer opens");
    await shoot(page, tag, "01b-drawer-open");
    await page.click("#workspace-button");
    await page.waitForSelector("#workspace-menu");
    await shoot(page, tag, "01c-switcher-open");
    await page.keyboard.press("Escape");
    await page.keyboard.press("Escape");
    await page.waitForFunction(() => !document.querySelector(".av-shell.is-drawer"));
    await page.waitForFunction(() => document.activeElement && document.activeElement.id === "nav-open");
    check(true, "Escape closes the menu, then the drawer, and focus goes back to the menu button");
  } else {
    await page.click("#workspace-button");
    await page.waitForSelector("#workspace-menu");
    await shoot(page, tag, "01c-switcher-open");
    await page.keyboard.press("Escape");
    await page.click("#av-bell");
    await page.waitForSelector("#av-bell-panel");
    await shoot(page, tag, "01d-bell-open");
    await page.keyboard.press("Escape");
  }
  await page.goto(`${base}/w/acme/settings`);
  await page.waitForSelector("#av-connect-mint");
  await shoot(page, tag, "01e-settings");
  if (!narrow) check((await page.locator(".av-top-tab.is-on").count()) === 0, "no section is lit on the settings");
  await page.goto(`${base}/w/acme`);
  await page.waitForSelector("#av-inbox .av-item");

  // Pin: the row moves to the pins, nothing in its line moves
  const pin = page.locator("#av-pin-12");
  const pinBox = await box(page, "#av-pin-12");
  await pin.click({ force: true });
  await page.waitForTimeout(150);
  check(await pin.getAttribute("aria-pressed") === "true", "a pin is pressed");
  const pinBox2 = await box(page, "#av-pin-12");
  check(pinBox.split(",").slice(2).join() === pinBox2.split(",").slice(2).join(), "the pin keeps its size as it flips");
  await shoot(page, tag, "02-pinned");

  // A thread: a person, the deployer, a builder; an image; a card; a form
  await page.goto(`${base}/w/acme/t/12`);
  await page.waitForSelector("#av-m-101");
  await page.waitForTimeout(200);
  check(sock.joins.includes("w:11111111-2222-4333-8444-555555555555:t:12"), "the thread joined is w:<id>:t:12");
  const heads = await page.locator(".av-group-head").allInnerTexts();
  check(heads.some((h) => /bo/.test(h) && /MEMBER/.test(h) && !/AGENT/.test(h)), "a person's head: name and role, no AGENT");
  check(heads.some((h) => /The deployer/.test(h) && /AGENT/.test(h)), "the deployer's head: 'The deployer' and AGENT");
  check(heads.some((h) => /bo's agent/.test(h) && /AGENT/.test(h)), "a builder's head: \"bo's agent\" and AGENT");
  const bar1 = await box(page, "#page");
  const foot0 = await box(page, "#av-foot");
  await shoot(page, tag, "03-thread");
  await page.locator("#av-input").fill("Ok");
  const foot1 = await box(page, "#av-foot");
  check(foot1 === foot0, `the composer does not move as a line is typed (${foot0} then ${foot1})`);
  // A second line grows the box upward (the Workshop's composer, by
  // design): its foot stays on the screen's edge.
  await page.locator("#av-input").fill("Typing a few more words, enough to wrap onto a second line on a phone's screen");
  const bottom = (b) => b.split(",").map(Number).reduce((acc, v, i) => (i === 1 ? v : i === 3 ? acc + v : acc), 0);
  const foot2 = await box(page, "#av-foot");
  check(bottom(foot2) === bottom(foot0), `the composer's foot holds as a line wraps (${foot0} then ${foot2})`);
  await page.locator("#av-input").fill("");

  // The viewer
  await page.locator("#av-thumb-901").scrollIntoViewIfNeeded();
  await page.locator("#av-thumb-901").click();
  await page.waitForSelector("av-zoom");
  await shoot(page, tag, "04-viewer");
  await page.keyboard.press("Escape");
  await page.waitForTimeout(200);
  check(await page.locator("av-zoom").count() === 0, "Escape closes the viewer");

  // The card: pending, then approved by the person who tapped
  await page.locator("#av-m-104, [data-msg-id='104']").first().scrollIntoViewIfNeeded();
  await shoot(page, tag, "05-card-pending");
  await page.locator("#av-ship-104").click();
  await page.waitForSelector("[data-msg-id='104'] .av-stamp");
  const stamp = await page.locator("[data-msg-id='104'] .av-stamp").innerText();
  check(/approved by ann/i.test(stamp) && /PERSON/.test(stamp), "the stamp names the approver, marked a person");
  await shoot(page, tag, "06-card-approved");
  check(await box(page, "#page") === bar1, "the page does not move as the card is answered");

  // The form: open, a pick, the review, sent and answered
  const form = page.locator("#av-form-7");
  await form.scrollIntoViewIfNeeded();
  await shoot(page, tag, "07-form-open");
  await form.locator("[role=radio]:visible").first().click();
  await form.locator(".av-form-next").click();
  await form.locator("[role=checkbox]:visible").nth(1).click();
  await form.locator(".av-form-next").click();
  await page.waitForTimeout(100);
  await shoot(page, tag, "08-form-review");
  await page.locator("#av-form-send-7").click();
  await page.waitForFunction(() => /Answered by ann/.test(document.querySelector("[data-msg-id='105']")?.innerText || ""));
  check(/PERSON/.test(await page.locator("[data-msg-id='105']").innerText()), "the answered form marks a person");
  await page.locator("[data-msg-id='105']").scrollIntoViewIfNeeded();
  await shoot(page, tag, "09-form-answered");

  // A live line: the agent writes elsewhere; the bell asks again
  sock.push("w:11111111-2222-4333-8444-555555555555:lobby", "activity", { thread_id: 14, kind: "message", message_id: 999, author_id: null, at_ms: Date.now(), preview: "x" });
  await page.waitForTimeout(300);
  check(await box(page, "#page") === bar1 && await box(page, "#av-bell") === bell0, "the page and the bell do not move as news lands");

  // The bell's panel
  await page.locator("#av-bell").click();
  await page.waitForSelector("#av-bell-panel");
  await shoot(page, tag, "10-bell");
  await page.keyboard.press("Escape");

  // An answered deploy card, live, and an answered form
  await page.goto(`${base}/w/acme/t/13`);
  await page.waitForSelector("[data-msg-id='202'] .av-stamp");
  check(/Live in v12/.test(await page.locator("[data-msg-id='202']").innerText()), "a live deploy card says Live in v12");
  await shoot(page, tag, "11-thread-live");

  // A mock grid and its viewer
  await page.goto(`${base}/w/acme/t/14`);
  await page.waitForSelector(".av-grid");
  await shoot(page, tag, "12-grid");
  await page.locator(".av-grid #av-thumb-912, .av-grid [id='av-thumb-912']").first().click();
  await page.waitForSelector("#av-viewer-map");
  await shoot(page, tag, "13-grid-viewer");
  await page.keyboard.press("Escape");

  // Archive (the thread's head), then the archived in the list
  await page.goto(`${base}/w/acme/t/15`);
  await page.waitForSelector("#av-m-401");
  await shoot(page, tag, "14-archived-thread");
  await page.goto(`${base}/w/acme/t/14`);
  await page.waitForSelector("#av-archive");
  await page.locator("#av-archive").click();
  await page.waitForTimeout(250);
  await page.goto(`${base}/w/acme`);
  await page.waitForSelector("#av-inbox .av-item");
  await page.locator("#av-threads-view").click();
  await page.locator("#av-threads-view-all").click();
  await page.waitForTimeout(250);
  await shoot(page, tag, "15-show-archived");

  // A release
  await page.goto(`${base}/w/acme/releases?v=v12`);
  await page.waitForSelector("#av-rel-by");
  check(/Recorded by the deployer/.test(await page.locator("#av-rel-by").innerText()), "a release says who recorded it");
  await shoot(page, tag, "16-release");
  if (!wide) {
    await page.goto(`${base}/w/acme/releases`);
    await page.waitForSelector("#av-releases");
    await shoot(page, tag, "17-releases-list");
  }

  // Another workspace: the old one's channels left, the new one's joined; its empty states
  await page.goto(`${base}/w/acme`);
  await page.waitForSelector("#av-inbox .av-item");
  if (await page.locator("#nav-open").isVisible()) await page.click("#nav-open");
  await page.locator("#workspace-button").click();
  await page.locator("a[data-slug='beta']").click();
  await page.waitForSelector(".av-list-empty");
  await page.waitForTimeout(250);
  check(sock.joins.includes("w:66666666-7777-4888-9999-000000000000:lobby"), "the new workspace's lobby is joined");
  check(sock.leaves.includes("w:11111111-2222-4333-8444-555555555555:lobby"), "the old workspace's lobby is left");
  await shoot(page, tag, "18-empty-inbox");
  await page.goto(`${base}/w/beta/releases`);
  await page.waitForSelector("#av-rel-empty");
  await shoot(page, tag, "19-empty-releases");

  // Addresses the page does not answer: the unknown page
  for (const p of ["/w/acme/docs", "/w/acme/agent", "/w/acme/skills", "/w/nope"]) {
    await page.goto(`${base}${p}`);
    await page.waitForSelector("#not-found");
  }
  check(true, "docs, my agent, skills and a stranger's workspace are the unknown page");

  // Away from any workspace: the bell's slot held, the socket closed
  await page.goto(`${base}/w/acme`);
  await page.waitForSelector("#av-bell");
  await page.goto(`${base}/`);
  await page.waitForSelector(".av-bar");
  await shoot(page, tag, "21-home-plain");
  check(await page.locator("#av-bell").count() === 0 && await page.locator(".av-shell").count() === 0, "home has the plain bar: no workspace frame, no bell");
  await shoot(page, tag, "20-home");

  check(errors.length === 0, `no page errors (${errors.join(" | ")})`);
  await ctx.close();
}

// The fit at 768 with five sections, which no build ships yet: the real
// shell (Ui.Shell.view) drawn by a small Elm program of this walk's own,
// compiled into a scratch folder with every section shown and Team's
// stand-in, on the real sheet. Never in the bundle.
async function fiveSections(browser) {
  const { execFileSync } = require("child_process");
  const os = require("os");
  const path = require("path");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "av-five-"));
  const assets = path.resolve(__dirname, "../../assets");
  fs.writeFileSync(path.join(dir, "elm.json"), fs.readFileSync(path.join(assets, "elm.json"), "utf8").replace('"src"', JSON.stringify(path.join(assets, "src")) + ", " + JSON.stringify(dir)));
  fs.writeFileSync(path.join(dir, "Five.elm"), `module Five exposing (main)

import Html
import Session
import Ui.Shell as Shell
import Workspace.Route as Route
import Workspace.Sections as Sections

main : Html.Html ()
main =
    let
        place = { id = "1", slug = "acme", name = "Acme", role = Session.Owner }
        team = { section = Sections.Docs, key = "team", label = "Team", route = Route.Inbox, icon = "x" }
    in
    Shell.view
        { session = { csrf = "", me = Just { signedIn = True, username = Just "ann", workspaces = [ place ] } }
        , frame = Shell.InWorkspace { place = place, places = [ place ], pageBase = "/w/acme", entries = Sections.visible Sections.all ++ [ team ], active = Just Sections.Chat, settingsActive = False
            , count = \\s -> if s == Sections.Chat then Just "3" else if s == Sections.Releases then Just "v12" else Nothing
            , nested = always [], onPick = always (), onSettings = (), width = 768, drawer = False, onDrawer = always (), onTrap = always () }
        , bell = Shell.HeldBell, open = Just Shell.More, onToggle = always (), onClose = (), onLogIn = (), onLogOut = (), onLogOutEverywhere = () }
        [ Html.text "" ]
`);
  const out = path.join(dir, "five.js");
  execFileSync(path.join(assets, "../node_modules/.bin/elm"), ["make", "Five.elm", "--output", out], { cwd: dir, stdio: "pipe" });
  const ctx = await browser.newContext({ viewport: { width: 768, height: 400 }, colorScheme: "dark" });
  const page = await ctx.newPage();
  await page.goto(`${base}/`);
  await page.setContent(`<!DOCTYPE html><html><head><link rel="stylesheet" href="${base}/assets/css/app.css"></head><body><div id="app"></div><script>${fs.readFileSync(out, "utf8")}</script><script>Elm.Five.init({ node: document.getElementById("app") });</script></body></html>`);
  await page.waitForSelector("#nav-more");
  const fits = await page.evaluate(() => { const b = document.querySelector(".av-topbar"); return b.scrollWidth <= b.clientWidth; });
  check(fits, "768 with five sections: the row fits, the rest in More");
  check((await page.locator(".av-tabsbar > .av-top-tab").count()) === 3, "768 with five sections: Chat, Releases and Docs in the row, Queries and Team in More");
  // How the fit rule's widths compare with what the browser draws.
  const drawn = await page.evaluate(() => [...document.querySelectorAll(".av-tabsbar > a.av-top-tab")].map((a) => [a.id, Math.round(a.getBoundingClientRect().width)]));
  console.log(`  drawn widths at 768: ${JSON.stringify(drawn)} (the rule reserves 83, 111, 53)`);
  await page.screenshot({ path: `${shots}/768-five-sections-more.png` });
  await ctx.close();
  fs.rmSync(dir, { recursive: true, force: true });
}

(async () => {
  let stub = null;
  if (!process.env.BASE) {
    stub = require("./stub.js").server;
    resetStub = require("./stub.js").reset;
    await new Promise((r) => stub.listen(stubPort, "127.0.0.1", r));
  }
  const browser = await chromium.launch();
  try {
    for (const scheme of ["dark"]) {
      for (const [width, height] of [[390, 844], [320, 640], [1280, 800], [768, 900], [844, 390]]) {
        await walk(browser, { width, height, scheme });
      }
    }
    await fiveSections(browser);
    console.log(`all walked; screenshots in ${shots}`);
  } finally {
    await browser.close();
    if (stub) stub.close();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
