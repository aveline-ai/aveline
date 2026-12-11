// Tips: the app's one tooltip. Any element with data-tip="sentence" is one,
// and nothing else needs wiring (data-tip-term adds the word in bold before
// the sentence).
//
// Where: on the element itself, above it with its arrow on it, below when
// there is no room above, shifted to stay 8px inside the viewport at every
// width; its width is capped to the viewport (03-shell.css .av-tip), so a
// long sentence wraps. One at a time, fixed to the viewport and out of the
// flow, so nothing on the page moves. Its words are read again on every
// placing, so a live sentence (a clock held for N s) stays current.
//
// When: a mouse resting on it (on a screen that hovers, and not within a
// second of a finger: a touch screen's own mouse events are no hover) or
// keyboard focus opens it while there; a
// click with a mouse, or a finger's tap, pins it; a tap elsewhere, Escape,
// or the element leaving the page (or hiding) closes it. A finger's tap is
// read from pointer events (down and up within a few pixels, on the same
// element), not from `click`: iOS sends no click to an element with no
// handler of its own, and a touch that starts a scroll is no tap. A press
// on a control (a button or a link, or a tip inside one) is the control's:
// it closes any tip and pins none, so a control's tip is a desktop's hover
// and focus. A disabled control has no press, so a tap on it pins its tip:
// why it is off.
import { computePosition, autoUpdate, offset, flip, shift, arrow } from "@floating-ui/dom";

const PAD = 8;
const SLOP = 8;
const CONTROL = "button, a[href], [role=button]";
const TIPPED = "[data-tip]:not([data-tip=''])";

let tip = null;
let arrowEl = null;
let textEl = null;
let anchor = null;
let described = null; // the anchor's own aria-describedby, put back on close
let stopUpdate = null;
let pinned = false;
let watch = null;
let press = null; // a finger down: where, and on which tip
let tapped = 0; // when a finger last lifted: its click, if one follows, is read already

function build() {
  tip = document.createElement("div");
  tip.className = "av-tip";
  tip.id = "av-tip";
  tip.setAttribute("role", "tooltip");
  textEl = document.createElement("div");
  arrowEl = document.createElement("div");
  arrowEl.className = "av-tip-arrow";
  tip.append(textEl, arrowEl);
  document.body.append(tip);
}

function fill() {
  const term = anchor.getAttribute("data-tip-term");
  const words = anchor.getAttribute("data-tip") || "";
  const said = `${term}\n${words}`;
  if (textEl.dataset.said === said) return;
  textEl.dataset.said = said;
  textEl.replaceChildren();
  if (term) {
    const b = document.createElement("b");
    b.textContent = term;
    textEl.append(b, " ");
  }
  textEl.append(words);
}

// Where a tip points: the element's `[data-tip-spot]` child, or the element.
const spotOf = (el) => el.querySelector("[data-tip-spot]") || el;

// Gone, hidden or with nothing left to say: no tip.
function lost(el) {
  if (!el.isConnected || !el.getAttribute("data-tip")) return true;
  const r = el.getBoundingClientRect();
  if (r.width === 0 && r.height === 0) return true;
  return getComputedStyle(el).visibility === "hidden";
}

function place() {
  if (!anchor || !tip) return;
  if (lost(anchor)) {
    close();
    return;
  }
  fill();
  // The tip points at the element's spot where it names one
  // (`data-tip-spot`), on the side it asks for
  // (`data-tip-place="bottom"`), else above the element itself.
  computePosition(spotOf(anchor), tip, {
    placement: anchor.getAttribute("data-tip-place") === "bottom" ? "bottom" : "top",
    strategy: "fixed",
    middleware: [offset(8), flip({ padding: PAD }), shift({ padding: PAD }), arrow({ element: arrowEl, padding: 8 })],
  }).then(({ x, y, placement, middlewareData }) => {
    Object.assign(tip.style, { left: `${x}px`, top: `${y}px` });
    tip.dataset.side = placement.split("-")[0];
    const { x: ax } = middlewareData.arrow || {};
    arrowEl.style.left = ax != null ? `${ax}px` : "";
  });
}

function open(el, isPinned) {
  if (!tip) build();
  if (anchor && anchor !== el) close();
  if (anchor !== el) {
    anchor = el;
    described = el.getAttribute("aria-describedby");
    el.setAttribute("aria-describedby", described ? `${described} av-tip` : "av-tip");
  }
  pinned = isPinned;
  fill();
  tip.classList.add("is-open");
  if (stopUpdate) stopUpdate();
  stopUpdate = autoUpdate(spotOf(el), tip, place);
  // Closed when its element leaves the page or changes its words, whatever
  // did it (a swap that moves nothing autoUpdate sees).
  if (watch) watch.disconnect();
  watch = new MutationObserver((records) => {
    if (records.some((r) => !tip.contains(r.target))) place();
  });
  watch.observe(document.body, { childList: true, subtree: true });
  watch.observe(el, { attributes: true, attributeFilter: ["data-tip", "data-tip-term", "hidden", "class", "style"] });
}

