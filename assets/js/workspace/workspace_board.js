// <av-board>: the hand on a docs board (`Workspace.Views.boardView`;
// docs/client.md, "Moving a card"). Its columns are `[data-column]` and
// their cards `[data-card]`, all drawn by Elm. This says what a pointer
// does with a card, as one event, `av-hand`, whose detail is
//
//   {is: "press", card}      down on a card (it may be a click, or a scroll)
//   {is: "lift"}             it is a drag: a mouse moved, a finger held
//   {is: "over", column}     the column under it changed (null: none)
//   {is: "drop"}             let go
//   {is: "cancel"}           put back
//
// and Elm decides what each means (`Workspace.Board.hold`). Here is only
// what must be answered at once or drawn every frame: when a press is a
// drag, the copy of the card under the pointer, scrolling at the edges,
// and what the browser must not do meanwhile (scroll, select, open the
// link or its menu).
//
// A mouse lifts once it has moved a few pixels; a finger by holding still
// for HOLD_MS, so a move before that is the page's scroll. A pen is a
// mouse. Escape, leaving the window and losing the pointer put it back.
//
// `data-focus` ("<number> <card>"): when it changes, the focus goes to that
// card's link if nothing has it (a card moved to another column is another
// element, so the one that had it is gone), or to the board when the card
// is not on it.
//
// `data-turn`: it changes with each answer of the server's. What that moves
// glides from where it was, what is new fades in, and the focus stays with
// its card (one that changed column is another element).

const HOLD_MS = 300;
const HOLD_PX = 8;
const DRAG_PX = 5;
// The widest the copy is.
const GHOST_PX = 340;
// How near an edge scrolls, and how fast at it (pixels a second).
const EDGE_PX = 64;
const EDGE_SPEED = 900;
const GLIDE_MS = 260;

const calm = () => matchMedia("(prefers-reduced-motion: reduce)").matches;

const Element_ = typeof HTMLElement === "undefined" ? class {} : HTMLElement;

// How fast to scroll along one axis, with the pointer at `at` between the
// edges `from` and `to`: 0 away from both.
export const edgeSpeed = (at, from, to) => {
  const edge = Math.min(EDGE_PX, (to - from) / 4);
  if (at < from + edge) return -EDGE_SPEED * Math.min(1, (from + edge - at) / edge);
  if (at > to - edge) return EDGE_SPEED * Math.min(1, (at - to + edge) / edge);
  return 0;
};

// The column a point is in. `columns` are {name, left, top, right, bottom};
// the space between two is half each's. Side by side, a column goes on to
// the foot of the board's page: an empty one is no smaller a target.
export const columnAt = (columns, side, page, x, y, gap = 12) => {
  if (x < page.left || x > page.right || y < page.top || y > page.bottom) return null;
  const hit = columns.find(
    (c) => x >= c.left - gap && x <= c.right + gap && y >= c.top - gap && (side || y <= c.bottom + gap),
  );
  return hit ? hit.name : null;
};

class WorkspaceBoard extends Element_ {
  static get observedAttributes() {
    return ["data-turn", "data-focus"];
  }

  attributeChangedCallback(name, before, now) {
    if (before === null || before === now) return;
    if (name === "data-turn") return this.turned();
    const slug = now.slice(now.indexOf(" ") + 1);
    // Once the whole change is drawn.
    queueMicrotask(() => {
      const on = document.activeElement;
      if (on && on !== document.body) return;
      const link = this.card(slug)?.querySelector("a");
      if (link) link.focus();
      else this.focus({ preventScroll: true });
    });
  }

  // Elm sets this element's attributes before it changes what is in it: the
  // cards are still where they were, and after the change where they go.
  turned() {
    const places = () => new Map([...this.querySelectorAll("[data-card]")].map((el) => [el.dataset.card, { el, box: el.getBoundingClientRect() }]));
    const seen = ({ box }) => box.height > 0 && box.bottom > 0 && box.top < window.innerHeight && box.right > 0 && box.left < window.innerWidth;
    const before = places();
    const on = this.contains(document.activeElement) ? document.activeElement.closest("[data-card]") : null;
    const button = !!on && document.activeElement.matches("button");
    queueMicrotask(() => {
      if (!this.isConnected) return;
      if (on && !on.isConnected && (!document.activeElement || document.activeElement === document.body))
        (this.card(on.dataset.card)?.querySelector(button ? "button" : "a") || this).focus({ preventScroll: true });
      if (calm() || this.hand?.ghost) return;
      for (const [slug, now] of places()) {
        const was = before.get(slug);
        if (!seen(now) && !(was && seen(was))) continue;
        const quick = { duration: GLIDE_MS, easing: "ease-out" };
        if (!was || was.box.height === 0) now.el.animate([{ opacity: 0 }, { opacity: 1 }], quick);
        else if (now.box.height > 0) {
          const [dx, dy] = [was.box.left - now.box.left, was.box.top - now.box.top];
          if (Math.abs(dx) + Math.abs(dy) > 1) now.el.animate([{ transform: `translate(${dx}px, ${dy}px)` }, { transform: "none" }], quick);
        }
      }
    });
  }

