// <av-zoom data-w data-h>: one image in the Workspace's viewer
// (`Workspace.Viewer`; docs/client.md). Elm owns which image
// is open and keys this element by the image's id, so every image starts
// fitted; this owns how it is looked at:
//
//   - fitted to the stage, never enlarged past its own pixels;
//   - a double press (mouse or touch) toggles fit and 100% (the image's own
//     pixels), or fit and 2x for an image already smaller than the stage,
//     about the point pressed;
//   - a pinch zooms about the fingers; ctrl or cmd and the wheel (a
//     trackpad's pinch arrives so) zooms about the pointer; zoomed, a drag
//     or the plain wheel pans, never past the image's edges;
//   - fitted, a horizontal swipe (or a mouse drag) past 50px says
//     `viewerswipe` with detail 1 (next) or -1 (previous): Elm moves on;
//   - a press that moved, or that zoomed, never reaches the ground's click
//     (which closes the viewer).
//
// While one is on the page the root carries `av-viewer-open` (the page
// behind does not scroll). The image's stored size (`data-w`, `data-h`)
// lays it out before a byte has loaded, so nothing jumps.
//
// Elm also decides the image's mode (`Viewer.sizing`, from the stage's
// size this element says: `viewerstage`, detail {w, h}) and writes it as
// `data-mode`. "fit" is everything above. "full" (a long screenshot) is
// the image at its full width (its own pixels or the stage's width, the
// lesser), in the flow of this element, which then scrolls down itself:
// the browser's own scroll (wheel, touch, the keys while it has the
// focus), so nothing here zooms or pans; a horizontal touch swipe still
// says `viewerswipe`. The image keeps clear of what floats over the
// stage's ends (a grid's up and down arrows and its map: `pads`), and a
// thin thumb at the right edge says how far down it is (`place`: the
// `--av-pos-*` properties, drawn by 05-workspace.css). Until the mode is
// written the image is not shown, so it is never seen changing mode.
const DOUBLE_MS = 320;
const DOUBLE_PX = 28;
const MOVE_PX = 6;
const SWIPE_PX = 50;
const MAX_SCALE = 8;

let openCount = 0;
// Where a grid's note is written as on a phone (the dock the note alone):
// a narrow screen, or a short one that is touched (a phone on its side).
// `SHORT`: the second, as 05-workspace.css has it.
const COMPACT = "(max-width: 699px), (max-height: 500px) and (pointer: coarse)";
const SHORT = "(max-height: 500px)";
// A scroll place held across a note (`hold`): how long after the note is
// left it is still written back (the keyboard goes, the stage grows), and
// how long after a touch a scroll is still the person's (a flick's glide).
const TOUCHES = ["touchstart", "touchmove", "touchend", "touchcancel"];
const HELD_MS = 1500;
const GLIDE_MS = 3000;
const calm = () => matchMedia("(prefers-reduced-motion: reduce)").matches;

// Outside a browser (a test importing this file under Node) there is no
// HTMLElement and nothing is defined.
const Element_ = typeof HTMLElement === "undefined" ? class {} : HTMLElement;

class WorkspaceZoom extends Element_ {
  static get observedAttributes() {
    return ["data-mode"];
  }

  // A mode written or changed: from the top, fitted.
  attributeChangedCallback() {
    if (!this.pointers) return;
    this.want = null;
    this.scrollTop = 0;
    this.s = this.fitS;
    this.dx = 0;
    this.layout();
  }

  get full() {
    return this.dataset.mode === "full";
  }

