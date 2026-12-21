// Who is online against the real server (docs/client.md, "Who is online"):
// two people in two browsers. One comes on, stays on through a reload and
// with a tab left or closed, and goes after leaving; what their card says; a stranger's page knows nothing.
//
// Needs the dev server on $PORT (PORT=4780 by default, docs/testing.md), and
// takes the half minute somebody stays on after their last page went.
//
//   bin/check --smokes                  # or --browser: the lane, made fresh
//   PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/test-online/test.js
const fs = require("fs");
const path = require("path");
const { BASE: base, launch, serverUp } = require("../lib/browser");

function check(ok, what) {
  if (!ok) throw new Error(`FAILED: ${what}`);
  console.log(`  ok  ${what}`);
}

async function until(what, holds, ms = 8000) {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    if (await holds()) return Date.now();
    await new Promise((r) => setTimeout(r, 50));
  }
  throw new Error(`FAILED: waited for ${what}`);
}

async function someone(browser, name) {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, colorScheme: "dark" });
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  await page.goto(`${base}/dev/login-as/${encodeURIComponent(`${name}@example.com`)}?to=/`);
  await page.waitForSelector("#home");
  const me = await (await page.request.get(`${base}/papi/me`)).json();
  return { ctx, page, errors, csrf: me.csrf, user: me.user };
}

async function papi(who, pathname, body) {
  const res = await who.page.request.fetch(`${base}${pathname}`, {
    method: "POST",
    headers: { "x-csrf-token": who.csrf, "content-type": "application/json" },
    data: body,
  });
  if (!res.ok()) throw new Error(`FAILED: ${pathname}: ${res.status()} ${await res.text()}`);
  return res.json();
}

// As a browser says it of a tab another is put over, and come back to.
const tab = (page, state) =>
  page.evaluate((state) => {
    Object.defineProperty(document, "visibilityState", { value: state, configurable: true });
    Object.defineProperty(document, "hidden", { value: state === "hidden", configurable: true });
    document.dispatchEvent(new Event("visibilitychange"));
  }, state);

// ---- How long a page waits before it calls again, in Node.
async function waits() {
  const source = fs.readFileSync(path.join(__dirname, "../../assets/js/workspace/reconnect.js"), "utf8");
  const { reconnectAfter } = await import(`data:text/javascript,${encodeURIComponent(source)}`);
  const at = (hidden, chance, tries) => tries.map((n) => reconnectAfter(n, hidden, chance)).join(" ");
  check(at(false, 0.5, [1, 2, 8, 9, 10, 99]) === "10 50 1000 2000 5000 5000", "looked at, a page calls again as Phoenix has it");
  check(
    at(true, 0, [1, 2, 3, 4, 5, 10, 11, 30, 31, 999]) === "1000 2000 4000 8000 10000 10000 30000 30000 300000 300000" && at(true, 1, [1, 10, 11, 31]) === "500 5000 15000 150000",
    "behind another tab ever more seldom, ten seconds at most for the first minute, half a one while its reader counts, cut by chance"
  );
}

// What the server said of who is online, on any page of `ctx`.
function told(page) {
  const lines = [];
  page.on("websocket", (ws) =>
    ws.on("framereceived", ({ payload }) => {
      const [, , , event, line] = typeof payload === "string" ? JSON.parse(payload) : [];
      if (event === "online") lines.push(line);
    })
  );
  return lines;
}

