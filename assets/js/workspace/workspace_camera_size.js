// The Workspace camera's numbers (docs/client.md): a
// screenshot from the clipboard is kept as it is when it fits the
// Workspace's upload checks (`workspace/image`: 12,000 px a side, 40 million
// pixels; 6 MB a file), else drawn down until it does. Pure, so a test
// can check them in Node.

// The upload's own cap is 6,000,000 bytes (`Workspace.Page.attach`); a
// redrawn screenshot stays a margin under it.
export const MAX_BYTES = 5_500_000;
// The most pixels a canvas may hold on iOS Safari (4096 x 4096): past it,
// a redraw would draw nothing at all.
export const MAX_CANVAS_PIXELS = 16_777_216;
// The Workspace's own caps (`workspace/image.max_side`, `max_pixels`).
export const MAX_SIDE = 12_000;
export const MAX_PIXELS = 40_000_000;

// How long a read may wait on the device (iOS's Paste callout) before the
// camera says so; a new tap starts a new read meanwhile.
export const READ_TIMEOUT_MS = 10000;

// The picture type to take from one clipboard item: the ones the Workspace
// keeps as they are first, else any other picture the browser may decode
// (TIFF from a Mac, HEIC or AVIF from Photos, BMP), redrawn as a PNG.
// Never SVG (a document, not a picture).
export const pickImageType = (types) => {
  for (const t of ["image/png", "image/jpeg", "image/webp", "image/gif"]) if (types.includes(t)) return t;
  return types.find((t) => /^image\//i.test(t) && !/svg/i.test(t)) || null;
};

// The first <img> in copied HTML whose source is a data: URL of a picture
// (a picture copied from a page or a chat): its URL, else null.
export const imageFromHtml = (html) => {
  const m = /<img\b[^>]*\bsrc\s*=\s*(["'])(data:image\/(?!svg)[a-z0-9.+-]+;base64,[a-z0-9+/=\s]+)\1/i.exec(html || "");
  return m ? m[2].replace(/\s+/g, "") : null;
};

// Why a read was refused, from the error: the page not in focus (a click
// that only brought the window forward; Chrome's "Document is not
// focused"), else refused (no permission, the callout dismissed).
export const readReason = (name, message, focused) =>
  focused === false || /focus/i.test(message || "") ? "unfocused" : "refused";

// A JPEG's quality, tried in order until a redrawn screenshot fits.
export const JPEG_QUALITIES = [0.9, 0.8, 0.65];

// The scale a screenshot of `width` x `height` pixels is drawn down to so
// it fits every cap (1: kept as it is).
export const fitScale = (width, height) => {
  const w = Math.max(1, width || 1);
  const h = Math.max(1, height || 1);
  const pixels = Math.min(MAX_CANVAS_PIXELS, MAX_PIXELS);
  return Math.min(1, Math.sqrt(pixels / (w * h)), MAX_SIDE / Math.max(w, h));
};

// The file's name: when it was taken, nothing else.
export const fileName = (date, type) => {
  const pad = (n) => String(n).padStart(2, "0");
  const stamp = `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}-${pad(date.getHours())}${pad(date.getMinutes())}${pad(date.getSeconds())}`;
  return `screenshot-${stamp}.${type === "jpeg" ? "jpg" : type === "webp" ? "webp" : "png"}`;
};