  connectedCallback() {
    openCount += 1;
    document.documentElement.classList.add("av-viewer-open");
    this.w = Math.max(1, Number(this.dataset.w) || 1);
    this.h = Math.max(1, Number(this.dataset.h) || 1);
    this.s = 1;
    this.x = 0;
    this.y = 0;
    this.fitS = 1;
    this.dx = 0;
    this.pointers = new Map();
    this.gesture = null;
    this.lastTap = null;
    this.suppress = false;
    // `byHand`: when the person last touched, dragged or wheeled the
    // stage. `touching`: a finger is on it. Once the browser takes a touch
    // for its own scroll the pointer events stop (the pointer is
    // cancelled), so a long drag is known by its touch events, which go on.
    this.byHand = -Infinity;
    this.touching = false;
    this.onTouch = (e) => {
      this.touching = e.touches.length > 0;
      this.byHand = performance.now();
    };
    this.onDown = (e) => { this.byHand = performance.now(); this.down(e); };
    this.onMove = (e) => { if (this.pointers.size) this.byHand = performance.now(); this.move(e); };
    this.onUp = (e) => this.up(e);
    this.onWheel = (e) => { this.byHand = performance.now(); this.wheel(e); };
    // The scroll place this stage is holding (`hold`), or null.
    this.want = null;
    this.rest = null;
    this.noting = false;
    this.release = Infinity;
    this.onScroll = () => {
      this.scrolled();
      this.place();
    };
    // On a grid, Up and Down are its pages' (Elm moves): the scrolling
    // stage with the focus does not also scroll by them.
    this.onKey = (e) => {
      if (this.full && e.target === this && this.classList.contains("in-grid") && (e.key === "ArrowUp" || e.key === "ArrowDown")) e.preventDefault();
    };
    // A click is the ground's (it closes) only when it neither moved nor
    // zoomed nor landed on the image. The press captures the pointer, so
    // the click's target is this element whatever was under it: the image
    // is asked by where the click is.
    this.onClick = (e) => {
      const keep = this.suppress || this.onImage(e.clientX, e.clientY);
      this.suppress = false;
      if (!keep) return;
      e.stopPropagation();
      e.preventDefault();
    };
    this.addEventListener("pointerdown", this.onDown);
    this.addEventListener("pointermove", this.onMove);
    this.addEventListener("pointerup", this.onUp);
    this.addEventListener("pointercancel", this.onUp);
    this.addEventListener("wheel", this.onWheel, { passive: false });
    for (const type of TOUCHES) this.addEventListener(type, this.onTouch, { passive: true });
    this.addEventListener("click", this.onClick, true);
    this.addEventListener("scroll", this.onScroll, { passive: true });
    this.addEventListener("keydown", this.onKey);
    this.observer = new ResizeObserver(() => {
      this.report();
      this.layout();
    });
    this.observer.observe(this);
    this.layout();
  }

  disconnectedCallback() {
    openCount = Math.max(0, openCount - 1);
    if (openCount === 0) document.documentElement.classList.remove("av-viewer-open");
    this.observer?.disconnect();
    this.removeEventListener("pointerdown", this.onDown);
    this.removeEventListener("pointermove", this.onMove);
    this.removeEventListener("pointerup", this.onUp);
    this.removeEventListener("pointercancel", this.onUp);
    this.removeEventListener("wheel", this.onWheel);
    for (const type of TOUCHES) this.removeEventListener(type, this.onTouch);
    this.removeEventListener("click", this.onClick, true);
    this.removeEventListener("scroll", this.onScroll);
    this.removeEventListener("keydown", this.onKey);
  }

  // The stage's size, said to Elm when it is first known and when it
  // changes. A phone's keyboard is not a change: over a review's dock the
  // viewer is as tall as what the keyboard leaves (`--av-vh`), and the
  // size said is the stage's without it, so typing a note never changes
  // an image's mode.
  report() {
    // Nor is a note being written on a phone: the dock is then as tall
    // as the note, and the size is said again when the note is left.
    if (this.closest(".av-viewer.is-noting")) return;
    const b = this.box();
    const root = document.documentElement;
    const vh = parseFloat(root.style.getPropertyValue("--av-vh"));
    const under = this.closest(".av-viewer.has-review") && vh > 0 ? Math.max(0, window.innerHeight - vh) : 0;
    const said = `${b.width}x${b.height + under}`;
    if (said === this.said) return;
    this.said = said;
    this.dispatchEvent(new CustomEvent("viewerstage", { detail: { w: b.width, h: b.height + under } }));
  }

  // At full width: how far the image stands off the stage's top and its
  // foot, so its first and last lines can be read clear of what floats
  // there (a grid's up and down arrows and its map, where they are over
  // the image's column), measured from where they are drawn.
  pads(width) {
    const pad = { top: 0, bottom: 0 };
    const viewer = this.closest(".av-viewer");
    if (!viewer) return pad;
    const b = this.getBoundingClientRect();
    const left = b.left + (b.width - width) / 2;
    for (const el of viewer.querySelectorAll(".av-viewer-nav.is-up, .av-viewer-nav.is-down, .av-viewer-map:not(.is-open)")) {
      const r = el.getBoundingClientRect();
      if (r.width === 0 || r.right <= left || r.left >= left + width || r.bottom <= b.top || r.top >= b.bottom) continue;
      if (r.top + r.height / 2 < b.top + b.height / 2) pad.top = Math.max(pad.top, r.bottom - b.top + 8);
      else pad.bottom = Math.max(pad.bottom, b.bottom - r.top + 8);
    }
    return pad;
  }