  connectedCallback() {
    this.hand = null;
    const own = (type, fn, options) => this.addEventListener(type, fn, options);
    if (this.wired) return;
    this.wired = true;
    own("pointerdown", (e) => this.down(e));
    own("pointermove", (e) => this.move(e));
    own("pointerup", (e) => this.up(e));
    own("pointercancel", () => this.end("cancel"));
    // (A finger's press is first its link's: that one is given up at the lift.)
    own("lostpointercapture", (e) => e.target === this && this.hand?.ghost && this.end("cancel"));
    // A card is a link, and the browser would drag its address.
    own("dragstart", (e) => e.target.closest?.("[data-card]") && e.preventDefault());
    own("contextmenu", (e) => this.hand && (this.hand.touch || this.hand.ghost) && e.preventDefault());
    // Not passive: once a card is in the hand, the page does not scroll
    // under the finger, and letting go is no tap.
    const stay = (e) => this.hand?.ghost && e.cancelable && e.preventDefault();
    own("touchmove", stay, { passive: false });
    own("touchend", stay, { passive: false });
  }

  disconnectedCallback() {
    this.end("gone");
  }

  card(slug) {
    return this.querySelector(`[data-card="${CSS.escape(slug)}"]`);
  }

  say(detail) {
    this.dispatchEvent(new CustomEvent("av-hand", { detail }));
  }

  down(e) {
    if (this.hand) {
      // A second finger: a pinch, not a move.
      if (e.pointerId !== this.hand.id) this.end("cancel");
      return;
    }
    const card = e.target.closest("[data-card]");
    if (!card || e.target.closest("button") || e.button !== 0 || !e.isPrimary || e.ctrlKey) return;
    const touch = e.pointerType === "touch";
    this.hand = { id: e.pointerId, card, touch, x: e.clientX, y: e.clientY, x0: e.clientX, y0: e.clientY, over: null };
    this.keys = (event) => {
      if (event.key !== "Escape") return;
      event.preventDefault();
      event.stopPropagation();
      this.end("cancel");
    };
    this.away = () => this.end("cancel");
    window.addEventListener("keydown", this.keys, true);
    window.addEventListener("blur", this.away);
    // Let go past the board before it was a drag: nothing was in the hand.
    this.loose = (event) => event.pointerId === this.hand?.id && !this.hand.ghost && this.end("cancel");
    window.addEventListener("pointerup", this.loose);
    window.addEventListener("pointercancel", this.loose);
    this.say({ is: "press", card: card.dataset.card });
    if (touch) this.hand.timer = setTimeout(() => this.lift(), HOLD_MS);
  }

  move(e) {
    const hand = this.hand;
    if (!hand || e.pointerId !== hand.id) return;
    hand.x = e.clientX;
    hand.y = e.clientY;
    if (!hand.ghost) {
      const far = Math.hypot(hand.x - hand.x0, hand.y - hand.y0);
      if (hand.touch && far > HOLD_PX) return this.end("cancel");
      if (hand.touch || far < DRAG_PX) return;
      this.lift();
      if (!hand.ghost) return;
    }
    if (hand.x < 0 || hand.y < 0 || hand.x >= window.innerWidth || hand.y >= window.innerHeight) return this.end("cancel");
    this.draw();
  }

