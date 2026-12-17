// Where a mouse is, for a person's card (docs/client.md, "A person's card";
// the rules are `Workspace.PersonHover`'s). Every picture and name that
// opens one wears `data-hovers` (the account's id) and `data-hovers-name`,
// from `Ui.Person` alone, wherever it stands; nothing else is wired.
//
// Says, only as it changes: {on: "person", id, name, spot}, {on: "card"},
// {on: "nobody"}; and {on: "gone"} for a key, a press or a scroll, after
// which it is silent until the mouse itself has moved. So it is whenever
// something comes under a mouse at rest and no card is up: a page that moves
// under it (a thread going to the top of its list) opens nothing.
//
// The way to the card is its own: while one is up, anywhere in the row its
// person stands in is said as on the card. Their picture and their name in a
// row are one, and it stays where it opened.
//
// A mouse's or a trackpad's alone: never a finger's, nor the mouse events a
// browser makes up after one, nor where the card is a sheet at the foot of
// the screen (the pointer could not travel into it), nor where it would not
// fit over the composer.
const HOVERS = "[data-hovers]";
const CARD = "#av-person-card";
const ROW = "a, button, [role=option]";
const FINE = "(hover: hover) and (pointer: fine) and (min-width: 600px) and (min-height: 500.02px)";
// Where the composer begins: the card ends over it (`PersonCard.place`).
const FOOT = "#av-foot";
// The least room over it for a card, the longest name on two lines.
const ROOM = 440;
const MODIFIERS = ["Shift", "Control", "Alt", "Meta", "CapsLock"];

export const installPersonHover = (say) => {
  const fine = window.matchMedia(FINE);
  let on = null; // the element it last said, the card, or null for nobody
  let anchor = null; // whose card may be open: a scroll that moves them closes it
  let stood = ""; // where they were as that was said (`data-at` on their card)
  let host = null; // whose card is up, said by the card: never one only passed over
  let quiet = false;
  let touched = 0;
  let at = { x: NaN, y: NaN };

  // The outermost: a picture in a name's button is the button's.
  const personAt = (node) => {
    let found = node.closest(HOVERS);
    for (let up = found; up; up = up.parentElement?.closest(HOVERS)) found = up;
    return found;
  };

  const rowOf = (el) => el.closest(ROW) || el;
  const floor = () => document.querySelector(FOOT)?.getBoundingClientRect().top ?? document.documentElement.clientHeight;
  const spotOf = (el) => {
    const r = el.getBoundingClientRect();
    const row = rowOf(el).getBoundingClientRect();
    const { clientWidth: vw, clientHeight: vh } = document.documentElement;
    return { x: r.left, y: r.top, w: r.width, h: r.height, left: row.left, right: row.right, vw, vh, floor: floor() };
  };

  // What the mouse is on: the card, the way to it, somebody, or null.
  const under = (node) => {
    if (!node) return null;
    const up = document.querySelector(CARD);
    if (up?.contains(node)) return up;
    const found = personAt(node);
    if (!up) host = null;
    else if (anchor && up.dataset.at === stood) host = anchor;
    if (!host?.isConnected) return found;
    const row = rowOf(host);
    if (found) return rowOf(found) === row && found.dataset.hovers === host.dataset.hovers ? host : found;
    return row.contains(node) ? row : null;
  };

  const gone = () => {
    quiet = true;
    if (on || anchor) say({ on: "gone" });
    on = anchor = null;
  };

  const look = (e) => {
    const moved = e.screenX !== at.x || e.screenY !== at.y;
    at = { x: e.screenX, y: e.screenY };
    if (e.pointerType !== "mouse" || !fine.matches || Date.now() - touched < 1000) return;
    if (!moved && (quiet || !document.querySelector(CARD))) {
      if (on) gone();
      quiet = true;
      return;
    }
    quiet = false;
    const next = under(e.target instanceof Element ? e.target : null);
    if (next === on) return;
    if (!next) say({ on: "nobody" });
    else if (!next.matches(HOVERS)) say({ on: "card" });
    else if (floor() < ROOM) return;
    else {
      anchor = next;
      const spot = spotOf(next);
      stood = `${spot.x},${spot.y}`;
      say({ on: "person", id: next.dataset.hovers, name: next.dataset.hoversName || "", spot });
    }
    on = next;
  };

  document.addEventListener("pointerover", look);
  document.addEventListener("pointermove", (e) => {
    if (quiet) look(e);
    else at = { x: e.screenX, y: e.screenY };
  });
  // Out of the window.
  document.documentElement.addEventListener("pointerleave", () => {
    if (on) say({ on: "nobody" });
    on = null;
  });
  window.addEventListener("blur", gone);

  document.addEventListener(
    "pointerdown",
    (e) => {
      if (e.pointerType !== "mouse") touched = Date.now();
      const node = e.target instanceof Element ? e.target : null;
      // In the card it is the card's; on a head it pins the card, which
      // stays as it is until then.
      if (node?.closest(`${CARD}, [data-pins]`)) return;
      gone();
    },
    true,
  );
  document.addEventListener("pointerup", (e) => e.pointerType !== "mouse" && (touched = Date.now()), true);
  document.addEventListener("keydown", (e) => !MODIFIERS.includes(e.key) && gone(), true);
  document.addEventListener(
    "scroll",
    (e) => {
      if (anchor && e.target instanceof Node && e.target.contains(anchor)) gone();
      // Anyone coming under a pointer at rest, by a scroll, is not hovered.
      else if (!on) quiet = true;
    },
    true,
  );
  window.addEventListener("resize", gone);
};
