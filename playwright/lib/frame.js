/**
 * A workspace's skeleton at 1280 wide, held in every section (the owner:
 * "the horizontal line that goes across the screen is always aligned
 * correctly in all our pages"; the bar's sections "all the same"):
 *
 *   const { frameHolds } = require('../lib/frame');
 *   await frameHolds(page, check, "Docs, a doc open");
 *
 * 1. **One line under the heads.** The bottom edge of the rail's head
 *    (`.av-list .av-col-head`) and of the content's head are at the same y,
 *    to the pixel. The content's head is its `.av-head`, or, where a
 *    content has none (nothing picked, Team's history, Skills with no
 *    skill picked), the blank head the
 *    frame draws in its place (the pane's `::before`). A place with no
 *    rail (the settings, a board) has no line to meet: `whole: true` skips
 *    this half.
 * 2. **One even row in the bar** (`rowHolds`, which a walk at another
 *    wide width may call by itself). The seven sections are drawn in one
 *    row (one top, one height), Chat, Releases, Docs, Queries, Team, Skills,
 *    Search in that order, with the same GAP (4) px between each; each says its
 *    word and nothing else (the owner: "I dont want any numbers in the top
 *    bar": no unread count, no version) and is exactly as wide as that
 *    word plus TAB_PAD (12) px each side, within 1px; the row ends before
 *    the bell, and before where the bell would be with the longest
 *    account name (the account's button is cut at ACCOUNT_MAX), so the
 *    row fits whatever the workspace and the reader are called. The first
 *    starts ROW_PAD (8) px right of the rail's right edge (of where it
 *    is, RAIL_W, in a place with no rail). The top bar is drawn from
 *    1024px only (decision 17: under it the slim bar and the drawer, at
 *    every width), so there is no More and no rule for what fits: a
 *    seventh section would fail the check above at 1024 and need one.
 *
 * `check(ok, what)` is the smoke's own. The page must be 1280 wide (the
 * caller's to see to: the helper throws otherwise, so a walk at another
 * width cannot pass it by skipping). Boxes are read once drawn and still
 * (./browser's stableBox): no fixed sleep.
 */
const { stableBox } = require("./browser");

const RAIL_W = 340;
const ROW_PAD = 8;
const GAP = 4;
const TAB_PAD = 12;
// The bar's right end, for the room the row has: the bar's padding, the
// account's button at its widest (03-shell: max-width), the bar's gap.
const BAR_PAD = 12;
const ACCOUNT_MAX = 120;
const END_GAP = 8;
const SECTIONS = ["inbox", "releases", "docs", "queries", "team", "skills", "search"];
const WORDS = ["Chat", "Releases", "Docs", "Queries", "Team", "Skills", "Search"];

const bottom = (b) => Math.round(b.y + b.height);

// The content's head's bottom edge: its `.av-head`, or the blank head the
// frame draws where the content has none.
async function contentHeadBottom(page) {
  await stableBox(page, "#workspace > .av-pane");
  if (await page.locator("#workspace > .av-pane > .av-head").count()) {
    return { bottom: bottom(await stableBox(page, "#workspace > .av-pane > .av-head")), blank: false };
  }
  const drawn = await page.evaluate(() => {
    const pane = document.querySelector("#workspace > .av-pane");
    const before = getComputedStyle(pane, "::before");
    if (before.content === "none" || before.display === "none") return null;
    return pane.getBoundingClientRect().top + parseFloat(before.height);
  });
  return { bottom: drawn === null ? null : Math.round(drawn), blank: true };
}

async function frameHolds(page, check, where, opts = {}) {
  const size = page.viewportSize();
  if (!size || size.width !== 1280) throw new Error(`FAILED: frameHolds measures at 1280 wide, not ${size && size.width} (${where})`);

  let railRight = RAIL_W;
  if (!opts.whole) {
    const rail = await stableBox(page, "#workspace > .av-list");
    railRight = Math.round(rail.x + rail.width);
    const railHead = bottom(await stableBox(page, "#workspace > .av-list .av-col-head"));
    const content = await contentHeadBottom(page);
    check(
      content.bottom === railHead,
      `${where}: the rail's head and the content's${content.blank ? " (blank)" : ""} head end on one line (y ${railHead} and ${content.bottom})`,
    );
  }

  const tabs = await rowHolds(page, check, where);
  const start = Math.round((tabs[0].x - railRight) * 100) / 100;
  check(start === ROW_PAD, `${where}: the row starts ${ROW_PAD}px right of the split line (${start}px, the line at ${railRight})`);
}

// The bar's row by itself, at any width that draws the top bar (from
// 1024): one row, all seven sections, equal gaps, each tab its word alone
// and as wide as the word plus the same padding, ending before the bell
// and before where the bell is when the account's name is the longest
// drawn. Returns the tabs' boxes.
async function rowHolds(page, check, where) {
  const keys = SECTIONS;
  const words = WORDS;
  const row = `${keys.length} sections`;
  const tabs = [];
  for (const key of keys) tabs.push(await stableBox(page, `.av-tabsbar #nav-${key}.av-top-tab`));
  check((await page.locator(".av-tabsbar .av-top-tab").count()) === keys.length, `${where}: the bar's row is the ${row}, nothing else`);
  const first = tabs[0];
  check(
    tabs.every((t) => t.y === first.y && t.height === first.height),
    `${where}: the ${row} are in one row (tops ${tabs.map((t) => t.y).join(", ")})`,
  );
  const said = [];
  const pads = [];
  for (let i = 0; i < keys.length; i++) {
    said.push(await page.locator(`.av-tabsbar #nav-${keys[i]}.av-top-tab`).innerText());
    const label = await stableBox(page, `.av-tabsbar #nav-${keys[i]}.av-top-tab > .av-top-label`);
    pads.push([label.x - tabs[i].x, tabs[i].x + tabs[i].width - (label.x + label.width)]);
  }
  check(said.join("|") === words.join("|"), `${where}: each says its word and nothing else, no count and no version (${said.join(", ")})`);
  check(
    pads.every(([l, r]) => Math.abs(l - TAB_PAD) <= 0.5 && Math.abs(r - TAB_PAD) <= 0.5),
    `${where}: each is as wide as its word plus ${TAB_PAD}px each side (${pads.map(([l, r]) => `${Math.round(l * 10) / 10}/${Math.round(r * 10) / 10}`).join(", ")})`,
  );
  const gaps = tabs.slice(1).map((t, i) => Math.round((t.x - (tabs[i].x + tabs[i].width)) * 100) / 100);
  check(
    gaps.every((g) => g === GAP),
    `${where}: the same ${GAP}px between each (${gaps.join(", ")})`,
  );
  const last = tabs[tabs.length - 1];
  const bell = await stableBox(page, ".av-topbar .av-bell");
  check(last.x + last.width < bell.x, `${where}: the row ends before the bell (${Math.round(last.x + last.width)} < ${Math.round(bell.x)})`);
  const width = page.viewportSize().width;
  const room = width - BAR_PAD - ACCOUNT_MAX - END_GAP - bell.width - 2 * END_GAP;
  check(
    last.x + last.width <= room,
    `${where}: the row fits with the longest account name too (ends at ${Math.round(last.x + last.width)}, room to ${Math.round(room)})`,
  );
  check(
    await page.evaluate(() => { const b = document.querySelector(".av-topbar"); return b.scrollWidth <= b.clientWidth; }),
    `${where}: the bar holds its row without overflowing`,
  );
  return tabs;
}

module.exports = { frameHolds, rowHolds, RAIL_W, ROW_PAD, GAP, TAB_PAD };
