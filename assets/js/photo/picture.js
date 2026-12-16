// What a file the reader chose for their photo is, by its first bytes
// (docs/client.md, "A person's photo"): read before anything is decoded,
// so a picture too large to hold is refused for its header alone. Pure, so
// a test can check it in Node.

// The largest file, and the most pixels, opened at all.
export const MAX_BYTES = 20_000_000;
export const MAX_PIXELS = 40_000_000;

// The photo as it is sent (`Aveline.Photos.Rules`): a square this many
// pixels a side, this many bytes at most.
export const SIDE = 512;
export const MAX_SENT = 200_000;

// A JPEG's quality, tried in order until the photo fits.
export const QUALITIES = [0.86, 0.78, 0.7, 0.6, 0.5, 0.4];

// The picture opened is drawn down once to at most this many pixels on its
// shorter side (the closest zoom still has a pixel for every one sent),
// and on its longer side to what any phone's canvas holds.
const WORK_SHORT = SIDE * 4;
const WORK_LONG = 4096;

const text = (bytes, at, n) => String.fromCharCode(...bytes.subarray(at, at + n));
const be16 = (b, at) => (b[at] << 8) | b[at + 1];
const be32 = (b, at) => b[at] * 2 ** 24 + ((b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3]);
const le24 = (b, at) => b[at] | (b[at + 1] << 8) | (b[at + 2] << 16);
const le16 = (b, at) => b[at] | (b[at + 1] << 8);

// {type: "png" | "jpeg" | "webp" | "heic", width, height} (a HEIC's size is
// not looked for: 0 by 0), {type: "jpeg", more: n} when a JPEG's frame is
// past the bytes given and stands n bytes in at the soonest, or null.
export const read = (bytes) => png(bytes) || jpeg(bytes) || webp(bytes) || heic(bytes);

const png = (b) =>
  b.length >= 24 && be32(b, 0) === 0x89504e47 && be32(b, 4) === 0x0d0a1a0a && text(b, 12, 4) === "IHDR"
    ? { type: "png", width: be32(b, 16), height: be32(b, 20) }
    : null;

const jpeg = (b) => {
  if (b.length < 4 || b[0] !== 0xff || b[1] !== 0xd8 || b[2] !== 0xff) return null;
  let at = 2;
  while (at + 9 <= b.length) {
    if (b[at] !== 0xff) return null;
    const marker = b[at + 1];
    if (marker === 0xff) {
      at += 1;
      continue;
    }
    const frame = marker >= 0xc0 && marker <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(marker);
    if (frame) return { type: "jpeg", width: be16(b, at + 7), height: be16(b, at + 5) };
    if (marker === 0xda || marker === 0xd9) return null;
    const length = be16(b, at + 2);
    if (length < 2) return null;
    at += 2 + length;
  }
  return { type: "jpeg", more: at + 9 };
};

const webp = (b) => {
  if (b.length < 30 || text(b, 0, 4) !== "RIFF" || text(b, 8, 4) !== "WEBP") return null;
  const kind = text(b, 12, 4);
  if (kind === "VP8X") return { type: "webp", width: le24(b, 24) + 1, height: le24(b, 27) + 1 };
  if (kind === "VP8 ") return { type: "webp", width: le16(b, 26) & 0x3fff, height: le16(b, 28) & 0x3fff };
  if (kind === "VP8L")
    return { type: "webp", width: (le16(b, 21) & 0x3fff) + 1, height: ((le24(b, 22) >> 6) & 0x3fff) + 1 };
  return null;
};

// HEIC and HEIF, as a phone or a Mac writes them: some browsers draw them.
const heic = (b) =>
  b.length >= 12 && text(b, 4, 4) === "ftyp" && ["heic", "heix", "hevc", "heim", "heis", "mif1", "msf1"].includes(text(b, 8, 4))
    ? { type: "heic", width: 0, height: 0 }
    : null;

// Why a picture of this size is not opened, or null when it is.
export const tooLarge = (width, height) => (width < 1 || height < 1 ? "unreadable" : width * height > MAX_PIXELS ? "pixels" : null);

// What it is drawn down to, to be worked on: its shape kept, never drawn up.
export const workSize = (width, height) => {
  const scale = Math.min(1, WORK_SHORT / Math.min(width, height), WORK_LONG / Math.max(width, height));
  return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
};
