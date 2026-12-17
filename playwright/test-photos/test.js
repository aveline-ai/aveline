// The photos smoke (playwright/lanes.txt, lane 1): a person's photo
// against the real server (docs/client.md, "A person's photo"). First the
// pure half, `assets/js/photo/picture.js`, in Node: what a file is by its
// first bytes. Then in the browser: ann (1280) opens the account menu, Add
// a photo opens the file chooser at once; a picture taken sideways (its
// EXIF says so) is the right way up; it is framed with the mouse, the
// wheel, the slider and the keys, and the photo saved is that square, a
// 512 JPEG with nothing of the file it came from; it is on her account
// button, and bo (390), in a thread of hers, sees it with no reload, in
// another workspace they share too. She changes it (a see-through PNG
// comes out on white), a save refused keeps the picture and is tried
// again, one answered after a change heard live does not bring the old one
// back, a photo that will not load shows the initial and moves nothing.
// What is no picture, too many bytes, too many pixels, cut short, or HEIC
// is refused, each said. On bo's phone: the drawer, a finger, two fingers,
// and 320 and 844x390. Removed, it is the initial again, live; ann leaves
// and bo sees her initial. A stranger is refused both doors. It throws on
// the first thing that is wrong.
//
//   bin/check --smokes                  # or --browser: the lane, made fresh
//   PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/test-photos/test.js
//
// Screenshots go to playwright/screenshots/test-photos (or $SHOTS).
const { BASE: base, launch, serverUp } = require("../lib/browser");
const fs = require("fs");
const path = require("path");

const shots = process.env.SHOTS || path.join(__dirname, "..", "screenshots", "test-photos");
fs.mkdirSync(shots, { recursive: true });

function check(ok, what) {
  if (!ok) throw new Error(`FAILED: ${what}`);
  console.log(`  ok  ${what}`);
}

const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

// Polls a condition (no fixed sleep): resolves when it holds, throws after 8 s.
async function until(what, holds) {
  const end = Date.now() + 8000;
  while (Date.now() < end) {
    if (await holds()) return;
    await new Promise((r) => setTimeout(r, 50));
  }
  throw new Error(`FAILED: waited for ${what}`);
}

async function shoot(page, name) {
  await page.waitForTimeout(200); // lint-ok: lets a transition settle before a still, asserts nothing
  await page.screenshot({ path: `${shots}/${name}.png` });
}

async function contextFor(browser, width, height) {
  const phone = width < 600;
  const ctx = await browser.newContext({ viewport: { width, height }, colorScheme: "dark", hasTouch: phone, isMobile: phone });
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  return { ctx, page, errors };
}

async function signIn(who, name) {
  await who.page.goto(`${base}/dev/login-as/${encodeURIComponent(`${name}@example.com`)}?to=/`);
  await who.page.waitForSelector("#home");
  const me = await (await who.page.request.get(`${base}/papi/me`)).json();
  who.csrf = me.csrf;
  who.user = me.user;
}

async function papi(who, method, pathname, body) {
  const res = await who.page.request.fetch(`${base}${pathname}`, {
    method,
    headers: { "x-csrf-token": who.csrf, "content-type": "application/json" },
    data: body,
  });
  return { status: res.status(), json: await res.json().catch(() => null) };
}

// ---- Files, drawn here: quarters of red, green, blue and yellow, so where
// a photo was taken from is in its colours.

const draw = (page, { width, height, type, hole, noise }) =>
  page
    .evaluate(
      async ({ width, height, type, hole, noise }) => {
        const c = Object.assign(document.createElement("canvas"), { width, height });
        const ink = c.getContext("2d");
        ["#d02020", "#20a020", "#2020d0", "#d0c020"].forEach((colour, i) => {
          ink.fillStyle = colour;
          ink.fillRect((i % 2) * (width / 2), Math.floor(i / 2) * (height / 2), width / 2, height / 2);
        });
        if (noise) {
          const dots = ink.getImageData(0, 0, width, height);
          let seed = 7;
          for (let i = 0; i < dots.data.length; i += 1) if (i % 4 !== 3) dots.data[i] = (seed = (seed * 16807) % 2147483647) % 256;
          ink.putImageData(dots, 0, 0);
        }
        if (hole) ink.clearRect(width / 4, height / 4, width / 2, height / 2);
        const blob = await new Promise((done) => c.toBlob(done, type, 0.95));
        return [...new Uint8Array(await blob.arrayBuffer())];
      },
      { width, height, type, hole, noise }
    )
    .then((bytes) => Buffer.from(bytes));

// A JPEG as a phone held upright writes it: its EXIF says to turn it, and
// says where it was taken; a large part before its frame.
function phoned(jpeg, orientation) {
  const tiff = Buffer.from([0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, 0, 0, 0, 0]);
  const part = (marker, body) => {
    const head = Buffer.from([0xff, marker, 0, 0]);
    head.writeUInt16BE(body.length + 2, 2);
    return Buffer.concat([head, body]);
  };
  const exif = part(0xe1, Buffer.concat([Buffer.from("Exif\0\0"), tiff, Buffer.from("GPS 49.28,-123.12")]));
  const thumbs = [1, 2].map(() => part(0xe2, Buffer.alloc(60_000, 7)));
  return Buffer.concat([jpeg.subarray(0, 2), exif, ...thumbs, jpeg.subarray(2)]);
}

const file = (name, mimeType, buffer) => ({ name, mimeType, buffer });

// A PNG that says it is this large, with nothing in it.
const pngHeader = (width, height) => {
  const b = Buffer.alloc(64);
  Buffer.from("89504e470d0a1a0a0000000d49484452", "hex").copy(b);
  b.writeUInt32BE(width, 16);
  b.writeUInt32BE(height, 20);
  return b;
};
const heicHeader = Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from("ftypheic"), Buffer.alloc(40)]);

// ---- The pure half.
async function headers(page) {
  const source = fs.readFileSync(path.join(__dirname, "../../assets/js/photo/picture.js"), "utf8");
  const picture = await import(`data:text/javascript,${encodeURIComponent(source)}`);
  const read = (buffer, n = buffer.length) => picture.read(new Uint8Array(buffer.subarray(0, n)));
  const jpeg = await draw(page, { width: 120, height: 80, type: "image/jpeg" });
  const webp = await draw(page, { width: 120, height: 80, type: "image/webp" });
  const webpClear = await draw(page, { width: 121, height: 83, type: "image/webp", hole: true });
  const png = await draw(page, { width: 120, height: 80, type: "image/png" });
  check(
    same([png, jpeg, webp, webpClear].map((b) => read(b)), [
      { type: "png", width: 120, height: 80 },
      { type: "jpeg", width: 120, height: 80 },
      { type: "webp", width: 120, height: 80 },
      { type: "webp", width: 121, height: 83 },
    ]),
    "a PNG, a JPEG and WebPs: what they are and how large, by their first bytes"
  );
  const lossless = Buffer.alloc(30);
  lossless.write("RIFF", 0);
  lossless.write("WEBPVP8L", 8);
  lossless[20] = 0x2f;
  lossless.writeUInt32LE((1000 - 1) | ((600 - 1) << 14), 21);
  check(same(read(lossless), { type: "webp", width: 1000, height: 600 }), "a lossless WebP");
  const late = phoned(jpeg, 6);
  const looks = [65_536];
  while (read(late, looks.at(-1)).more) looks.push(read(late, looks.at(-1)).more);
  check(looks[1] > 120_000 && looks.every((n, i) => i === 0 || n > looks[i - 1]) && read(late, looks.at(-1)).width === 120, "a JPEG whose size is further in says how far, each look further");
  check(read(heicHeader).type === "heic", "a HEIC is known for one");
  const others = ["GIF89a and more of the file after it", "%PDF-1.7 and more of the file after it", "<svg xmlns='http://www.w3.org/2000/svg'/>", "", "\xff\xd8\xff"];
  check(others.every((s) => read(Buffer.from(s, "latin1")) === null), "a GIF, a PDF, an SVG, nothing at all: no picture");
  const cuts = [png, jpeg, webp, late].every((b) => {
    for (let n = 0; n < Math.min(b.length, 400); n += 1) {
      const found = read(b, n);
      if (found && !found.more && !(found.width > 0 && found.height > 0)) return false;
    }
    return true;
  });
  check(cuts, "cut anywhere, a header is read or is not, never thrown on");
  check(
    same([picture.tooLarge(8000, 5000), picture.tooLarge(8000, 5001), picture.tooLarge(0, 9)], [null, "pixels", "unreadable"]),
    "40 megapixels are opened, one row more is not"
  );
  const sizes = [[4032, 3024], [3024, 4032], [500, 300], [30_000, 1000], [1, 1]].map(([w, h]) => picture.workSize(w, h));
  check(
    same(sizes, [
      { width: 2731, height: 2048 },
      { width: 2048, height: 2731 },
      { width: 500, height: 300 },
      { width: 4096, height: 137 },
      { width: 1, height: 1 },
    ]),
    "a large picture is drawn down to what is worked on, a small one left as it is"
  );
}

