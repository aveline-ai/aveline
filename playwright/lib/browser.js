/**
 * What every smoke starts with: the guard (./guard: never the owner's
 * server or database), where the server is, a wait for it, and Chromium.
 *
 *   const { BASE, launch, serverUp } = require('../lib/browser');
 *   await serverUp();
 *   const browser = await launch();
 *
 * PW_CHROMIUM names a Chromium binary when Playwright's own download is not
 * available.
 */
require('./guard');
const { chromium } = require('playwright');

const BASE = `http://localhost:${process.env.PORT}`;

/**
 * Chromium, watched: every page of every context reports Content Security
 * Policy violations (the console's "Content Security Policy" errors), and
 * browser.close() throws when there were any, so a smoke that ends
 * through it fails on a violation.
 */
const violations = [];

function watch(page) {
  page.on("console", (msg) => {
    if (msg.type() === "error" && /Content Security Policy/i.test(msg.text())) {
      violations.push(`${page.url()}: ${msg.text()}`);
    }
  });
}

async function launch(opts = {}) {
  const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, ...opts });
  const newContext = browser.newContext.bind(browser);
  browser.newContext = async (...args) => {
    const ctx = await newContext(...args);
    ctx.on("page", watch);
    return ctx;
  };
  const newPage = browser.newPage.bind(browser);
  browser.newPage = async (...args) => {
    const page = await newPage(...args);
    watch(page);
    return page;
  };
  const close = browser.close.bind(browser);
  browser.close = async () => {
    await close();
    if (violations.length) throw new Error(`Content Security Policy violations:\n${violations.join("\n")}`);
  };
  return browser;
}

/**
 * Resolves once the server answers its home page with a 200; throws after
 * `seconds` (60) without one. Polls: it waits for the condition, not a time.
 */
async function serverUp(seconds = 60) {
  const until = Date.now() + seconds * 1000;
  let last = 'no answer';
  while (Date.now() < until) {
    try {
      const res = await fetch(`${BASE}/`);
      if (res.status === 200) return;
      last = `status ${res.status}`;
    } catch (e) {
      last = e.cause ? e.cause.code || e.message : e.message;
    }
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`the server at ${BASE} did not answer within ${seconds}s (${last})`);
}

/**
 * The box of `selector`'s first match once it is on the page, drawn (not
 * zero-sized, not hidden) and has held still for three animation frames:
 * {x, y, width, height}. A measurement taken any sooner (right after a
 * resize, a navigation or a click) can catch the element missing or
 * half-laid-out. It waits on that condition, never a fixed time, and
 * throws after `timeout` ms.
 */
async function stableBox(page, selector, timeout = 10000) {
  const token = `${Date.now()}-${Math.random()}`;
  const handle = await page.waitForFunction(
    ([sel, tok]) => {
      const seen = (window.__stableBoxes = window.__stableBoxes || {});
      const el = document.querySelector(sel);
      const r = el && el.isConnected ? el.getBoundingClientRect() : null;
      if (!r || (r.width === 0 && r.height === 0) || getComputedStyle(el).visibility === "hidden") {
        delete seen[tok];
        return false;
      }
      const key = [r.x, r.y, r.width, r.height].join(",");
      const was = seen[tok];
      seen[tok] = { key, still: was && was.key === key ? was.still + 1 : 0 };
      if (seen[tok].still < 3) return false;
      delete seen[tok];
      return { x: r.x, y: r.y, width: r.width, height: r.height };
    },
    [selector, token],
    { polling: "raf", timeout },
  );
  return handle.jsonValue();
}

/**
 * `selector`'s numeric property `prop` (`scrollHeight`, say), once it has
 * held for three animation frames. Throws after `timeout` ms.
 */
async function stableProp(page, selector, prop, timeout = 10000) {
  const token = `${Date.now()}-${Math.random()}`;
  const handle = await page.waitForFunction(
    ([sel, name, tok]) => {
      const seen = (window.__stableProps = window.__stableProps || {});
      const el = document.querySelector(sel);
      if (!el) {
        delete seen[tok];
        return false;
      }
      const v = el[name];
      const was = seen[tok];
      seen[tok] = { v, still: was && was.v === v ? was.still + 1 : 0 };
      if (seen[tok].still < 3) return false;
      delete seen[tok];
      return { v };
    },
    [selector, prop, token],
    { polling: "raf", timeout },
  );
  return (await handle.jsonValue()).v;
}

