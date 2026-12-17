// Where a mouse is, for a person's card (docs/client.md, "A person's card";
// the rules are `Workspace.PersonHover`'s). Every picture and name that
// opens one wears `data-hovers` (the account's id) and `data-hovers-name`,
// from `Ui.Person` alone, wherever it stands; nothing else is wired.
//
// Says, only as it changes: {on: "person", id, name, spot}, {on: "card"},
// {on: "nobody"}; and {on: "gone"} for a key, a press or a scroll, after
// which it is silent until the mouse itself has moved: a page that moves
// under a resting pointer opens nothing.
//
// A mouse's or a trackpad's alone: never a finger's, nor the mouse events a
// browser makes up after one, nor where the card is a sheet at the foot of
// the screen (the pointer could not travel into it).
const HOVERS = "[data-hovers]";
const CARD = "#av-person-card";
const ROW = "a, button, [role=option]";
const FINE = "(hover: hover) and (pointer: fine) and (min-width: 600px) and (min-height: 500.02px)";
const MODIFIERS = ["Shift", "Control", "Alt", "Meta", "CapsLock"];

export const installPersonHover = (say) => {
  const fine = window.matchMedia(FINE);
  let on = null; // the element it last said, the card, or null for nobody
  let anchor = null; // whose card may be open: a scroll that moves them closes it
  let quiet = false;
  let touched = 0;
  let at = { x: NaN, y: NaN };

  // The outermost: a picture in a name's button is the button's.
  const personAt = (node) => {
    let found = node.closest(HOVERS);
    for (let up = found; up; up = up.parentElement?.closest(HOVERS)) found = up;
    return found;
  };

  const spotOf = (el) => {
    const r = el.getBoundingClientRect();
    const row = (el.closest(ROW) || el).getBoundingClientRect();
    const { clientWidth: vw, clientHeight: vh } = document.documentElement;
    return { x: r.left, y: r.top, w: r.width, h: r.height, left: row.left, right: row.right, vw, vh };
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
    if (quiet && !moved) return;
    quiet = false;
    const node = e.target instanceof Element ? e.target : null;
    const next = node && (node.closest(CARD) || personAt(node));
    if (next === on) return;
    on = next;
    if (!next) say({ on: "nobody" });
    else if (next.matches(CARD)) say({ on: "card" });
    else {
      anchor = next;
      say({ on: "person", id: next.dataset.hovers, name: next.dataset.hoversName || "", spot: spotOf(next) });
    }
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
