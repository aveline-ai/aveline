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

module.exports = { BASE, launch, serverUp };