  // The thumb: where it is and how long, of a track the stage's height
  // less 8px at each end.
  place() {
    if (!this.full) return;
    const track = Math.max(0, this.clientHeight - 16);
    const whole = Math.max(1, this.scrollHeight);
    const size = Math.max(24, (track * this.clientHeight) / whole);
    const room = Math.max(1, whole - this.clientHeight);
    const at = (Math.max(0, track - size) * Math.min(room, Math.max(0, this.scrollTop))) / room;
    this.style.setProperty("--av-pos-size", `${Math.min(track, size)}px`);
    this.style.setProperty("--av-pos-at", `${at}px`);
  }

  get img() {
    return this.querySelector("img");
  }

  box() {
    const r = this.getBoundingClientRect();
    return { left: r.left, top: r.top, width: Math.max(1, r.width), height: Math.max(1, r.height) };
  }

  zoomed() {
    return !this.full && this.s > this.fitS * 1.001;
  }

  // On every size: fitted stays fitted (centred); zoomed keeps its scale
  // and is held inside the edges again.
  layout() {
    const b = this.box();
    const was = this.zoomed();
    this.fitS = Math.min(1, b.width / this.w, b.height / this.h);
    if (!was) this.s = this.fitS;
    this.clamp();
    this.apply(false);
    this.hold();
    this.place();
  }

  // ---- The scroll place across a note written on a phone ----
  // While the note is written the stage changes height more than once
  // (the viewer's bar goes, the dock becomes the note, the keyboard
  // comes; then all of it back), and a taller stage clamps the scroll: a
  // place read after would be the clamped one. So the place is kept in
  // `want` and written again on every size, until the person scrolls.
  //
  // The note's focus (`remember`, before anything has moved): where the
  // image was (`rest`: the scroll, and how far the image stood off the
  // stage's top for the arrows, which are away while the note is
  // written). Written, the band starts at the row that was at the
  // stage's top. Left, the image is back where it was, moved by as much
  // as the person dragged it while writing.
  remember() {
    if (!this.full || this.noting) return;
    const pad = parseFloat(this.img?.style.marginTop) || 0;
    const top = this.scrollTop;
    this.rest = { top, band: Math.max(0, top - pad) };
    this.want = this.rest.band;
    // A tap on the note ends whatever glide a flick had left: the scrolls
    // that follow are the stage's own, however lately it was touched.
    this.byHand = -Infinity;
  }

  hold() {
    const noting = !!this.closest(".av-viewer.is-noting");
    if (this.noting && !noting && this.rest) {
      if (this.want !== null) this.want = Math.max(0, this.rest.top + (this.want - this.rest.band));
      this.rest = null;
      this.release = performance.now() + HELD_MS;
    }
    this.noting = noting;
    if (this.settled()) this.want = null;
    if (this.full && this.want !== null && Math.abs(this.scrollTop - this.want) > 0.5) this.scrollTop = this.want;
  }

  // The note left and the keyboard gone (HELD_MS on): the place is the
  // person's again, and nothing is held.
  settled() {
    return this.want !== null && !this.noting && !this.rest && performance.now() > this.release;
  }

  // A scroll while a place is held. The person's (a finger is on the
  // stage, however long the drag; or they touched, dragged or wheeled it
  // within the last moments: a flick glides on) is
  // the new place while the note is written, and ends the hold after it.
  // Any other is the stage's own clamp as its height changed, which may
  // be heard after the height has changed again: it changes nothing.
  scrolled() {
    if (this.settled()) this.want = null;
    if (this.want === null || Math.abs(this.scrollTop - this.want) <= 1) return;
    if (!this.touching && this.pointers.size === 0 && performance.now() - this.byHand > GLIDE_MS) return;
    this.want = this.noting || this.rest ? this.scrollTop : null;
  }