function close() {
  if (stopUpdate) stopUpdate();
  stopUpdate = null;
  if (watch) watch.disconnect();
  watch = null;
  if (anchor) {
    if (described) anchor.setAttribute("aria-describedby", described);
    else anchor.removeAttribute("aria-describedby");
  }
  anchor = null;
  described = null;
  pinned = false;
  if (tip) tip.classList.remove("is-open");
}

// The element whose tip an event is about: the nearest with words to say.
const target = (e) => (e.target instanceof Element ? e.target.closest(TIPPED) : null);
const controlOf = (e) => (e.target instanceof Element ? e.target.closest(CONTROL) : null);
// A press that is the control's own: an enabled control, not aria-disabled.
const owns = (control) => control && !control.matches(":disabled, [aria-disabled=true]");

// A press, by a mouse's click or a finger's tap: pin, unpin or close.
function pressed(e) {
  const el = target(e);
  if (owns(controlOf(e))) {
    close();
    return;
  }
  if (el) {
    if (anchor === el && pinned) close();
    else open(el, true);
  } else if (anchor) {
    close();
  }
}

// A hover is a mouse's on a screen that hovers. A touch screen's own mouse
// events (a phone's, or a touch laptop's just after a finger) are no hover:
// after a press on the bar's moon the sun takes its slot under the finger,
// and its "Light mode" must not open and stay.
const HOVERLESS = window.matchMedia ? window.matchMedia("(hover: none)") : null;
let touched = 0; // when a finger last went down or up
const hovers = () => !(HOVERLESS && HOVERLESS.matches) && Date.now() - touched > 1000;

document.addEventListener("pointerover", (e) => {
  if (e.pointerType !== "mouse" || !hovers()) return;
  const el = target(e);
  if (el && el !== anchor) open(el, false);
});

document.addEventListener("pointerout", (e) => {
  if (e.pointerType !== "mouse" || pinned) return;
  const el = target(e);
  if (el && el === anchor && !el.contains(e.relatedTarget)) close();
});

document.addEventListener("focusin", (e) => {
  const el = target(e);
  if (el && el.matches(":focus-visible")) open(el, false);
});

document.addEventListener("focusout", (e) => {
  if (pinned) return;
  const el = target(e);
  if (el && el === anchor) close();
});

// A finger: down records where; up within SLOP of it, on the same element,
// is a tap. A scroll, a drag or a long slide is none.
document.addEventListener(
  "pointerdown",
  (e) => {
    if (e.pointerType !== "mouse") touched = Date.now();
    press = e.pointerType === "mouse" ? null : { x: e.clientX, y: e.clientY, id: e.pointerId, el: target(e), control: controlOf(e) };
  },
  true
);

document.addEventListener("pointercancel", () => {
  press = null;
});

document.addEventListener(
  "pointerup",
  (e) => {
    const p = press;
    press = null;
    if (e.pointerType !== "mouse") touched = Date.now();
    if (!p || e.pointerType === "mouse" || p.id !== e.pointerId) return;
    tapped = Date.now();
    if (Math.hypot(e.clientX - p.x, e.clientY - p.y) > SLOP) return;
    if (target(e) !== p.el || controlOf(e) !== p.control) return;
    pressed(e);
  },
  true
);

// A mouse's click (a finger's press is read above, so its click is not).
document.addEventListener("click", (e) => {
  if (Date.now() - tapped < 800) return;
  pressed(e);
});

document.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && anchor) close();
});

// A page change (the SPA swaps the content) takes the element away: close.
window.addEventListener("popstate", close);

// A tip the page opens itself, for a moment: the element wearing
// data-tip-open="true", pinned while the attribute is there and closed
// when it goes. One at a time; a press elsewhere still closes it.
let opened = null;
function tipOpened() {
  const el = document.querySelector('[data-tip-open="true"]');
  if (el === opened) return;
  if (opened && anchor === opened) close();
  opened = el;
  if (el && !lost(el)) open(el, true);
}
new MutationObserver(tipOpened).observe(document.documentElement, {
  subtree: true,
  childList: true,
  attributes: true,
  attributeFilter: ["data-tip-open"],
});
