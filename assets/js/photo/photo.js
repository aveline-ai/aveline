// The browser's half of a person's photo (docs/client.md, "A person's
// photo"; `Photo`'s ports): the file chooser, the picture opened the right
// way up, and the square the reader framed drawn again as the JPEG that is
// sent. What the square is, every word and the request are Elm's.
//
// In (`photoDo`):  {do: "pick"}              choose a file
//                  {do: "cut", x, y, side}   that square of the picture open
//                  {do: "drop"}              the picture is let go
// Out (`photoIn`): {kind: "opening"}         a file was chosen
//                  {kind: "opened", url, width, height}
//                  {kind: "refused", why, bytes}
//                  {kind: "cut", file} or {kind: "uncut"}
import { MAX_BYTES, MAX_SENT, QUALITIES, SIDE, read, tooLarge, workSize } from "./picture.js";

export const installPhoto = (app) => {
  installFallback();
  holdPointers();
  if (!app.ports.photoDo || !app.ports.photoIn) return;

  // The picture being framed: its canvas and the address it is shown at.
  let open = null;
  // Which choice this is: what an older one still had to say is dropped.
  let turn = 0;

  const say = (mine, line) => mine === turn && app.ports.photoIn.send(line);

  const drop = () => {
    turn += 1;
    if (!open) return;
    URL.revokeObjectURL(open.url);
    open.canvas.width = open.canvas.height = 0;
    open = null;
  };

  // The chooser's input is on the page while it is open (an iPhone may let
  // go of one that is not, and never say what was chosen), one at a time;
  // beside the body, whose children are Elm's.
  let chooser = null;
  const pick = () => {
    chooser?.remove();
    const input = document.createElement("input");
    input.type = "file";
    input.hidden = true;
    // Every picture can be chosen, so one this browser cannot read is
    // refused with its reason, not greyed out without one. (An iPhone
    // turns a HEIC into a JPEG for a list that does not name it.)
    input.accept = "image/*";
    input.addEventListener("change", () => {
      input.remove();
      if (input.files[0]) opening(input.files[0]);
    });
    input.addEventListener("cancel", () => input.remove());
    chooser = input;
    document.documentElement.appendChild(input);
    input.click();
  };

  const opening = async (file) => {
    drop();
    const mine = turn;
    say(mine, { kind: "opening" });
    const refuse = (why) => say(mine, { kind: "refused", why, bytes: file.size });
    if (file.size > MAX_BYTES) return refuse("bytes");
    let found = null;
    try {
      found = await header(file);
    } catch (_) {}
    if (!found) return refuse("type");
    const large = found.type !== "heic" && tooLarge(found.width, found.height);
    if (large) return refuse(large);
    const made = await work(file).catch(() => null);
    if (!made) return refuse(found.type === "heic" ? "heic" : "unreadable");
    if (made.large) return refuse("pixels");
    if (mine !== turn) return URL.revokeObjectURL(made.url);
    open = made;
    say(mine, { kind: "opened", url: made.url, width: made.canvas.width, height: made.canvas.height });
  };

  const cut = async ({ x, y, side }) => {
    const mine = turn;
    try {
      const square = canvas(SIDE, SIDE);
      const ink = pen(square);
      ink.drawImage(open.canvas, x, y, side, side, 0, 0, SIDE, SIDE);
      let blob = null;
      for (const quality of QUALITIES) {
        blob = await jpeg(square, quality);
        if (blob && blob.size <= MAX_SENT) break;
      }
      if (!blob || blob.type !== "image/jpeg" || blob.size > MAX_SENT) throw new Error("no photo");
      say(mine, { kind: "cut", file: new File([blob], "photo.jpg", { type: "image/jpeg" }) });
    } catch (_) {
      say(mine, { kind: "uncut" });
    }
  };

  app.ports.photoDo.subscribe((ask) => {
    if (ask.do === "pick") pick();
    else if (ask.do === "cut") cut(ask);
    else if (ask.do === "drop") drop();
  });
};

// The file's first bytes, and further in for a JPEG that carries much
// before its frame (a phone's thumbnails), at most four more looks.
const header = async (file) => {
  let found = null;
  for (let n = 65_536, looks = 0; looks < 5; looks += 1) {
    found = read(new Uint8Array(await file.slice(0, n).arrayBuffer()));
    if (!found?.more) return found;
    if (n >= file.size) return null;
    n = Math.max(found.more + 4096, n * 4);
  }
  return null;
};

// The picture decoded (an <img> turns it the right way up, as its EXIF
// says) and drawn once onto a canvas of ours, on white where it was see
// through; what is shown on the stage and what is cut are that canvas.
const work = async (file) => {
  const source = URL.createObjectURL(file);
  try {
    const img = new Image();
    img.src = source;
    await img.decode();
    if (tooLarge(img.naturalWidth, img.naturalHeight)) return { large: true };
    const size = workSize(img.naturalWidth, img.naturalHeight);
    const made = canvas(size.width, size.height);
    pen(made).drawImage(img, 0, 0, size.width, size.height);
    const shown = await jpeg(made, 0.92);
    return shown ? { canvas: made, url: URL.createObjectURL(shown) } : null;
  } finally {
    URL.revokeObjectURL(source);
  }
};

const canvas = (width, height) => Object.assign(document.createElement("canvas"), { width, height });

// A canvas's pen, the canvas white under it. (A colour of the photo's
// file, not of the page: no token names it.)
const pen = (c) => {
  const ink = c.getContext("2d");
  ink.fillStyle = "white";
  ink.fillRect(0, 0, c.width, c.height);
  ink.imageSmoothingQuality = "high";
  return ink;
};

const jpeg = (c, quality) => new Promise((done) => c.toBlob(done, "image/jpeg", quality));

// A photo that does not load (`Ui.Person`) gives way to the person's
// initial under it, and is asked for once more a few seconds on (not all
// at one moment, nor again after that); one that does load takes its place
// again. Image events do not bubble: heard on the way down.
const installFallback = () => {
  const retried = new WeakSet();
  const lost = (is) => (event) => {
    const img = event.target;
    if (!(img instanceof HTMLImageElement) || img.dataset.photo === undefined || !img.parentElement) return;
    img.parentElement.toggleAttribute("data-lost", is);
    if (!is || retried.has(img)) return;
    retried.add(img);
    setTimeout(() => img.isConnected && (img.src = img.src), 3000 + Math.random() * 4000);
  };
  document.addEventListener("error", lost(true), true);
  document.addEventListener("load", lost(false), true);
};

// A finger or a mouse that holds the picture keeps it outside the stage too.
const holdPointers = () => {
  document.addEventListener("pointerdown", (event) => {
    const stage = event.target instanceof Element && event.target.closest("[data-holds-pointer]");
    if (stage) stage.setPointerCapture(event.pointerId);
  });
};