  clamp() {
    const b = this.box();
    const sw = this.w * this.s;
    const sh = this.h * this.s;
    this.x = sw <= b.width ? (b.width - sw) / 2 : Math.min(0, Math.max(b.width - sw, this.x));
    this.y = sh <= b.height ? (b.height - sh) / 2 : Math.min(0, Math.max(b.height - sh, this.y));
  }

  apply(animate) {
    const img = this.img;
    if (!img) return;
    if (this.full) {
      const width = Math.min(this.w, this.clientWidth);
      const pad = this.pads(width);
      img.style.width = `${width}px`;
      img.style.height = `${(width * this.h) / this.w}px`;
      img.style.marginTop = `${pad.top}px`;
      img.style.marginBottom = `${pad.bottom}px`;
      img.style.transition = animate && !calm() ? "transform 180ms cubic-bezier(0.2, 0.8, 0.2, 1)" : "none";
      img.style.transform = this.dx ? `translate(${this.dx}px, 0)` : "none";
      delete this.dataset.zoomed;
      return;
    }
    img.style.marginTop = "";
    img.style.marginBottom = "";
    img.style.width = `${this.w}px`;
    img.style.height = `${this.h}px`;
    img.style.transition = animate && !calm() ? "transform 180ms cubic-bezier(0.2, 0.8, 0.2, 1)" : "none";
    img.style.transform = `translate(${this.x + this.dx}px, ${this.y}px) scale(${this.s})`;
    if (this.zoomed()) this.dataset.zoomed = "1";
    else delete this.dataset.zoomed;
  }

  // Scale to `next` about (px, py), a point in the stage.
  zoomTo(next, px, py, animate) {
    const s = Math.min(Math.max(next, this.fitS), Math.max(MAX_SCALE, this.fitS));
    const k = s / this.s;
    this.x = px - (px - this.x) * k;
    this.y = py - (py - this.y) * k;
    this.s = s;
    this.clamp();
    this.apply(animate);
  }

  // Fit, or the image's own pixels (2x when it is smaller than the stage).
  toggle(px, py) {
    if (this.zoomed()) this.zoomTo(this.fitS, px, py, true);
    else this.zoomTo(this.fitS < 1 ? 1 : 2, px, py, true);
  }

  // Is a point on the screen on the image (as it is drawn now)?
  onImage(x, y) {
    const img = this.img;
    if (!img) return false;
    const r = img.getBoundingClientRect();
    return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
  }

  local(e) {
    const b = this.box();
    return { x: e.clientX - b.left, y: e.clientY - b.top };
  }

  down(e) {
    if (e.pointerType === "mouse" && e.button !== 0) return;
    // A press on a control floating over the stage is the control's.
    if (e.target.closest && e.target.closest("button, a")) return;
    this.suppress = false;
    // At full width the browser scrolls (a touch that goes down the
    // image is taken from here: pointercancel); only a touch is followed,
    // for a swipe across.
    if (this.full && e.pointerType === "mouse") return;
    if (!this.full) {
      try { this.setPointerCapture(e.pointerId); } catch (_) {}
    }
    this.pointers.set(e.pointerId, this.local(e));
    if (this.pointers.size === 1) {
      const p = this.local(e);
      this.start = { px: p.x, py: p.y, x: this.x, y: this.y, at: e.timeStamp };
      this.gesture = "press";
      this.moved = false;
    } else if (this.pointers.size === 2 && !this.full) {
      const [a, b] = [...this.pointers.values()];
      this.pinch = { d: Math.hypot(a.x - b.x, a.y - b.y) || 1, s: this.s, mx: (a.x + b.x) / 2, my: (a.y + b.y) / 2, x: this.x, y: this.y };
      this.gesture = "pinch";
      this.moved = true;
      this.dx = 0;
    }
  }