async function main() {
  await waits();
  await serverUp();
  const browser = await launch();
  const id = Date.now().toString(36);
  try {
    const ann = await someone(browser, `ann-${id}`);
    const bo = await someone(browser, `bo-${id}`);
    const eve = await someone(browser, `eve-${id}`);
    const ws = (await papi(ann, "/papi/workspaces", { name: "Online", slug: `online-${id}` })).workspace;
    const invite = await papi(ann, `/papi/workspaces/${ws.slug}/invites`, {});
    await papi(bo, `/papi/invites/${invite.token}/accept`, {});
    const eves = (await papi(eve, "/papi/workspaces", { name: "Elsewhere", slug: `elsewhere-${id}` })).workspace;
    const thread = (await papi(bo, `/papi/workspaces/${ws.slug}/threads`, { text: "Who is about?" })).message.thread_id;

    const dots = (page, who) => page.locator(`[data-person="${who.user.id}"] .av-av-dot`).count();
    const lines = told(ann.page);
    const evesLines = told(eve.page);
    await eve.page.goto(`${base}/w/${eves.slug}`);
    await ann.page.goto(`${base}/w/${ws.slug}/t/${thread}`);
    const button = ann.page.locator(`.av-person-btn:has([data-person="${bo.user.id}"])`).first();
    await button.waitFor();
    await until("her own dot, in the bar", () => ann.page.locator("#account-button .av-av-dot").count());
    // A server that has only just begun knows who is away after a minute and more.
    await until("the whole of it", () => lines.some((l) => l.whole), 90_000);
    check((await dots(ann.page, bo)) === 0, "bo has no page of the workspace open: no dot of his");
    await button.click();
    await ann.page.waitForSelector("#av-person-card");
    check((await ann.page.innerText(".av-person-state")) === "Away", "and his card says Away");

    // ---- He comes on.
    let asked = Date.now();
    await bo.page.goto(`${base}/w/${ws.slug}`);
    const came = (await until("his dots", () => dots(ann.page, bo))) - asked;
    await until("his card, open all the while", async () => (await ann.page.innerText(".av-person-state")) === "Online");
    check(came < 5000, `he opens it: the dot, and Online on the open card, live (${came} ms with his page's loading)`);
    check((await ann.page.locator("#av-person-card .av-av-dot").count()) === 0, "in words there, and no dot on the large photo");
    await ann.page.keyboard.press("Escape");
    check(!(await ann.page.locator("#av-log").textContent()).includes("online"), "the thread, read out as it grows, says nothing of it");
    check((await dots(ann.page, bo)) >= 2, "on the thread list and at the head of his messages");

    // ---- Where the dot stands: at the corner, its ring no colour of its own.
    const drawn = await button.locator(".av-av").evaluate((av) => {
      const [a, d] = [av, av.querySelector(".av-av-dot")].map((e) => e.getBoundingClientRect());
      return { right: d.right - a.right, bottom: d.bottom - a.bottom, size: d.width, cut: getComputedStyle(av, "::before").maskImage.startsWith("radial-gradient") };
    });
    check(drawn.right === 2 && drawn.bottom === 2 && drawn.size === 8 && drawn.cut, "over the lower right corner, cut out of the picture");

    // ---- A reload, a tab left, one of two closed: nobody is told a thing.
    const before = lines.length;
    const sent = [];
    bo.page.on("websocket", (ws) =>
      ws.on("framesent", ({ payload }) => {
        const [, , , event, said] = typeof payload === "string" ? JSON.parse(payload) : [];
        if (event === "here") sent.push(said);
      })
    );
    await bo.page.reload();
    await bo.page.waitForSelector("#account-button .av-av-dot");
    await until("his page says it is looked at", () => sent.length === 1 && sent[0].looking === true);
    await tab(bo.page, "hidden");
    await until("that it is left", () => sent.length === 2 && sent[1].looking === false && sent[1].ago < 1000);
    await tab(bo.page, "visible");
    await until("that it is come back to", () => sent.length === 3 && sent[2].looking === true);
    const other = await bo.ctx.newPage();
    await other.goto(`${base}/w/${ws.slug}`);
    await other.waitForSelector("#account-button .av-av-dot");
    await bo.page.close();
    // lint-ok: nothing is said, for longer than a change is gathered.
    await ann.page.waitForTimeout(3500);
    check((await dots(ann.page, bo)) >= 2 && lines.length === before, "a reload, a tab left and come back to, one of two closed: he stays, and not a line was said");

    // ---- Home, where there is no workspace to be told of, and back; then Team.
    await ann.page.goto(`${base}/`);
    await ann.page.waitForSelector("#home");
    check((await ann.page.locator(".av-av-dot").count()) === 0, "at home there is no dot, her own or anyone's");
    await ann.page.click(`#home a[href$="/w/${ws.slug}"]`);
    await until("bo's dot in the list", () => dots(ann.page, bo));
    await ann.page.click(`a[href$="/w/${ws.slug}/team"]`);
    await ann.page.waitForSelector(`.av-member-row [data-person="${bo.user.id}"] .av-av-dot`);
    check(true, "back in the workspace they are there as it opens, and on Team");
    const row = ann.page.locator(`.av-member-row:has([data-person="${bo.user.id}"])`);
    check((await row.textContent()).includes(`${bo.user.username}, online`), "where a screen reader hears it after his name");

    // ---- His one page left is behind another tab, and its socket drops.
    const left = await bo.ctx.newPage();
    const said = [];
    left.on("websocket", (ws) =>
      ws.on("framesent", ({ payload }) => {
        const [, , , event, what] = typeof payload === "string" ? JSON.parse(payload) : [];
        if (event === "here") said.push(what);
      })
    );
    // Its line to the server can be cut: what is open closes, and each call
    // after is refused, until it is mended.
    await left.addInitScript(() => {
      const open = [];
      const line = { cut: false, calls: 0, drop: () => open.splice(0).forEach((ws) => ws.close()) };
      const Real = window.WebSocket;
      window.WebSocket = class extends Real {
        constructor(url, protocols) {
          super(line.cut ? String(url).replace("/socket/", "/nowhere/") : url, protocols);
          line.calls += 1;
          open.push(this);
        }
      };
      window.line = line;
    });
    const cut = () => left.evaluate(() => { line.cut = true; line.calls = 0; line.drop(); });
    const mend = () => left.evaluate(() => { line.cut = false; });
    const calls = () => left.evaluate(() => line.calls);
    await left.goto(`${base}/w/${ws.slug}/t/${thread}`);
    await until("his page says it is looked at", () => said.length === 1 && said[0].looking === true);
    await other.close();
    await tab(left, "hidden");
    const hid = Date.now();
    await until("that it is left", () => said.length === 2);
    const quiet = lines.length;
    await cut();
    const words = `Said while he was cut off ${id}`;
    await papi(ann, `/papi/workspaces/${ws.slug}/threads/${thread}/messages`, { text: words });
    await until("that it calls twice, in vain", async () => (await calls()) >= 2, 15_000);
    await mend();
    await until("that it is back, behind its tab still", () => said.length === 3, 40_000);
    check(said[2].looking === false && Math.abs(Date.now() - hid - said[2].ago) < 1500, `its socket dropped, it comes back by itself, and says it was left ${Math.round(said[2].ago / 1000)} s ago, not now`);
    await left.locator("#av-log").getByText(words).waitFor({ state: "attached" });
    const unread = async () => (await (await left.request.get(`${base}/papi/workspaces/${ws.slug}`)).json()).threads.find((t) => t.id === thread).unread;
    // lint-ok: that nothing is marked, nor a line said, has no moment of its own.
    await ann.page.waitForTimeout(3500);
    check((await dots(ann.page, bo)) >= 1 && lines.length === quiet, "he stays online all the while, and not a line was said");
    check((await unread()) === 1, "what he missed is on his page, and unread while nobody sees it");
    await tab(left, "visible");
    await until("it is read once he looks", async () => (await unread()) === 0);

    // ---- The browser says the network is back: not the rest of a long wait.
    await tab(left, "hidden");
    await until("that it is left again", () => said.length === 5);
    await cut();
    await until("that it waits longer", async () => (await calls()) >= 4, 20_000);
    await mend();
    asked = Date.now();
    await left.evaluate(() => window.dispatchEvent(new Event("online")));
    const back = (await until("that it is back", () => said.length === 6)) - asked;
    check(back < 2500, `the network back, it calls at once (${back} ms, where the next call was four seconds off or more)`);
    await tab(left, "visible");

    // ---- The same with his socket up: nothing is read by a page nobody sees.
    const bell = async () => (await (await left.request.get(`${base}/papi/workspaces/${ws.slug}/bell`)).json()).unread;
    const tell = (text, more) => papi(ann, `/papi/workspaces/${ws.slug}/threads/${thread}/messages`, { text, ...more });
    const shown = (text) => left.locator("#av-log").getByText(text).waitFor({ state: "attached" });
    const rung = await bell();
    await tab(left, "hidden");
    await tell(`@${bo.user.username} a word for you ${id}`, { aside: true });
    await tell(`and one more ${id}`);
    await shown(`and one more ${id}`);
    // lint-ok: that nothing is marked has no moment of its own.
    await ann.page.waitForTimeout(3000);
    check((await unread()) === 2 && (await bell()) === rung + 1, "behind another tab, its thread open at the bottom: a word to him is unread, and rings");
    await tab(left, "visible");
    await until("both are read as he looks", async () => (await unread()) === 0 && (await bell()) === rung);
    await tell(`seen as it comes ${id}`);
    await shown(`seen as it comes ${id}`);
    await until("one is read as it comes while he looks", async () => (await unread()) === 0);
    check(true, "they are read once he looks, and the next as it comes");

    // ---- More than the pane holds: it is where he left it. He leaves while
    // the pane still glides down to the last he saw: the glide ends there, and
    // not later, under what came since.
    await tell(`the last he saw ${id}`);
    await shown(`the last he saw ${id}`);
    await tab(left, "hidden");
    const tall = (n) => `missed ${n} of ${id}\n${Array.from({ length: 9 }, (_, i) => `line ${i}`).join("\n")}`;
    for (let n = 1; n <= 6; n++) await tell(tall(n));
    await shown(`missed 6 of ${id}`);
    const inPane = (text) =>
      left.locator("#av-log").evaluate((log, text) => {
        const all = [...log.querySelectorAll("*")].filter((e) => !e.children.length || [...e.childNodes].some((n) => n.nodeType === 3 && n.data.includes(text)));
        const el = all.find((e) => e.textContent.includes(text));
        const [a, b] = [el, log].map((e) => e.getBoundingClientRect());
        return a.top < b.bottom && a.bottom > b.top;
      }, text);
    // lint-ok: that the glide's end, 720 ms after it began, moves nothing has no moment of its own.
    await left.waitForTimeout(1000);
    check((await inPane(`the last he saw ${id}`)) && !(await inPane(`missed 6 of ${id}`)), "left as the pane glided down to the last he saw: it is there, and stays while more comes");
    await tab(left, "visible");
    const jump = left.locator(".av-jump.is-on");
    await jump.waitFor();
    check((await jump.innerText()).trim() === "6 new messages" && (await inPane(`the last he saw ${id}`)) && !(await inPane(`missed 6 of ${id}`)), "more than the pane holds: it is where he left it, what he saw last still there, the rest counted under it");
    check((await unread()) === 6, "and unread, the one he saw as he left read");
    await jump.click();
    await until("they are read at the bottom", async () => (await unread()) === 0 && (await inPane(`missed 6 of ${id}`)));
    check(true, "until he goes down to them");
    await tab(left, "hidden");
    await tell(`short ${id}`);
    await shown(`short ${id}`);
    check(!(await inPane(`short ${id}`)) && (await unread()) === 1, "one more behind the tab: under the pane, unread");
    await tab(left, "visible");
    await until("it is on the screen and read as he looks", async () => (await unread()) === 0 && (await inPane(`short ${id}`)));
    check((await jump.count()) === 0, "there is room for it: the pane goes down by itself, and it is read");

    // ---- He looks before his socket is back: the thread is read again on a
    // page that is seen, and what he missed is under where he left it.
    await tab(left, "hidden");
    await cut();
    await tell(`@${bo.user.username} while you were cut off ${id}`, { aside: true });
    for (let n = 11; n <= 15; n++) await tell(tall(n));
    await tab(left, "visible");
    await until("that the page he looks at calls, in vain", async () => (await calls()) >= 2);
    check((await unread()) === 6 && (await bell()) === rung + 1, "cut off, then looked at: what he missed is unread");
    await mend();
    await jump.waitFor();
    check((await jump.innerText()).trim() === "6 new messages" && (await inPane(`short ${id}`)) && !(await inPane(`missed 15 of ${id}`)), "back, the pane is where he left it, what he missed counted under it");
    // lint-ok: that nothing is marked has no moment of its own.
    await ann.page.waitForTimeout(2000);
    check((await unread()) === 6 && (await bell()) === rung + 1, "and unread, the word to him too");
    await cut();
    await tell(`under that ${id}`);
    await mend();
    await until("that it is counted too", async () => (await jump.innerText()).trim() === "7 new messages");
    check((await inPane(`short ${id}`)) && (await unread()) === 7, "a drop while he has not gone down: he stays, one more is counted");
    await jump.click();
    await until("they are read at the bottom", async () => (await unread()) === 0 && (await bell()) === rung);

    // ---- A blink while he reads at the bottom.
    // lint-ok: the glide down ends after 720 ms with the pane set on the bottom, which nothing on the page says.
    await left.waitForTimeout(1000);
    await cut();
    await tell(`a blink ${id}`);
    await mend();
    await until("what came in it is on the screen and read", async () => (await unread()) === 0 && (await inPane(`a blink ${id}`)));
    check((await jump.count()) === 0, "a blink as he reads at the bottom: what came in it is read");

    // ---- A card he scrolled away from, answered by the other owner while he
    // is cut off: the older messages he kept are read again too.
    await papi(ann, `/papi/workspaces/${ws.slug}/members/${bo.user.id}/role`, { role: "owner" });
    const { key } = await papi(ann, `/papi/workspaces/${ws.slug}/agents/deployer`, {});
    const agent = async (pathname, data) => {
      const res = await ann.page.request.post(`${base}/api/workspaces/${ws.slug}/agent${pathname}`, { headers: { authorization: `Bearer ${key}` }, data });
      if (!res.ok()) throw new Error(`FAILED: agent ${pathname}: ${res.status()} ${await res.text()}`);
      return (await res.json()).message;
    };
    const ships = (await papi(ann, `/papi/workspaces/${ws.slug}/threads`, { text: `Two to ship ${id}` })).message.thread_id;
    await left.goto(`${base}/w/${ws.slug}/t/${ships}`);
    const line = (n) => left.locator(`#av-log [data-msg-id="${n}"]`);
    const says = (text) => agent("/messages", { thread_id: ships, text });
    const cards = [];
    for (const n of [1, 2]) cards.push((await agent("/approvals", { thread_id: ships, title: `Ship ${n}`, body: "The gate is green.", ref: `deploy-${n}-${id}` })).id);
    await until("his button on each", async () => (await left.locator(".av-ship").count()) === 2);
    let [first, middle] = [];
    for (let n = 1; n <= 55; n++) {
      const { id: at } = await says(`line ${n}`);
      if (n === 1) first = at;
      if (n === 30) middle = at;
    }
    await line(middle).waitFor({ state: "attached" });
    await until("the last of them", async () => (await left.locator("#av-log").textContent()).includes("line 55"));
    // lint-ok: the glide down ends after 720 ms with the pane set on the bottom, which nothing on the page says.
    await left.waitForTimeout(1000);
    await line(middle).evaluate((el) => el.scrollIntoView());
    await left.locator(".av-jump").waitFor();
    const top = () => line(middle).evaluate((el) => Math.round(el.getBoundingClientRect().top));
    const stamped = (card) => line(card).locator(".av-stamp").count();
    const others = async (card, also) => {
      await cut();
      await papi(ann, `/papi/workspaces/${ws.slug}/messages/${card}/answer`, { answer: "approve" });
      await also?.();
      await says(`after ${card}`);
      await mend();
      await left.locator("#av-log").getByText(`after ${card}`).waitFor({ state: "attached" });
    };
    // A browser that does not hold the place itself, as Safari does not.
    await left.locator("#av-log").evaluate((el) => { el.style.overflowAnchor = "none"; });
    const high = async () => (await line(first).boundingBox()).height;
    const [stood, was] = [await top(), await high()];
    await others(cards[0], () => papi(ann, `/papi/workspaces/${ws.slug}/messages/${first}/react`, { reaction: "up" }));
    await until("the card says it is answered", () => stamped(cards[0]));
    check((await line(cards[0]).locator(".av-ship").count()) === 0 && (await line(cards[1]).locator(".av-ship").count()) === 1, "a card far back, answered by another owner while he was cut off, says so; the other still waits");
    check((await high()) > was, "a reaction put on an older message meanwhile is there");
    await until("what he was reading to stand where it stood", async () => Math.abs((await top()) - stood) <= 1);
    check(true, "which made it higher, and what he was reading under it has not moved");
    const badge = left.locator(`.av-item[href$="/t/${ships}"] .av-badge`);
    await until("his row to say it", async () => (await badge.innerText()) === (await jump.innerText()).trim().split(" ")[0]);
    check(true, "his own row counts what is under him, as the button does");

    // ---- The reading of the older ones fails: the button is there to press,
    // and the press itself brings the card up to date.
    await left.route(/[?&]before=/, (route) => route.abort());
    const refusedOnce = left.waitForEvent("requestfailed", (r) => r.url().includes("before="));
    await others(cards[1]);
    await refusedOnce;
    await left.unroute(/[?&]before=/);
    check((await stamped(cards[1])) === 0, "the older ones not read again: the second card is as it was");
    await line(cards[1]).locator(".av-ship").click();
    await until("the card says it is answered", () => stamped(cards[1]));
    check((await left.locator(".av-ship").count()) === 0, "its button, pressed, is refused, and the card becomes what the server says");

    // ---- He leaves.
    asked = Date.now();
    await bo.ctx.close();
    const went = (await until("his dot gone", async () => (await dots(ann.page, bo)) === 0, 45_000)) - asked;
    check(went > 25_000 && went < 40_000, `he closes the last of them: gone after half a minute (${Math.round(went / 1000)} s)`);
    check((await ann.page.locator(".av-member-row .av-av-dot").count()) === 1, "and ann is left");

    const known = evesLines.flatMap((l) => [...l.on, ...l.off]);
    check(evesLines.length > 0 && known.every((who) => who === eve.user.id), "a stranger, in a workspace of her own, was told of nobody but herself");
    check(ann.errors.length + eve.errors.length === 0, "no page errors");
    console.log("test-online passed");
  } finally {
    await browser.close();
  }
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
