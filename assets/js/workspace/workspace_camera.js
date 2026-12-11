// The Workspace's camera (`Workspace.Camera`; docs/client.md):
// a role-holder takes a screenshot with their own device and copies it; a
// tap on the camera in the bar reads it from the clipboard and Elm opens a
// new Workspace thread with it attached. The site never draws or captures
// the page itself. The camera is a touch device's alone (the sheet hides
// it where the main pointer is fine: a desktop drags or pastes instead).
//
// The read starts in the tap's own click handler (a listener here, not a
// hop through Elm), so Safari, which wants `clipboard.read()` called
// inside the gesture, always counts it as one. Only a role-holder's bar has
// the button, so for anyone else nothing here ever runs. The answer goes
// to Elm (`workspaceCameraAnswer`): a File, or why there is none, which the
// hint under the camera says.
//
// The same tolerance serves the composer's paste (`pastedImages`): any
// picture the browser can decode is taken, re-drawn as a PNG when the
// Workspace would not take its type (TIFF, HEIC, AVIF, BMP).
import {
  JPEG_QUALITIES,
  MAX_BYTES,
  READ_TIMEOUT_MS,
  fileName,
  fitScale,
  imageFromHtml,
  pickImageType,
  readReason,
} from "./workspace_camera_size.js";

const wait = (ms) => new Promise((done) => setTimeout(done, ms));

const toBlob = (canvas, type, quality) =>
  new Promise((done) => {
    try {
      canvas.toBlob((blob) => done(blob), type, quality);
    } catch (_) {
      done(null);
    }
  });

// A canvas as a file under MAX_BYTES: a PNG, else a JPEG, else null.
const encode = async (canvas, now) => {
  const png = await toBlob(canvas, "image/png");
  if (png && png.size <= MAX_BYTES) return new File([png], fileName(now, "png"), { type: "image/png" });
  for (const quality of JPEG_QUALITIES) {
    const jpeg = await toBlob(canvas, "image/jpeg", quality);
    if (jpeg && jpeg.size <= MAX_BYTES) return new File([jpeg], fileName(now, "jpeg"), { type: "image/jpeg" });
  }
  return null;
};

const KEPT = ["image/png", "image/jpeg", "image/webp", "image/gif"];

// A picture as the Workspace takes it: as it is when its type is one the
// Workspace takes and it fits the caps, else decoded and drawn again (down
// to the caps) as a PNG. Null when the browser cannot decode it.
export const asUpload = async (blob, type = blob.type) => {
  const now = new Date();
  let bitmap;
  try {
    bitmap = await createImageBitmap(blob);
  } catch (_) {
    return null;
  }
  const scale = fitScale(bitmap.width, bitmap.height);
  if (KEPT.includes(type) && scale >= 1 && blob.size <= MAX_BYTES) {
    bitmap.close?.();
    return new File([blob], fileName(now, type.split("/")[1]), { type });
  }
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.floor(bitmap.width * scale));
  canvas.height = Math.max(1, Math.floor(bitmap.height * scale));
  canvas.getContext("2d").drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  bitmap.close?.();
  return encode(canvas, now);
};

// A data: URL's picture (an <img> in copied HTML).
const fromDataUrl = async (url) => {
  try {
    const blob = await (await fetch(url)).blob();
    return blob.type.startsWith("image/") ? asUpload(blob) : null;
  } catch (_) {
    return null;
  }
};

// The clipboard's picture, from every item and every type on it (a
// picture of any type the browser decodes, else an <img> in copied HTML),
// or why there is none: unsupported, unfocused, refused, timeout, file
// (only a file's name or address: a Finder or Files copy), empty.
export const readClipboardImage = async (read = () => navigator.clipboard.read(), timeoutMs = READ_TIMEOUT_MS) => {
  if (!navigator.clipboard || typeof navigator.clipboard.read !== "function") return { file: null, reason: "unsupported" };
  let items;
  try {
    items = await Promise.race([read(), wait(timeoutMs).then(() => "timeout")]);
  } catch (e) {
    return { file: null, reason: readReason(e && e.name, e && e.message, document.hasFocus()) };
  }
  if (items === "timeout") return { file: null, reason: "timeout" };
  const all = [...(items || [])];
  let sawFile = false;
  for (const item of all) {
    const type = pickImageType(item.types || []);
    if (!type) continue;
    try {
      const file = await asUpload(await item.getType(type), type);
      if (file) return { file, reason: "" };
    } catch (_) {
      // this one cannot be read: the next
    }
  }
  for (const item of all) {
    const types = item.types || [];
    if (types.includes("text/html")) {
      try {
        const url = imageFromHtml(await (await item.getType("text/html")).text());
        const file = url ? await fromDataUrl(url) : null;
        if (file) return { file, reason: "" };
      } catch (_) {
        // no picture in it
      }
    }
    if (types.includes("text/uri-list")) {
      try {
        if (/^file:/im.test(await (await item.getType("text/uri-list")).text())) sawFile = true;
      } catch (_) {
        // not readable
      }
    }
  }
  return { file: null, reason: sawFile ? "file" : "empty" };
};