  move(e) {
    if (!this.pointers.has(e.pointerId)) return;
    const p = this.local(e);
    this.pointers.set(e.pointerId, p);
    if (this.gesture === "pinch" && this.pointers.size >= 2) {
      const [a, b] = [...this.pointers.values()];
      const d = Math.hypot(a.x - b.x, a.y - b.y) || 1;
      const mx = (a.x + b.x) / 2;
      const my = (a.y + b.y) / 2;
      const s = Math.min(Math.max(this.pinch.s * (d / this.pinch.d), this.fitS * 0.8), Math.max(MAX_SCALE, this.fitS));
      // The point under the fingers' middle stays under it as they move.
      const k = s / this.pinch.s;
      this.s = s;
      this.x = mx - (this.pinch.mx - this.pinch.x) * k;
      this.y = my - (this.pinch.my - this.pinch.y) * k;
      if (this.s >= this.fitS) this.clamp();
      this.apply(false);
      return;
    }
    if (this.gesture !== "press" && this.gesture !== "pan" && this.gesture !== "swipe") return;
    const dx = p.x - this.start.px;
    const dy = p.y - this.start.py;
    if (!this.moved && Math.hypot(dx, dy) < MOVE_PX) return;
    this.moved = true;
    if (this.zoomed()) {
      this.gesture = "pan";
      this.x = this.start.x + dx;
      this.y = this.start.y + dy;
      this.clamp();
      this.apply(false);
    } else {
      this.gesture = "swipe";
      this.dx = Math.abs(dx) > Math.abs(dy) ? dx * 0.85 : 0;
      this.apply(false);
    }
  }

  up(e) {
    if (!this.pointers.has(e.pointerId)) return;
    const p = this.local(e);
    this.pointers.delete(e.pointerId);
    try { this.releasePointerCapture(e.pointerId); } catch (_) {}
    if (this.gesture === "pinch") {
      if (this.pointers.size === 0) {
        this.gesture = null;
        this.suppress = true;
        if (this.s < this.fitS) this.zoomTo(this.fitS, p.x, p.y, true);
        else { this.clamp(); this.apply(true); }
      }
      return;
    }
    const gesture = this.gesture;
    this.gesture = null;
    if (gesture === "swipe") {
      this.suppress = true;
      const dx = p.x - this.start.px;
      const dy = p.y - this.start.py;
      // At full width a touch the browser took (it scrolls) is no swipe,
      // and up or down is the scroll's, never a grid's page.
      const taken = this.full && e.type === "pointercancel";
      const go = !taken && Math.abs(dx) > SWIPE_PX && Math.abs(dx) > Math.abs(dy) * 1.2;
      // Up or down: a grid's pages (`viewerswipev`; nothing listens off a grid).
      const goV = !this.full && !go && Math.abs(dy) > SWIPE_PX && Math.abs(dy) > Math.abs(dx) * 1.2;
      this.dx = 0;
      this.apply(!go);
      if (go) this.dispatchEvent(new CustomEvent("viewerswipe", { detail: dx < 0 ? 1 : -1 }));
      if (goV) this.dispatchEvent(new CustomEvent("viewerswipev", { detail: dy < 0 ? 1 : -1 }));
      return;
    }
    if (gesture === "pan") {
      this.suppress = true;
      return;
    }
    if (gesture !== "press" || e.type === "pointercancel" || this.full) return;
    // A press that did not move: the second of two close ones toggles the
    // zoom. Only on the image (or anywhere while zoomed): a press on the
    // ground around a fitted image is the ground's (it closes).
    const onImage = this.zoomed() || this.onImage(e.clientX, e.clientY);
    const last = this.lastTap;
    if (last && e.timeStamp - last.at < DOUBLE_MS && Math.hypot(p.x - last.x, p.y - last.y) < DOUBLE_PX && onImage) {
      this.lastTap = null;
      this.suppress = true;
      this.toggle(p.x, p.y);
    } else {
      this.lastTap = { at: e.timeStamp, x: p.x, y: p.y };
    }
  }

  wheel(e) {
    // At full width the wheel is the browser's scroll; with ctrl or cmd
    // it is nothing (never the browser's own zoom of the page).
    if (this.full) {
      if (e.ctrlKey || e.metaKey) e.preventDefault();
      return;
    }
    e.preventDefault();
    const p = this.local(e);
    if (e.ctrlKey || e.metaKey) {
      // A trackpad's pinch, or ctrl/cmd and a wheel.
      const unit = e.deltaMode === 1 ? 16 : 1;
      this.zoomTo(this.s * Math.exp(-e.deltaY * unit * 0.01), p.x, p.y, false);
    } else if (this.zoomed()) {
      const unit = e.deltaMode === 1 ? 16 : 1;
      this.x -= e.deltaX * unit;
      this.y -= e.deltaY * unit;
      this.clamp();
      this.apply(false);
    }
  }
}

if (typeof customElements !== "undefined" && !customElements.get("av-zoom")) customElements.define("av-zoom", WorkspaceZoom);