// ---- What a clock on somebody's wall says, in Node: each read by hand.
async function clocks() {
  const source = fs.readFileSync(path.join(__dirname, "../../assets/js/person/local_time.js"), "utf8");
  const { localTime, untilNext } = await import(`data:text/javascript,${encodeURIComponent(source)}`);
  const at = (zone, utc, mine = "Europe/Lisbon") => localTime(zone, Date.parse(utc), mine);
  const says = (cases, what) => {
    const wrong = cases.filter(([zone, utc, mine, line]) => at(zone, utc, mine) !== line).map(([zone, utc, mine, line]) => `${zone} ${utc}: ${at(zone, utc, mine)}, not ${line}`);
    if (wrong.length) console.error(wrong.join("\n"));
    check(wrong.length === 0, what);
  };
  says(
    [
      ["Europe/Lisbon", "2026-12-16T15:42:59Z", "Europe/Lisbon", "3:42 pm local time"],
      ["Europe/London", "2026-12-16T15:42:00Z", "Europe/Lisbon", "3:42 pm local time"],
      ["America/New_York", "2026-12-16T15:42:00Z", "Europe/Lisbon", "10:42 am local time (5 h behind)"],
      ["Europe/Paris", "2026-12-16T11:05:00Z", "Europe/Lisbon", "12:05 pm local time (1 h ahead)"],
    ],
    "the time where they are, and how far off only where the clocks differ"
  );
  says(
    [
      ["Asia/Kolkata", "2026-12-16T15:42:00Z", "Europe/Lisbon", "9:12 pm local time (5 h 30 min ahead)"],
      ["Asia/Kathmandu", "2026-12-16T15:42:00Z", "Asia/Kolkata", "9:27 pm local time (15 min ahead)"],
      ["America/St_Johns", "2026-12-16T15:42:00Z", "America/Halifax", "12:12 pm local time (30 min ahead)"],
    ],
    "half hours and quarters"
  );
  says(
    [
      ["Asia/Tokyo", "2026-12-16T16:10:00Z", "Europe/Lisbon", "Thu 1:10 am local time (9 h ahead)"],
      ["America/Los_Angeles", "2026-12-16T05:00:00Z", "Europe/Lisbon", "Tue 9:00 pm local time (8 h behind)"],
      ["Pacific/Kiritimati", "2026-12-31T11:00:00Z", "Pacific/Pago_Pago", "Fri 1:00 am local time (25 h ahead)"],
      ["Asia/Tokyo", "2026-12-31T15:00:00Z", "UTC", "Fri 12:00 am local time (9 h ahead)"],
    ],
    "another day is named, over the date line, a month's end and a year's"
  );
  says(
    [
      // Spring in New York three weeks before London's; and the hour it skips.
      ["America/New_York", "2026-03-08T06:59:00Z", "Europe/London", "1:59 am local time (5 h behind)"],
      ["America/New_York", "2026-03-08T07:00:00Z", "Europe/London", "3:00 am local time (4 h behind)"],
      ["America/New_York", "2026-03-29T01:00:00Z", "Europe/London", "Sat 9:00 pm local time (5 h behind)"],
      // Half an hour of it, the other way round the year.
      ["Australia/Lord_Howe", "2026-07-01T00:00:00Z", "Australia/Sydney", "10:30 am local time (30 min ahead)"],
      ["Australia/Lord_Howe", "2026-12-16T00:00:00Z", "Australia/Sydney", "11:00 am local time"],
    ],
    "daylight saving, theirs and the reader's, on the minute it begins"
  );
  check([undefined, null, "", "Mars/Olympus", "no zone"].every((z) => at(z, "2026-12-16T15:42:00Z") === null), "no zone, or one nobody knows: no line");
  check(untilNext(Date.parse("2026-12-16T15:42:59.900Z")) === 100 && untilNext(Date.parse("2026-12-16T15:42:00Z")) === 60_000, "and it turns with the minute");
}

// ---- In the page.

const openMenu = async (page) => {
  if (await page.locator("#account-menu").count()) return;
  if ((await page.locator("#nav-open").isVisible()) && !(await page.locator("#drawer").count())) await page.click("#nav-open");
  await page.click("#account-button");
  await page.waitForSelector("#account-menu");
};

// Pressed in the menu, the chooser is there at once; `given` is chosen.
const choose = async (page, given, button = "#account-photo") => {
  if (button === "#account-photo") await openMenu(page);
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.click(button)]);
  await chooser.setFiles(given);
};

const framing = async (page, given) => {
  await choose(page, given);
  await page.waitForSelector("#photo-stage");
  await until("the picture", () => page.$eval("#photo-stage img", (i) => i.complete && i.naturalWidth > 0));
};

// Where the square is, read off the stage: the picture's corner and width
// in frames (the same numbers the previews are drawn from).
const square = (page) =>
  page.$eval("#photo-stage .ph-at", async (at) => {
    // Two frames: what was done last is drawn.
    await new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)));
    const box = at.getBoundingClientRect();
    const img = at.querySelector("img").getBoundingClientRect();
    const r = (n) => Math.round(n * 1000) / 1000;
    return { x: r((box.x - img.x) / box.width), y: r((box.y - img.y) / box.width), width: r(img.width / box.width), height: r(img.height / box.width) };
  });

const save = async (page) => {
  const [res] = await Promise.all([page.waitForResponse((r) => r.url() === `${base}/papi/me/photo` && r.request().method() === "POST"), page.click("#photo-yes")]);
  const body = await res.json();
  if (res.status() !== 200) throw new Error(`FAILED: a save was answered ${res.status()} ${JSON.stringify(body)}`);
  await page.waitForSelector("#photo-dialog", { state: "detached" });
  return body.photo;
};

// The photo as it is served, and its colours at a point (0 to 1).
async function served(page, version) {
  const res = await page.request.get(`${base}/papi/me/photo/${version}`);
  const bytes = await res.body();
  const at = await page.evaluate(async (version) => {
    const img = new Image();
    img.src = `/papi/me/photo/${version}`;
    await img.decode();
    const c = Object.assign(document.createElement("canvas"), { width: img.naturalWidth, height: img.naturalHeight });
    const ink = c.getContext("2d");
    ink.drawImage(img, 0, 0);
    const name = ([r, g, b]) => {
      if (r > 225 && g > 225 && b > 225) return "white";
      if (r > 160 && g > 150) return "yellow";
      return r > g && r > b ? "red" : g > b ? "green" : "blue";
    };
    const colour = (x, y) => name(ink.getImageData(Math.round(x * (c.width - 1)), Math.round(y * (c.height - 1)), 1, 1).data);
    return { size: [c.width, c.height], corners: [colour(0.05, 0.05), colour(0.95, 0.05), colour(0.05, 0.95), colour(0.95, 0.95)], middle: colour(0.5, 0.5) };
  }, version);
  return { ...at, type: res.headers()["content-type"], bytes };
}