  lift() {
    const hand = this.hand;
    if (!hand) return;
    if (!hand.card.isConnected) return this.end("cancel");
    const box = hand.card.getBoundingClientRect();
    const ghost = hand.card.cloneNode(true);
    for (const el of [ghost, ...ghost.querySelectorAll("[id]")]) el.removeAttribute("id");
    ghost.removeAttribute("data-card");
    ghost.classList.add("av-board-ghost");
    ghost.setAttribute("aria-hidden", "true");
    ghost.inert = true;
    // (A phone on its side has cards wider than it is tall.)
    const width = Math.min(box.width, GHOST_PX);
    ghost.style.width = `${width}px`;
    document.body.append(ghost);
    hand.ghost = ghost;
    hand.dx = Math.min(hand.x0 - box.left, width - 24);
    hand.dy = hand.y0 - box.top;
    try {
      this.setPointerCapture(hand.id);
    } catch (_) {
      // The pointer is already gone: its end is on the way.
    }
    getSelection()?.removeAllRanges();
    this.say({ is: "lift" });
    this.draw();
    let last = performance.now();
    const turn = (now) => {
      if (this.hand !== hand) return;
      this.scroll(Math.min(50, now - last) / 1000);
      last = now;
      hand.frame = requestAnimationFrame(turn);
    };
    hand.frame = requestAnimationFrame(turn);
  }

  // The card under the pointer, and the column under that.
  draw() {
    const hand = this.hand;
    hand.ghost.style.transform = `translate(${hand.x - hand.dx}px, ${hand.y - hand.dy}px)`;
    const columns = [...this.querySelectorAll("[data-column]")];
    const over = columnAt(
      columns.map((el) => {
        const { left, top, right, bottom } = el.getBoundingClientRect();
        return { name: el.dataset.column, left, top, right, bottom };
      }),
      getComputedStyle(this).flexDirection === "row",
      this.page().getBoundingClientRect(),
      hand.x,
      hand.y,
    );
    if (over === hand.over) return;
    hand.over = over;
    const says = columns.find((el) => el.dataset.column === over)?.dataset.says;
    if (says) hand.ghost.dataset.over = says;
    else delete hand.ghost.dataset.over;
    this.say({ is: "over", column: over });
  }

  // What the board scrolls in, up and down (it scrolls sideways itself).
  page() {
    return this.closest(".av-board-page") || document.documentElement;
  }

  scroll(seconds) {
    const { x, y } = this.hand;
    const page = this.page();
    const box = page.getBoundingClientRect();
    const [left, top] = [this.scrollLeft, page.scrollTop];
    if (this.scrollWidth > this.clientWidth) this.scrollLeft += edgeSpeed(x, box.left, box.right) * seconds;
    page.scrollTop += edgeSpeed(y, box.top, box.bottom) * seconds;
    if (this.scrollLeft !== left || page.scrollTop !== top) this.draw();
  }

  up(e) {
    if (!this.hand || e.pointerId !== this.hand.id) return;
    if (!this.hand.ghost) return this.end("cancel");
    this.hand.x = e.clientX;
    this.hand.y = e.clientY;
    this.draw();
    this.end("drop");
  }

  end(is) {
    const hand = this.hand;
    if (!hand) return;
    this.hand = null;
    clearTimeout(hand.timer);
    cancelAnimationFrame(hand.frame);
    window.removeEventListener("keydown", this.keys, true);
    window.removeEventListener("blur", this.away);
    window.removeEventListener("pointerup", this.loose);
    window.removeEventListener("pointercancel", this.loose);
    if (hand.ghost) {
      this.swallow();
      if (this.hasPointerCapture?.(hand.id)) this.releasePointerCapture(hand.id);
      const back = is !== "drop" || hand.over === null;
      if (back && is !== "gone" && hand.card.isConnected && !calm()) {
        const box = hand.card.getBoundingClientRect();
        delete hand.ghost.dataset.over;
        hand.ghost
          .animate([{ transform: hand.ghost.style.transform }, { transform: `translate(${box.left}px, ${box.top}px)` }], { duration: 160, easing: "ease-out" })
          .finished.catch(() => {})
          .then(() => hand.ghost.remove());
      } else hand.ghost.remove();
    }
    if (is !== "gone") this.say({ is });
  }

  // The click a browser makes of the press that was a drag: not one. It
  // comes when the button is let go, which after Escape is later, and may
  // never come: a key's click (its detail is 0) is always one.
  swallow() {
    const stop = (e) => {
      if (e.detail === 0) return;
      e.preventDefault();
      e.stopPropagation();
      done();
    };
    const let_go = () => setTimeout(done, 0);
    const done = () => {
      window.removeEventListener("click", stop, true);
      window.removeEventListener("pointerup", let_go, true);
      window.removeEventListener("pointerdown", done, true);
    };
    window.addEventListener("click", stop, true);
    window.addEventListener("pointerup", let_go, true);
    window.addEventListener("pointerdown", done, true);
  }
}

if (typeof customElements !== "undefined" && !customElements.get("av-board")) customElements.define("av-board", WorkspaceBoard);