// The viewer's history entry (`Workspace.Page`'s `workspaceViewer` port):
// "open" pushes one at the same address (a deep link to a thread
// is untouched), so the browser's Back closes the viewer instead of
// leaving the thread ("viewer-back" to Elm); "close" (Escape, X, the
// ground) goes back over it; "forget" leaves it (the page moved on).
// ---- The note on a grid's cell, written on a phone ----
// How tall the field is while it is written in (`--av-note-h` on the
// viewer; 05-workspace.css uses it only under `is-noting`): as tall as its
// words, up to eight lines, and never so many that the image over it has
// less than its band of the viewer's height (which is what the keyboard
// leaves; the viewer's bar is away). Upright: at least two lines, under a
// row of 40px, and the image keeps 120px (at 390 by 330 the field is up
// to five lines and the image 128px; at 320 by 280, three and 122). On a
// short screen (a phone on its side, about 150px left): from one line,
// Cancel and Done beside it, and the image keeps 64px. `scroll` is the
// field's scrollHeight at no height of its own: its words and its padding.
const LINE = 22;
const PADDING = 20;
const BORDER = 2;
const MOST = 8;
export const noteHeight = (scroll, viewer, short) => {
  const around = short ? 16 : 62;
  const picture = short ? 64 : 120;
  const least = short ? 1 : 2;
  const most = Math.max(least, Math.min(MOST, Math.floor((viewer - around - picture - PADDING - BORDER) / LINE)));
  const lines = Math.max(least, Math.min(most, Math.ceil((scroll - PADDING) / LINE)));
  return lines * LINE + PADDING + BORDER;
};

const installNote = () => {
  const size = () => {
    const note = document.getElementById("av-viewer-note");
    const viewer = note && note.closest(".av-viewer.is-noting");
    if (!viewer) return;
    const at = note.scrollTop;
    note.style.setProperty("height", "0px");
    const scroll = note.scrollHeight;
    note.style.removeProperty("height");
    note.scrollTop = at;
    viewer.style.setProperty("--av-note-h", `${noteHeight(scroll, viewer.clientHeight, matchMedia(SHORT).matches)}px`);
  };
  const mine = (e) => e.target && e.target.id === "av-viewer-note";
  // The focus, heard before Elm hears it: is this a phone? Said on the
  // field, where Elm's `focus` reads it (Workspace.Review.compactDecoder).
  // On a phone the image's stage is told too, before anything moves, so
  // it can keep the place it is scrolled to (`remember`).
  document.addEventListener("focus", (e) => {
    if (!mine(e)) return;
    e.target.avCompact = matchMedia(COMPACT).matches;
    const stage = document.getElementById("av-viewer-stage");
    if (e.target.avCompact && stage && stage.remember) stage.remember();
  }, true);
  // Heard on the way down: Elm's `onInput` stops the event where it is.
  document.addEventListener("input", (e) => { if (mine(e)) size(); }, true);
  // Once the dock is the note alone (Elm draws on the next frame), and
  // again when the keyboard has taken its room.
  document.addEventListener("focusin", (e) => { if (mine(e)) requestAnimationFrame(() => requestAnimationFrame(size)); });
  // Left: read back from its first words.
  document.addEventListener("focusout", (e) => { if (mine(e)) e.target.scrollTop = 0; });
  if (window.visualViewport) window.visualViewport.addEventListener("resize", () => { if (document.activeElement && document.activeElement.id === "av-viewer-note") requestAnimationFrame(size); });
};

export const installWorkspaceViewer = (app, send) => {
  installNote();
  if (!app.ports || !app.ports.workspaceViewer) return;
  let pushed = false;
  let leaving = false;
  window.addEventListener("popstate", () => {
    if (leaving) {
      leaving = false;
      return;
    }
    if (pushed) {
      pushed = false;
      send({ type: "viewer-back", payload: {} });
    }
  });
  app.ports.workspaceViewer.subscribe((what) => {
    if (what === "open") {
      if (pushed) return;
      try {
        history.pushState({ ...(history.state || {}), wsViewer: 1 }, "", location.href);
        pushed = true;
      } catch (_) {}
    } else if (what === "close") {
      if (!pushed) return;
      pushed = false;
      if (history.state && history.state.wsViewer) {
        leaving = true;
        history.back();
      }
    } else {
      pushed = false;
    }
  });
};