const photoOf = (page, id, size = 24) =>
  page.evaluate(
    ([id, size]) => {
      const av = document.querySelector(`.av-av.is-${size}[data-person="${id}"]`);
      const img = av?.querySelector("img");
      return av ? { version: img ? Number(img.src.split("/").pop()) : null, drawn: !!img && img.complete && img.naturalWidth > 0, lost: av.hasAttribute("data-lost") } : null;
    },
    [id, size]
  );
const shows = (page, id, version, size) =>
  until(`${version ? `photo ${version}` : "the initial"} at ${size || 24}`, async () => {
    const now = await photoOf(page, id, size);
    return now && now.version === version && (version === null || now.drawn);
  });

const focusIs = (page, id) => until(`the focus on ${id}`, () => page.evaluate((id) => document.activeElement?.id === id, id));
const fitsAcross = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);

async function main() {
  await serverUp();
  const browser = await launch();
  const id = Date.now().toString(36);
  try {
    const ann = await contextFor(browser, 1280, 800);
    const bo = await contextFor(browser, 390, 844);
    await signIn(ann, `ann-${id}`);
    await signIn(bo, `bo-${id}`);
    await headers(ann.page);
    await clocks();

    // ---- Two workspaces both are in, a thread of ann's in the first.
    const made = [];
    for (const n of [1, 2]) {
      const ws = (await papi(ann, "POST", "/papi/workspaces", { name: `Photos ${n}`, slug: `photos-${n}-${id}` })).json.workspace;
      const invite = await papi(ann, "POST", `/papi/workspaces/${ws.slug}/invites`, {});
      const joined = await papi(bo, "POST", `/papi/invites/${invite.json.token}/accept`, {});
      if (joined.status !== 200) throw new Error(`FAILED: bo joins: ${joined.status} ${JSON.stringify(joined.json)}`);
      made.push(ws);
    }
    const [first, second] = made;
    const said = await papi(ann, "POST", `/papi/workspaces/${first.slug}/threads`, { text: "Who is who here?" });
    const thread = said.json.message.thread_id;
    await ann.page.goto(`${base}/w/${first.slug}/t/${thread}`);
    await bo.page.goto(`${base}/w/${first.slug}/t/${thread}`);
    await Promise.all([ann, bo].map((who) => who.page.waitForSelector(`[data-msg-id='${said.json.message.id}']`)));
    const boElsewhere = await bo.ctx.newPage();
    await boElsewhere.setViewportSize({ width: 1100, height: 800 });
    await boElsewhere.goto(`${base}/w/${second.slug}/team/${ann.user.id}`);
    await boElsewhere.waitForSelector("#av-member-page");
    await shows(bo.page, ann.user.id, null);
    check(true, "with no photo ann is her initial, in bo's thread");

    // ---- Added: the chooser at once, a picture taken sideways.
    const wide = await draw(ann.page, { width: 1600, height: 1200, type: "image/jpeg" });
    await openMenu(ann.page);
    check((await ann.page.textContent("#account-photo")) === "Add a photo" && !(await ann.page.locator("#account-photo-remove").count()), "the account menu: Add a photo, and nothing to remove");
    // Turned a quarter: what was left and top is at the top right.
    await framing(ann.page, file("IMG_1.JPG", "image/jpeg", phoned(wide, 6)));
    check(true, "Add a photo opens the file chooser, and the picture chosen opens to be framed");
    check(same(await square(ann.page), { x: 0, y: 0.167, width: 1, height: 1.333 }), "it opens upright, the largest square in the middle");
    await focusIs(ann.page, "photo-stage");
    await until("the keys to be said", async () => /Arrow keys/.test(await ann.page.textContent("#photo-line")));
    check(true, "the keys are its own, and said");
    await shoot(ann.page, "01-crop-desktop");

    // The keys, the slider, the wheel, the mouse.
    await ann.page.keyboard.press("ArrowDown");
    check((await square(ann.page)).y === 0.117, "an arrow moves the picture its way");
    await ann.page.keyboard.press("+");
    check((await square(ann.page)).width === 1.1, "+ zooms");
    await ann.page.keyboard.press("-");
    check((await square(ann.page)).width === 1, "- comes back");
    await ann.page.locator("#photo-zoom").fill("200");
    check((await square(ann.page)).width === 2, "the slider zooms");
    const stage = await ann.page.locator("#photo-stage").boundingBox();
    const mid = { x: stage.x + stage.width / 2, y: stage.y + stage.height / 2 };
    const before = await square(ann.page);
    await ann.page.mouse.move(mid.x, mid.y);
    await ann.page.mouse.down();
    await ann.page.mouse.move(mid.x + 60, mid.y + 30, { steps: 4 });
    // Out past the stage: still held.
    await ann.page.mouse.move(stage.x + stage.width + 200, mid.y + 30, { steps: 4 });
    const held = await square(ann.page);
    await ann.page.mouse.up();
    await ann.page.mouse.move(mid.x, mid.y - 90);
    check(held.x === 0 && held.y < before.y && same(await square(ann.page), held), "the mouse carries it, outside the stage too, to its edge and no further; let go, it stays");
    await ann.page.mouse.move(mid.x, mid.y);
    await ann.page.mouse.wheel(0, -200);
    check((await square(ann.page)).width > held.width, "the wheel zooms");
    const look = await ann.page.$$eval(".ph-small", (all) => all.map((s) => Math.round((1000 * s.querySelector("img").getBoundingClientRect().width) / s.getBoundingClientRect().width) / 1000));
    check(look.length === 2 && look.every((w) => Math.abs(w - 2 * 1.65) < 0.02), "how it will look, at both sizes, is the same square");

    // To the top left corner, close: one colour alone, which turned is blue.
    await ann.page.locator("#photo-zoom").fill("400");
    await ann.page.locator("#photo-stage").focus();
    for (let i = 0; i < 160; i += 1) await ann.page.keyboard.press(i % 2 ? "ArrowRight" : "ArrowDown");
    const corner = await square(ann.page);
    check(corner.x === 0 && corner.y === 0 && corner.width === 4, "in the corner, as close as it goes");
    const one = await save(ann.page);
    const photo = await served(ann.page, one);
    check(same(photo.size, [512, 512]) && photo.type === "image/jpeg" && photo.bytes.length <= 200_000, `saved: a 512 square JPEG (${photo.bytes.length} bytes)`);
    check(photo.corners.every((c) => c === "blue") && photo.middle === "blue", "it is the square that was framed, of the picture the right way up");
    check(!photo.bytes.includes("Exif") && !photo.bytes.includes("GPS"), "with nothing of the file it came from");
    await focusIs(ann.page, "account-button");
    await until("ann's button", () => ann.page.$eval("#account-button img", (i, v) => i.naturalWidth > 0 && i.src.endsWith(`/papi/me/photo/${v}`), one));
    check(true, "it is on her account button, and the focus is back there");
    await shows(bo.page, ann.user.id, one);
    await shows(boElsewhere, ann.user.id, one, 96);
    await shows(boElsewhere, ann.user.id, one, 32);
    check(true, "bo sees it with no reload: in the thread, and on Team in another workspace");
    await shoot(bo.page, "02-seen-live-phone");
    await shoot(boElsewhere, "03-team-member");

    // ---- A photo moves nothing, come or not come.
    const place = () => bo.page.$eval(`.av-group-head .av-av[data-person="${ann.user.id}"]`, (av) => { const b = (e) => { const r = e.getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; }; return [b(av), b(av.nextElementSibling), b(av.closest(".av-group"))]; });
    const withPhoto = await place();
    // Each image's first request fails; the next waits to be let through.
    const tried = [];
    let letBack;
    const back = new Promise((done) => (letBack = done));
    await bo.page.route("**/people/**", async (route) => {
      const url = route.request().url();
      tried.push(url);
      if (tried.filter((u) => u === url).length === 1) return route.abort();
      await back;
      return route.continue();
    });
    await bo.page.evaluate((id) => document.querySelectorAll(`[data-person="${id}"] img`).forEach((img, i) => (img.src = `${img.src}?try=${i}`)), ann.user.id);
    await until("the photo lost", async () => (await photoOf(bo.page, ann.user.id)).lost);
    const letter = await bo.page.$eval(`.av-group-head .av-av[data-person="${ann.user.id}"]`, (av) => ({ text: av.textContent, colour: getComputedStyle(av).color, ground: getComputedStyle(av).backgroundColor, img: getComputedStyle(av.querySelector("img")).visibility }));
    check(letter.text === ann.user.username[0].toUpperCase() && letter.colour !== "rgba(0, 0, 0, 0)" && letter.img === "hidden", "a photo that does not load is the initial on its colour");
    check(same(await place(), withPhoto), "and nothing moved");
    letBack();
    await until("the photo again, everywhere", async () => (await bo.page.locator(`[data-person="${ann.user.id}"][data-lost]`).count()) === 0);
    check(tried.length > 0 && new Set(tried).size * 2 === tried.length, "asked for once more by itself, it is there again");
    await bo.page.unroute("**/people/**");

    // ---- Changed: a see-through PNG; a save refused, then again.
    await openMenu(ann.page);
    check((await ann.page.textContent("#account-photo")) === "Change photo" && (await ann.page.locator("#account-photo-remove").count()) === 1, "the menu: Change photo and Remove photo");
    await shoot(ann.page, "04-menu");
    await framing(ann.page, file("logo.png", "image/png", await draw(ann.page, { width: 300, height: 300, type: "image/png", hole: true })));
    await ann.page.route(`${base}/papi/me/photo`, (route) => route.fulfill({ status: 500, contentType: "application/json", body: "{}" }));
    await ann.page.click("#photo-yes");
    await ann.page.waitForSelector("#photo-line.is-error");
    check((await ann.page.textContent("#photo-line")) === "Couldn't save your photo. Try again." && (await ann.page.locator("#photo-stage").count()) === 1, "a save that fails says so and keeps the picture");
    await focusIs(ann.page, "photo-yes");
    await shoot(ann.page, "05-save-failed");
    await ann.page.unroute(`${base}/papi/me/photo`);
    const two = await save(ann.page);
    const clear = await served(ann.page, two);
    check(two > one && clear.middle === "white" && same(clear.corners, ["red", "green", "blue", "yellow"]), "tried again it is saved; what was see-through is white");
    await shows(bo.page, ann.user.id, two);
    check((await ann.page.request.get(`${base}/papi/me/photo/${one}`)).status() === 404, "the one before is served no more");

    // ---- An answer older than what was heard: ann changes it in two tabs.
    const other = await ann.ctx.newPage();
    await other.goto(`${base}/w/${first.slug}`);
    await other.waitForSelector("#av-inbox");
    let letGo;
    const gate = new Promise((done) => (letGo = done));
    await ann.page.route(`${base}/papi/me/photo`, async (route) => {
      const response = await route.fetch();
      await gate;
      await route.fulfill({ response });
    });
    await framing(ann.page, file("a.jpg", "image/jpeg", wide));
    await ann.page.click("#photo-yes");
    await until("the first tab's, live", async () => (await photoOf(other, ann.user.id))?.version > two);
    // Nothing but noise, the largest a photo can come out, in a browser
    // whose best quality is over what may be sent.
    await other.evaluate(() => {
      const was = HTMLCanvasElement.prototype.toBlob;
      HTMLCanvasElement.prototype.toBlob = function (done, type, quality) {
        const padded = (blob) => done(new Blob([blob, new Uint8Array(100_000)], { type }));
        was.call(this, this.width === 512 && quality > 0.8 ? padded : done, type, quality);
      };
    });
    await framing(other, file("b.png", "image/png", await draw(other, { width: 512, height: 512, type: "image/png", noise: true })));
    const four = await save(other);
    const noise = (await served(other, four)).bytes.length;
    check(noise > 100_000 && noise <= 200_000, `a picture of noise still fits, its quality a step down (${noise} bytes)`);
    await shows(ann.page, ann.user.id, four);
    letGo();
    await ann.page.waitForSelector("#photo-dialog", { state: "detached" });
    await shows(ann.page, ann.user.id, four);
    check((await ann.page.getAttribute("#account-button img", "src")).endsWith(`/${four}`), "a save answered after a newer one was heard does not bring the older back");
    await ann.page.unroute(`${base}/papi/me/photo`);
    await other.close();

    // ---- Refused, each with its reason, nothing sent.
    let sent = 0;
    ann.page.on("request", (r) => r.url() === `${base}/papi/me/photo` && (sent += 1));
    const refusals = [
      [file("notes.png", "image/png", Buffer.from("not a picture at all, whatever its name says")), "That file is not a picture", "Choose a PNG, JPEG or WebP."],
      [file("big.jpg", "image/jpeg", Buffer.alloc(33_500_000)), "That picture is too big", "It is 34 MB. Choose one of 20 MB or less."],
      [file("bomb.png", "image/png", pngHeader(50_000, 50_000)), "That picture is too big", "Choose one of 40 megapixels or less."],
      [file("cut.jpg", "image/jpeg", wide.subarray(0, 700)), "That picture can't be opened", "It may be damaged. Choose another."],
      [file("IMG_2.HEIC", "image/heic", heicHeader), "This browser can't open HEIC", "Choose a PNG, JPEG or WebP."],
    ];
    for (const [i, [given, title, note]] of refusals.entries()) {
      if (i === 0) await choose(ann.page, given);
      else await choose(ann.page, given, "#photo-yes");
      await until(`"${title}"`, async () => (await ann.page.locator("#photo-refused").allInnerTexts()).join("").includes(note));
      check((await ann.page.innerText("#photo-refused")).includes(title), `${given.name}: ${title}. ${note}`);
      if (i === 0) await shoot(ann.page, "06-refused");
    }
    check((await ann.page.textContent("#photo-yes")) === "Choose another" && sent === 0, "Choose another each time, and nothing was sent");
    await ann.page.keyboard.press("Escape");
    await ann.page.waitForSelector("#photo-dialog", { state: "detached" });
    await focusIs(ann.page, "account-button");
    check(true, "Escape closes it, the focus back on the account button");

    // ---- A phone: the drawer, a finger, two.
    await framing(bo.page, file("IMG_3.JPG", "image/jpeg", wide));
    const area = await bo.page.locator("#photo-stage").boundingBox();
    const c = { x: area.x + area.width / 2, y: area.y + area.height / 2 };
    const touch = await bo.ctx.newCDPSession(bo.page);
    const fingers = (type, points) => touch.send("Input.dispatchTouchEvent", { type, touchPoints: points.map(([x, y], i) => ({ x, y, id: i })) });
    const start = await square(bo.page);
    await fingers("touchStart", [[c.x, c.y]]);
    for (const d of [10, 20, 30]) await fingers("touchMove", [[c.x + d, c.y]]);
    await fingers("touchEnd", []);
    await until("the finger to carry it", async () => (await square(bo.page)).x < start.x);
    check((await square(bo.page)).width === start.width, "a finger carries the picture");
    await fingers("touchStart", [[c.x - 30, c.y], [c.x + 30, c.y]]);
    for (const d of [40, 50, 60]) await fingers("touchMove", [[c.x - d, c.y], [c.x + d, c.y]]);
    await fingers("touchEnd", []);
    await until("two fingers to zoom", async () => Math.abs((await square(bo.page)).width - 2 * start.width) < 0.1);
    check(true, "two fingers zoom it");
    const whole = () => bo.page.evaluate(() => { const b = (s) => document.querySelector(s).getBoundingClientRect(); return b("#photo-yes").bottom <= innerHeight && b("#photo-close").top >= 0; });
    check((await whole()) && (await fitsAcross(bo.page)), "all of it is on a phone's screen");
    await shoot(bo.page, "07-crop-phone");
    await bo.page.setViewportSize({ width: 320, height: 568 });
    check(await fitsAcross(bo.page), "320 wide: nothing runs off the side");
    await shoot(bo.page, "08-crop-320");
    await bo.page.setViewportSize({ width: 844, height: 390 });
    check((await whole()) && (await fitsAcross(bo.page)), "on its side all of it is on the screen too");
    await shoot(bo.page, "09-crop-844x390");
    await bo.page.setViewportSize({ width: 390, height: 844 });
    const bos = await save(bo.page);
    check((await bo.page.locator("#drawer").count()) === 1, "saved, the drawer is there under it");
    await until("bo's, in the drawer", () => bo.page.$eval("#account-button img", (i, v) => i.naturalWidth > 0 && i.src.endsWith(`/${v}`), bos));
    await shoot(bo.page, "10-drawer-phone");
    await bo.page.keyboard.press("Escape");

    // ---- Where else: the @ picker.
    await ann.page.fill("#av-input", `@${bo.user.username.slice(0, -1)}`);
    await until("bo in the @ picker", async () => (await photoOf(ann.page, bo.user.id, 20))?.drawn);
    check(true, "the @ picker shows bo's photo");
    await shoot(ann.page, "11-picker");
    await ann.page.fill("#av-input", "");

    // ---- The bell and a doc's history.
    const talk = (who, text) => papi(who, "POST", `/papi/workspaces/${first.slug}/threads/${thread}/messages`, { text });
    for (const n of [1, 2, 3, 4, 5, 6]) await talk(n % 2 ? ann : bo, `Line ${n}`);
    const last = (await talk(bo, `@${ann.user.username} have a look`)).json.message.id;
    await ann.page.waitForSelector(`[data-msg-id='${last}']`);
    await ann.page.click("#av-bell");
    const note = `.av-bell-item[data-subject="${thread}"]`;
    await until("bo's photo in the bell", async () => (await photoOf(ann.page, bo.user.id, 34))?.drawn);
    check((await ann.page.innerText(note)).includes("left you a note") && (await ann.page.locator(`${note} .av-bell-av`).count()) === 0, "a note in the bell wears the photo of whoever left it");
    await shoot(ann.page, "12-bell");
    await ann.page.keyboard.press("Escape");
    await ann.page.waitForSelector("#av-bell-panel", { state: "detached" });
    const wrote = await papi(bo, "POST", `/papi/workspaces/${first.slug}/docs`, { title: "Who we are", body: "Two people.", why: "First words", tags: [] });
    const reader = await ann.ctx.newPage();
    await reader.goto(`${base}/w/${first.slug}/docs/${wrote.json.doc.slug}/history`);
    await until("bo's photo in the history", async () => (await photoOf(reader, bo.user.id, 20))?.drawn);
    check((await reader.locator("#av-doc-ver-1 .av-writer").first().innerText()).includes(bo.user.username), "a doc's history shows it beside their name");
    await shoot(reader, "13-history");
    await reader.close();

    // ---- A person's card. The last of bo's messages is at the thread's
    // foot: the card is whole on the screen all the same.
    const card = "#av-person-card";
    const button = (who, id) => who.page.locator(`.av-person-btn:has([data-person="${id}"])`);
    const bosButton = button(ann, bo.user.id).last();
    const bosButtonId = await bosButton.getAttribute("id");
    const around = (page) =>
      page.evaluate(() => {
        const b = document.querySelector("#av-person-card").getBoundingClientRect();
        return { left: b.left, top: b.top, right: b.right, bottom: b.bottom, w: innerWidth, h: innerHeight };
      });
    const inside = (b) => b.left >= 0 && b.top >= 0 && b.right <= b.w && b.bottom <= b.h;
    const places = () => ann.page.$$eval(".av-group, .av-person-btn, #av-input", (els) => els.map((e) => { const b = e.getBoundingClientRect(); return [b.x, b.y, b.width, b.height]; }));
    const laid = await places();
    await bosButton.locator(".av-name").click();
    await ann.page.waitForSelector(card);
    await focusIs(ann.page, "av-person-card");
    const said1 = await ann.page.innerText(card);
    check([bo.user.username, "MEMBER", "Here since", `Invited by ${ann.user.username}`].every((w) => said1.includes(w)), "a press on a name opens their card: who, their role, since when, invited by whom");
    await until("the photo on it", async () => (await photoOf(ann.page, bo.user.id, 240))?.drawn);
    const spot = await around(ann.page);
    const face = await bosButton.boundingBox();
    check(inside(spot) && Math.abs(spot.left - (face.x + face.width + 8)) < 1, "beside the picture and the name, all of it on the screen");
    check(same(await places(), laid), "and nothing under it moved");
    await shoot(ann.page, "14-card-desktop");
    await ann.page.keyboard.press("Tab");
    await focusIs(ann.page, "av-person-team");
    await ann.page.keyboard.press("Tab");
    await focusIs(ann.page, "av-person-card");
    await ann.page.keyboard.press("Shift+Tab");
    await focusIs(ann.page, "av-person-team");
    check(true, "Tab stays in it");
    await ann.page.keyboard.press("Escape");
    await ann.page.waitForSelector(card, { state: "detached" });
    await focusIs(ann.page, bosButtonId);
    check(true, "Escape closes it, the focus back on the button");
    await ann.page.keyboard.press("Enter");
    await ann.page.waitForSelector(card);
    await focusIs(ann.page, "av-person-card");
    await ann.page.mouse.click(1200, 120);
    await ann.page.waitForSelector(card, { state: "detached" });
    await focusIs(ann.page, bosButtonId);
    check(true, "Enter opens it, a press beside it closes it");
    await button(ann, bo.user.id).first().locator(".av-av").click();
    await ann.page.click("#av-person-team");
    await ann.page.waitForSelector("#av-member-page");
    check(ann.page.url().endsWith(`/team/${bo.user.id}`) && (await ann.page.locator(card).count()) === 0, "See in Team goes there, the card gone");
    await ann.page.goto(`${base}/w/${first.slug}/t/${thread}`);
    await ann.page.waitForSelector(`[data-msg-id='${last}']`);

    {
      // ---- The same card under a mouse, wherever a person is shown. Whoever
      // came last to a page of theirs said their zone; bo's is another now.
      await until("bo's own zone, said by his page", async () => (await papi(bo, "GET", "/papi/me")).json.user.zone === (await bo.page.evaluate(() => Intl.DateTimeFormat().resolvedOptions().timeZone)));
      check(true, "a page says its browser's time zone, quietly");
      check((await papi(bo, "POST", "/papi/me/zone", { zone: "Asia/Kolkata" })).status === 200, "bo is somewhere else");
      const page = ann.page;
      const clock = `${card} av-local-time`;
      // Would it open, or go, it has by now: `Workspace.PersonHover.times`.
      const rested = () => page.waitForTimeout(700); // lint-ok: that nothing opens can only be seen by waiting longer than it would take
      const cards = () => page.locator(card).count();
      const away = async () => { await page.mouse.move(1270, 790); await page.waitForSelector(card, { state: "detached" }); };
      const onto = async (what) => { const b = await what.boundingBox(); await page.mouse.move(b.x + b.width / 2, b.y + b.height / 2, { steps: 3 }); };
      const opens = async (what, whose) => { await onto(what); await until("the card under the mouse", async () => (await cards()) === 1 && (await page.locator(card).innerText()).includes(whose.user.username)); };
      const bos2 = button(ann, bo.user.id).last();
      await page.mouse.move(1270, 790);
      await page.click("#av-input");
      const before = await places();
      // Every time it comes or goes is counted.
      await page.evaluate(() => {
        window.cardTurns = 0;
        let there = false;
        new MutationObserver(() => { const now = !!document.querySelector("#av-person-card"); if (now !== there) window.cardTurns += 1; there = now; }).observe(document.body, { childList: true, subtree: true });
      });
      await opens(bos2.locator(".av-av"), bo);
      await until("the time where he is, live", async () => (await page.locator(clock).count()) === 1 && /^((Mon|Tue|Wed|Thu|Fri|Sat|Sun) )?\d{1,2}:\d\d [ap]m local time/.test(await page.innerText(clock)));
      check(true, "a mouse resting on his picture opens the card, with the time where he is, live");
      await rested();
      check((await cards()) === 1 && (await page.evaluate(() => window.cardTurns)) === 1, "resting on, it stays, opened once");
      await focusIs(page, "av-input");
      const apart = await page.evaluate((id) => { const [a, b] = [document.querySelector("#av-person-card"), document.getElementById(id)].map((e) => e.getBoundingClientRect()); return a.left >= b.right || a.right <= b.left || a.top >= b.bottom || a.bottom <= b.top; }, await bos2.getAttribute("id"));
      check(apart && inside(await around(page)), "beside him, never over him, all of it on the screen");
      check((await page.locator(".av-person-scrim").count()) === 0 && same(await places(), before), "the focus stays in the composer, nothing is dimmed, nothing moved");
      await until("the photo on it", async () => (await photoOf(page, bo.user.id, 240))?.drawn);
      await shoot(page, "14-hover");

      await onto(page.locator("#av-person-team"));
      await rested();
      check((await cards()) === 1, "the mouse travels into it, and it stays");
      await page.mouse.move(1270, 790);
      await page.waitForSelector(card, { state: "detached" });
      check(true, "leaving it closes it");
      await onto(bos2.locator(".av-av"));
      await page.mouse.move(1270, 790, { steps: 2 });
      await rested();
      check((await cards()) === 0, "a mouse only passing opens none");

      // ---- Down to the composer: the card is neither on the way nor over it.
      const footTop = () => page.$eval("#av-foot", (f) => f.getBoundingClientRect().top);
      await opens(bos2.locator(".av-name"), bo);
      const lastHead = await bos2.boundingBox();
      check((await around(page)).bottom <= Math.min(lastHead.y + lastHead.height + 1, await footTop()), "for the last at the thread's foot it goes up from the name: over the composer, and not beside the way to it");
      const [name, box] = [await bos2.locator(".av-name").boundingBox(), await page.locator("#av-input").boundingBox()];
      await page.focus("#av-bell");
      await page.mouse.move(name.x + name.width / 2, box.y + box.height / 2, { steps: 12 });
      await page.mouse.down();
      await page.mouse.up();
      await focusIs(page, "av-input");
      await page.waitForSelector(card, { state: "detached" });
      check(page.url().endsWith(`/t/${thread}`), "from a name straight down and a press: the caret is in the composer, and the page the same");
      for (const height of [600, 700, 900]) {
        await page.setViewportSize({ width: 1280, height });
        const seen = button(ann, bo.user.id);
        for (let i = 0; i < (await seen.count()); i += 1) {
          await page.mouse.move(1270, height - 5);
          await page.waitForSelector(card, { state: "detached" });
          const r = await seen.nth(i).boundingBox();
          if (r.y < 120 || r.y + r.height > (await footTop())) continue;
          await opens(seen.nth(i), bo);
          const at = await around(page);
          if (!inside(at) || at.bottom > (await footTop())) throw new Error(`FAILED: at ${height} high, the head at ${r.y}: the card ends at ${at.bottom}`);
        }
      }
      check(true, "so for every head on the screen, at 600, 700 and 900 high");
      await page.setViewportSize({ width: 1280, height: 520 });
      await page.mouse.move(1270, 515);
      await onto(bos2);
      await rested();
      check((await cards()) === 0, "a window too low for it over the composer: none");
      await page.setViewportSize({ width: 1280, height: 800 });
      await away();

      // Pressed while it is up: the same element, in its place, at every frame.
      await opens(bos2.locator(".av-name"), bo);
      const kept = await page.evaluateHandle(() => {
        const el = document.querySelector("#av-person-card");
        const seen = { el, img: el.querySelector("img"), box: JSON.stringify(el.getBoundingClientRect()), gone: 0, frames: 0 };
        const look = () => { seen.frames += 1; const now = document.querySelector("#av-person-card"); if (now !== el || el.querySelector("img") !== seen.img || JSON.stringify(now.getBoundingClientRect()) !== seen.box) seen.gone += 1; if (!seen.over) requestAnimationFrame(look); };
        look();
        return seen;
      });
      await bos2.locator(".av-name").click();
      await focusIs(page, "av-person-card");
      await page.mouse.move(1270, 790);
      await rested();
      const held = await kept.evaluate((seen) => { seen.over = true; return { gone: seen.gone, frames: seen.frames }; });
      check(held.gone === 0 && held.frames > 5 && (await page.getAttribute(card, "role")) === "dialog", "a press pins it, the same one in the same place, and then it stays without the mouse");
      await page.keyboard.press("Escape");
      await page.waitForSelector(card, { state: "detached" });

      // A key, a wheel, a press elsewhere.
      await opens(bos2, bo);
      await page.keyboard.press("Shift");
      check((await cards()) === 1, "Shift alone is no typing; a press elsewhere closes it");
      await page.mouse.click(1270, 400);
      await page.waitForSelector(card, { state: "detached" });
      await page.click("#av-input");
      await away();
      await opens(bos2, bo);
      await page.keyboard.type("a");
      await page.waitForSelector(card, { state: "detached" });
      await rested();
      check((await cards()) === 0 && (await page.inputValue("#av-input")).endsWith("a"), "typing closes it, the words go where they went, and it does not come back under a still mouse");
      // What a browser says by itself: of a page that moved under a mouse at
      // rest (where the mouse was already), and of a finger and just after.
      const told = (pointerType, by, after) =>
        bos2.evaluate((el, [pointerType, by, after]) => {
          const at = window.mouseAt;
          if (after) document.dispatchEvent(new PointerEvent("pointerup", { pointerType: after, bubbles: true }));
          el.dispatchEvent(new PointerEvent("pointerover", { pointerType, bubbles: true, screenX: at.x + by, screenY: at.y }));
        }, [pointerType, by, after]);
      await away();
      await page.evaluate(() => document.addEventListener("pointermove", (e) => (window.mouseAt = { x: e.screenX, y: e.screenY }), true));
      await page.mouse.move(1260, 780);
      await until("the mouse there", () => page.evaluate(() => Boolean(window.mouseAt)));
      await page.keyboard.press("End");
      await told("mouse", 0);
      await rested();
      check((await cards()) === 0, "someone coming under a mouse that did not move opens nothing");
      await told("touch", 3);
      await rested();
      await told("mouse", 6, "touch");
      await rested();
      check((await cards()) === 0, "nor does a finger, or the mouse a browser makes of one");
      await page.waitForTimeout(400); // lint-ok: a second since the finger is the rule itself
      await told("mouse", 9);
      await page.waitForSelector(card);
      await page.keyboard.press("End");
      await page.waitForSelector(card, { state: "detached" });
      await page.fill("#av-input", "");
      await page.setViewportSize({ width: 1280, height: 600 });
      await page.mouse.move(1270, 590);
      await opens(bos2, bo);
      const top = () => page.$eval("#av-log", (l) => l.scrollTop);
      const from = await top();
      await page.mouse.wheel(0, -120);
      await page.waitForSelector(card, { state: "detached" });
      await rested();
      check((await top()) < from && (await cards()) === 0, "the wheel scrolls the thread under it, and closes it");
      await page.setViewportSize({ width: 1280, height: 800 });
      await page.mouse.move(1270, 790);

      // Everywhere a person is, by the one component; the press is the row's.
      const bosMessage = button(ann, bo.user.id).last();
      await bosMessage.scrollIntoViewIfNeeded();
      const row = page.locator(`.av-facts-people [data-hovers="${bo.user.id}"]`).first();
      await opens(row, bo);
      check((await page.evaluate((id) => document.querySelector("#av-person-card").getBoundingClientRect().left >= document.querySelector(`.av-facts-people [data-hovers="${id}"]`).closest("a").getBoundingClientRect().right, bo.user.id)), "on a small face in the thread list, beside the whole row");
      await away();

      // A thread goes to the top of the list by a new message alone: the face
      // that so comes under a mouse at rest opens nothing. (The first of the two
      // in the thread, where a thread of one has none.)
      const apartThread = (await papi(ann, "POST", `/papi/workspaces/${first.slug}/threads`, { text: "Only ann is in here" })).json.message.thread_id;
      const faceOf = (t) => page.locator(`a[href$="/t/${t}"] .av-facts-people [data-hovers]`).first();
      const rowTop = (t) => page.locator(`a[href$="/t/${t}"]`).first().evaluate((a) => a.getBoundingClientRect().top);
      await until("her new thread at the top", async () => (await page.locator(`a[href$="/t/${apartThread}"]`).count()) > 0 && (await rowTop(apartThread)) < (await rowTop(thread)));
      const [face2, lift] = [await faceOf(thread).boundingBox(), (await rowTop(thread)) - (await rowTop(apartThread))];
      const still = { x: face2.x + face2.width / 2, y: face2.y + face2.height / 2 - lift };
      const onFace = () => page.evaluate(({ x, y }) => !!document.elementFromPoint(x, y)?.closest("[data-hovers]"), still);
      await page.mouse.move(still.x, still.y, { steps: 3 });
      check(!(await onFace()), "a mouse at rest on a thread's row, on nobody");
      await talk(bo, "Up it goes");
      await until("a face under it", onFace);
      await rested();
      check((await cards()) === 0, "the list sorts itself, a face comes under it: no card");
      await page.mouse.move(still.x + 1, still.y + 1);
      await page.waitForSelector(card);
      check(true, "and once the mouse moves, there is");
      await away();
      // From one row over a face of the next, and at rest on its empty ground:
      // the card of the first goes, be the one passed another or the same.
      for (const [what, first1] of [["another", bo], ["the same one", ann]]) {
        await opens(page.locator(`a[href$="/t/${thread}"] .av-facts-people [data-hovers="${first1.user.id}"]`).first(), first1);
        const passed = await page.locator(`a[href$="/t/${apartThread}"] .av-facts-people [data-hovers]`).first().boundingBox();
        await page.mouse.move(passed.x + passed.width / 2, passed.y + passed.height / 2);
        // lint-ok: a face only passed over, for less than it takes to swap, is what is tried.
        await page.waitForTimeout(60);
        await page.mouse.move(passed.x - 60, passed.y + passed.height / 2);
        await page.waitForSelector(card, { state: "detached", timeout: 3000 }).catch(() => { throw new Error(`FAILED: the card stays, the mouse at rest in the next row, ${what} passed on the way`); });
      }
      check(true, "over a face of the next row and at rest beside it: the first card goes");
      const own = page.locator(`.av-tag[data-hovers="${ann.user.id}"]`).first();
      await opens(own, ann);
      check((await page.innerText(clock)).endsWith("local time"), "on an @name in a message, her own: no difference told");
      await away();
      await page.fill("#av-input", "");
      await page.locator("#av-input").pressSequentially("@");
      await opens(page.locator(`.av-mention .av-av[data-hovers="${bo.user.id}"]`), bo);
      check((await page.evaluate(() => document.activeElement.id)) === "av-input" && (await page.locator(".av-mention").count()) > 0, "in the @ picker, which stays open with the focus");
      await away();
      await opens(page.locator(`.av-mention-name[data-hovers="${bo.user.id}"]`), bo);
      await page.locator(`.av-mention .av-av[data-hovers="${bo.user.id}"]`).click();
      await page.waitForSelector(card, { state: "detached" });
      check((await page.inputValue("#av-input")) === `@${bo.user.username} `, "and a press there picks him, as it did");
      await page.fill("#av-input", "");
      await page.click("#av-bell");
      await opens(page.locator(`.av-bell-item [data-hovers="${bo.user.id}"]`).first(), bo);
      await away();
      await opens(page.locator(`.av-bell-line [data-hovers="${bo.user.id}"]`).first(), bo);
      check((await page.locator("#av-bell-panel").count()) === 1, "in the bell, on his picture and on his name");
      await page.locator("#av-person-team").click();
      await page.waitForSelector("#av-member-page");
      check(page.url().endsWith(`/team/${bo.user.id}`) && (await cards()) === 0, "See in Team is pressed under the mouse too");
      await opens(page.locator(`.av-member-row .av-av[data-hovers="${bo.user.id}"]`), bo);
      // Slowly along the row to it, as a hand does; and on its name too.
      const along = await page.evaluate((id) => { const r = document.querySelector(`.av-member-row [data-hovers="${id}"]`).closest("a").getBoundingClientRect(); return { from: r.left + 60, to: r.right - 4, y: r.bottom - 8 }; }, bo.user.id);
      for (let i = 0; i <= 10; i += 1) {
        await page.mouse.move(along.from + ((along.to - along.from) * i) / 10, along.y);
        // lint-ok: the slowness of the hand is what is tried.
        await page.waitForTimeout(80);
        if ((await cards()) !== 1) throw new Error(`FAILED: the card was lost ${i} tenths along the row`);
      }
      await onto(page.locator("#av-person-team"));
      await rested();
      check((await cards()) === 1, "slowly along their row, the card stays until the mouse is in it");
      await away();
      await opens(page.locator(`.av-member-row .av-doc-row-title [data-hovers="${bo.user.id}"]`), bo);
      const opened = await around(page);
      await onto(page.locator(`.av-member-row .av-av[data-hovers="${bo.user.id}"]`));
      await rested();
      check(same(await around(page), opened), "on his name as on his picture, and from one to the other it stays where it is");
      await away();
      await onto(page.locator("#av-member-page .is-96"));
      await rested();
      check((await cards()) === 0, "not on the large photo of his own page");
      await onto(page.locator("#account-button .av-av"));
      await rested();
      check((await cards()) === 0 && (await page.locator("#account-button [data-hovers]").count()) === 0, "nor on one's own in the bar");
      await page.click("#account-button");
      await page.waitForSelector("#account-menu");
      await page.keyboard.press("Escape");
      await page.goto(`${base}/w/${first.slug}/docs/${wrote.json.doc.slug}/history`);
      const writer = page.locator(`.av-writer[data-hovers="${bo.user.id}"]`).first();
      await opens(writer.locator(".av-writer-name"), bo);
      const line = await writer.boundingBox();
      check((await around(page)).left >= line.x + line.width, "in a doc's history, by his name or his picture, clear of both");
      await page.goto(`${base}/w/${first.slug}/t/${thread}`);
      await page.waitForSelector(`[data-msg-id='${last}']`);

      // A finger on the same wide screen: its tap pins at a head, and opens
      // nothing anywhere else, nor do the mouse events made up after it.
      const touchCtx = await browser.newContext({ viewport: { width: 1280, height: 800 }, hasTouch: true, colorScheme: "dark", storageState: await ann.ctx.storageState() });
      const touch = await touchCtx.newPage();
      await touch.goto(`${base}/w/${first.slug}/t/${thread}`);
      await touch.locator(`.av-tag[data-hovers="${ann.user.id}"]`).first().tap();
      // lint-ok: that nothing opens can only be seen by waiting longer than it would take
      await touch.waitForTimeout(700);
      check((await touch.locator(card).count()) === 0, "a finger's tap on an @name opens no card");
      await touch.locator(`.av-person-btn:has([data-person="${bo.user.id}"])`).last().tap();
      await touch.waitForSelector(`${card}[role=dialog]`);
      check(true, "and on a head pins it, as it did");
      await touchCtx.close();
    }

    // On a phone, a sheet at its foot; on its side too.
    await button(bo, ann.user.id).last().tap();
    await bo.page.waitForSelector(card);
    await until("the photo on the sheet", async () => (await photoOf(bo.page, ann.user.id, 240))?.drawn);
    const atFoot = async () => { const b = await around(bo.page); return b.left === 0 && b.right === b.w && b.bottom === b.h && b.top > 0; };
    check((await atFoot()) && (await bo.page.innerText(card)).includes("OWNER"), "on a phone it is a sheet at the foot of the screen");
    await shoot(bo.page, "15-card-phone");

    // Ann takes the widest name there is: live on bo's page, cut at the head
    // of what she wrote before, clear of the role and the time, whole on the
    // card with her role after it.
    const named = (name) => papi(ann, "POST", "/papi/me/username", { username: name });
    const wideName = ("W".repeat(24) + id.toUpperCase()).slice(-24);
    if ((await named(wideName)).status !== 200) throw new Error("FAILED: ann takes another name");
    const heads = () =>
      bo.page.evaluate((id) => {
        const box = (e) => e.getBoundingClientRect();
        return [...document.querySelectorAll(`.av-group-head:has(.av-person-btn [data-person="${id}"])`)].map((head) => {
          const [name, role, time] = [".av-name", ".av-role", ".av-time"].map((s) => head.querySelector(s));
          return { name: name.textContent, apart: box(name).right <= box(role).left && box(role).right <= box(time).left && box(time).right <= innerWidth && box(role).height < 24 && box(time).height < 24 };
        });
      }, ann.user.id);
    const wholeName = () =>
      bo.page.$eval("#av-person-card", (card) => {
        const [name, role, b] = [card.querySelector(".av-person-name"), card.querySelector(".av-role"), card.getBoundingClientRect()];
        const lines = [...name.getClientRects()];
        const end = lines[lines.length - 1];
        const chip = role.getBoundingClientRect();
        const clipped = [name, name.parentElement].some((e) => getComputedStyle(e).overflow !== "visible");
        return !clipped && [...lines, chip].every((r) => r.left >= b.left && r.right <= b.right && r.top >= b.top && r.bottom <= b.bottom) && (chip.left >= end.right || chip.top >= end.bottom);
      });
    await until("her new name, live", async () => (await heads()).every((h) => h.name === wideName) && (await bo.page.innerText(card)).includes(wideName));
    for (const width of [390, 320]) {
      await bo.page.setViewportSize({ width, height: 700 });
      const all = await heads();
      check(all.length > 0 && all.every((h) => h.apart) && (await wholeName()) && (await fitsAcross(bo.page)), `a name of 24 wide letters at ${width}: clear of the role at the head, whole on the card`);
      await shoot(bo.page, `15-long-name-${width}`);
    }
    if ((await named(ann.user.username)).status !== 200) throw new Error("FAILED: ann takes her name back");
    await until("her own name again", async () => (await heads()).every((h) => h.name === ann.user.username));
    await bo.page.setViewportSize({ width: 320, height: 568 });
    check((await atFoot()) && (await fitsAcross(bo.page)), "320 wide too");
    await shoot(bo.page, "16-card-320");
    await bo.page.setViewportSize({ width: 844, height: 390 });
    check((await atFoot()) && (await fitsAcross(bo.page)), "and on its side");
    await shoot(bo.page, "17-card-844x390");
    await bo.page.setViewportSize({ width: 390, height: 844 });

    // ---- Removed: asked once, then the initial, live.
    await openMenu(ann.page);
    await ann.page.click("#account-photo-remove");
    await ann.page.waitForSelector("#photo-dialog");
    check((await ann.page.textContent("#photo-dialog .ph-note")) === "Your initial shows instead, in every workspace.", "Remove photo asks first");
    await shoot(ann.page, "19-remove");
    await ann.page.click("#photo-no");
    await ann.page.waitForSelector("#photo-dialog", { state: "detached" });
    check((await ann.page.locator("#account-button img").count()) === 1, "kept, it stays");
    await openMenu(ann.page);
    await ann.page.click("#account-photo-remove");
    await ann.page.click("#photo-yes");
    await ann.page.waitForSelector("#photo-dialog", { state: "detached" });
    await shows(bo.page, ann.user.id, null, 240);
    check(true, "on an open card too");
    await bo.page.touchscreen.tap(195, 120);
    await bo.page.waitForSelector(card, { state: "detached" });
    await shows(bo.page, ann.user.id, null);
    await shows(boElsewhere, ann.user.id, null, 96);
    check((await ann.page.locator("#account-button img").count()) === 0, "removed: the initial on her button, and live wherever bo sees her");

    // ---- A stranger, and someone who left.
    const again = await framing(ann.page, file("c.jpg", "image/jpeg", wide)).then(() => save(ann.page));
    await shows(bo.page, ann.user.id, again);

    // ---- One photo never stands by another's name: bo's is held.
    await shows(boElsewhere, ann.user.id, again, 96);
    let letBos;
    const held2 = new Promise((done) => (letBos = done));
    await boElsewhere.route(`**/people/${bo.user.id}/photo/*`, async (route) => (await held2, route.continue()));
    await boElsewhere.reload({ waitUntil: "domcontentloaded" });
    await shows(boElsewhere, ann.user.id, again, 96);
    const large = boElsewhere.locator("#av-member-page .av-av.is-96");
    const hers = await large.screenshot();
    await boElsewhere.click(`#av-team a[href$="/team/${bo.user.id}"]`);
    await boElsewhere.waitForSelector(`#av-member-page .av-av.is-96[data-person="${bo.user.id}"]`);
    check(!(await large.screenshot()).equals(hers) && !(await photoOf(boElsewhere, bo.user.id, 96)).drawn, "from ann's page to bo's, his photo still on its way: hers is not shown for his");
    letBos();
    await shows(boElsewhere, bo.user.id, bos, 96);
    check(true, "and his comes");
    const door = `/papi/workspaces/${first.slug}/people/${bo.user.id}/photo/${bos}`;
    check((await ann.page.request.get(base + door)).status() === 200, "a member reads another's photo");
    const eve = await contextFor(browser, 1280, 800);
    const signedOut = (await eve.page.request.get(base + door)).status();
    await signIn(eve, `eve-${id}`);
    check(signedOut === 404 && (await eve.page.request.get(base + door)).status() === 404, "a stranger, signed in or out, is told nothing is there");

    // ---- Who is here, live: eve joins with a photo and writes; bo leaves.
    const eves = await eve.page.request.fetch(`${base}/papi/me/photo`, { method: "POST", headers: { "x-csrf-token": eve.csrf, "content-type": "image/jpeg" }, data: photo.bytes });
    const evesPhoto = (await eves.json()).photo;
    const annTeam = await ann.ctx.newPage();
    await annTeam.goto(`${base}/w/${first.slug}/team`);
    await shows(annTeam, bo.user.id, bos, 32);
    const asked = await papi(ann, "POST", `/papi/workspaces/${first.slug}/invites`, {});
    check((await papi(eve, "POST", `/papi/invites/${asked.json.token}/accept`, {})).status === 200, "eve joins");
    await papi(eve, "POST", `/papi/workspaces/${first.slug}/threads/${thread}/messages`, { text: "Hello." });
    await shows(ann.page, eve.user.id, evesPhoto);
    await shows(annTeam, eve.user.id, evesPhoto, 32);
    check(true, "her photo is beside what she writes, and on Team, on pages open since before");
    await papi(bo, "POST", `/papi/workspaces/${first.slug}/threads/${thread}/messages`, { text: "Bye then." });
    await shows(ann.page, bo.user.id, bos);
    check((await papi(bo, "POST", `/papi/workspaces/${first.slug}/leave`, {})).status === 200, "bo leaves the first workspace");
    await shows(ann.page, bo.user.id, null);
    check((await ann.page.locator(`img[src$="/${bos}"]`).count()) === 0, "on ann's page, live, his message has his initial, and nothing his photo");
    await until("bo off Team", async () => (await annTeam.locator(`[data-person="${bo.user.id}"]`).count()) === 0);
    await until("bo home", () => bo.page.locator("#home-notice").count());
    check((await bo.page.textContent("#home-notice")) === "You're no longer a member of that workspace.", "he is off Team too, and his own page goes home with one line");
    check((await ann.page.request.get(base + door)).status() === 404, "and his photo is read through it no more");
    await button(ann, bo.user.id).last().click();
    await until("that he left, on his card", async () => (await ann.page.locator(card).allInnerTexts()).join("").includes("No longer in this workspace"));
    check((await ann.page.locator("#av-person-team").count()) === 0 && (await photoOf(ann.page, bo.user.id, 240)).version === null, "his card says he is no longer here, with his initial");
    await shoot(ann.page, "18-card-left");

    for (const who of [ann, bo, eve]) check(same(who.errors, []), "no script error");
  } finally {
    await browser.close();
  }
}

main().catch((e) => {
  console.error(e.stack || e.message);
  process.exit(1);
});