// The composer's paste (`Workspace.Page`'s `pastedImages` takes PNG, JPEG,
// WebP and GIF files as they are): a picture the Workspace would refuse as
// it is (a Mac's TIFF, Photos' HEIC or AVIF, one past 6 MB) or one only in
// copied HTML (an <img> with a data: URL) is made into one it takes here,
// before Elm sees the paste, and handed over as the files a paste of
// them would have been (`workspaceIn`'s `pasted`).
export const installWorkspacePaste = (send) => {
  document.addEventListener(
    "paste",
    async (event) => {
      const box = event.target instanceof Element ? event.target.closest("#av-input") : null;
      if (!box || !event.clipboardData) return;
      const files = [...(event.clipboardData.files || [])];
      const images = files.filter((f) => /^image\//i.test(f.type) && !/svg/i.test(f.type));
      const odd = images.filter((f) => !KEPT.includes(f.type) || f.size > 6_000_000);
      const url = files.length ? null : imageFromHtml(event.clipboardData.getData("text/html"));
      if (!odd.length && !url) return;
      event.preventDefault();
      event.stopImmediatePropagation();
      const out = [];
      for (const f of images) {
        const kept = KEPT.includes(f.type) && f.size <= 6_000_000 ? f : await asUpload(f, f.type);
        if (kept) out.push(kept);
      }
      if (url) {
        const fromHtml = await fromDataUrl(url);
        if (fromHtml) out.push(fromHtml);
      }
      if (out.length) send({ type: "pasted", payload: out });
    },
    true,
  );
};

// The camera is shown where the main pointer is a finger (`workspace.css`,
// `.av-camera`): the same question, so a hidden one never reads.
const touchFirst = () => !!(window.matchMedia && window.matchMedia("(hover: none) and (pointer: coarse)").matches);

// The theme the reader wears, for the caption: "dark" or "light". By
// default the root's `data-theme`; a host that marks its theme elsewhere
// passes `opts.scheme`.
const rootScheme = () => (document.documentElement.getAttribute("data-theme") === "dark" ? "dark" : "light");

// installWorkspaceCamera(app, opts): the bar's camera (`#nav-camera`).
//   opts.scheme  () => "dark" | "light"
export const installWorkspaceCamera = (app, opts = {}) => {
  if (!app || !app.ports || !app.ports.workspaceCameraAnswer) return;
  const scheme = opts.scheme || rootScheme;
  // Each tap starts a read of its own; only the newest one answers, so a
  // read left hanging (a callout nobody answered) never holds the camera.
  let latest = 0;
  document.addEventListener(
    "click",
    (event) => {
      const button = event.target instanceof Element ? event.target.closest("#nav-camera") : null;
      if (!button || !touchFirst()) return;
      const n = ++latest;
      // Where the reader is, as they tapped (before anything navigates):
      // the path alone (never a query or a fragment), the viewport, the theme.
      const at = {
        path: window.location.pathname,
        width: window.innerWidth,
        height: window.innerHeight,
        scheme: scheme() === "dark" ? "dark" : "light",
      };
      // Called here, inside the click: the gesture is this one.
      readClipboardImage()
        .catch(() => ({ file: null, reason: "refused" }))
        .then((answer) => {
          if (n === latest) app.ports.workspaceCameraAnswer.send({ ...at, ...answer });
        });
    },
    // Bubbling, after the button's own (Elm's) handler: a read that
    // answers at once must find the camera marked busy already, never be
    // undone by it.
    false,
  );
};