// A text field as a phone needs it (docs/client.md, "Text fields"), read
// with the caret in it and a keyboard's room taken (the visual viewport
// made `visible` px high, as a real keyboard cannot be emulated): its type
// is 16px or more (no zoom on focus in iOS), what a finger meets is 44px
// high or more, it has a name, and the line the caret is on (the end of
// its words) is wholly above the keyboard with nothing lying over it.
// The page must be a finger's (`hasTouch`): the keyboard's rules are
// for those only. Returns what is wrong, in
// words: nothing for a field that is right. The keyboard is taken away
// again before it returns.
async function fieldOk(page, selector, { visible = 330 } = {}) {
  await page.focus(selector);
  await page.evaluate((h) => {
    const vv = window.visualViewport;
    Object.defineProperty(vv, "height", { configurable: true, get: () => h });
    vv.dispatchEvent(new Event("resize"));
  }, visible);
  await page.waitForFunction(() => document.documentElement.hasAttribute("data-keyboard"));
  const wrong = await page.evaluate(
    async ([sel, v]) => {
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
      const el = document.querySelector(sel);
      const cs = getComputedStyle(el);
      const out = [];
      if (parseFloat(cs.fontSize) < 16) out.push(`type ${cs.fontSize}, under 16px`);
      const label = el.closest("label");
      const target = Math.max(el.getBoundingClientRect().height, label ? label.getBoundingClientRect().height : 0);
      if (target < 44) out.push(`touch target ${Math.round(target)}px high, under 44`);
      const named = el.getAttribute("aria-label") || (el.getAttribute("aria-labelledby") || "").split(/\s+/).map((i) => document.getElementById(i)?.innerText || "").join("") || [...(el.labels || [])].map((l) => l.innerText).join("");
      if (!named.trim()) out.push("no name (a label or an aria-label)");
      // The caret at the end of the words, where typing goes on.
      try { el.setSelectionRange(el.value.length, el.value.length); } catch (_) {}
      if (el.tagName === "TEXTAREA") el.scrollTop = el.scrollHeight;
      await new Promise((r) => requestAnimationFrame(r));
      const r = el.getBoundingClientRect();
      const line = parseFloat(cs.lineHeight) || parseFloat(cs.fontSize) * 1.2;
      const pad = (side) => parseFloat(cs.getPropertyValue(`padding-${side}`)) + parseFloat(cs.getPropertyValue(`border-${side}-width`));
      const bottom = el.tagName === "TEXTAREA" ? Math.min(r.bottom - pad("bottom"), r.top + el.scrollHeight - el.scrollTop - pad("bottom") + pad("top") - parseFloat(cs.getPropertyValue("padding-top"))) : r.top + r.height / 2 + line / 2;
      const top = bottom - line;
      if (top < -0.5 || bottom > v + 0.5) out.push(`the caret's line (${Math.round(top)} to ${Math.round(bottom)}) is not wholly in the ${v}px over the keyboard`);
      // And it is what is really there: nothing lies over the line (a
      // head, a bar, another layer), at either of its ends.
      else
        for (const x of [r.left + 12, r.right - 12]) {
          const over = document.elementFromPoint(x, (top + bottom) / 2);
          if (over !== el && !(over && (el.contains(over) || over.contains(el)))) out.push(`the caret's line is under ${over ? over.tagName.toLowerCase() + (over.id ? "#" + over.id : "." + String(over.className).split(" ")[0]) : "nothing"} at ${Math.round(x)},${Math.round((top + bottom) / 2)}`);
        }
      return out;
    },
    [selector, visible],
  );
  await page.evaluate(() => {
    const vv = window.visualViewport;
    Object.defineProperty(vv, "height", { configurable: true, get: () => window.innerHeight });
    vv.dispatchEvent(new Event("resize"));
  });
  await page.waitForFunction(() => !document.documentElement.hasAttribute("data-keyboard"));
  return wrong;
}

module.exports = { BASE, launch, serverUp, stableBox, stableProp, fieldOk };
