// Text fields over a phone's keyboard (`Ui.Field`, `Ui.TextArea`;
// docs/client.md, "Text fields"): the rules, pure, so the smokes can try
// them (playwright/test-docs). `workspace.js` measures and scrolls.

// How far a scroller must move (px, down is positive) so that what is
// being typed is wholly in the band that can be seen: `line` is the
// caret's line (or a one-line field, whole), `band` what is left of its
// scroller between whatever is above it and the keyboard, both
// `{ top, bottom }` in the window's px. 0 when it is already in the band.
// A line taller than the band shows its end: the caret is there.
export const caretShift = (line, band) => {
  if (!(band.bottom > band.top)) return 0;
  if (line.bottom > band.bottom + 0.5) return Math.ceil(line.bottom - band.bottom);
  if (line.top < band.top - 0.5) return Math.min(-Math.ceil(band.top - line.top), Math.floor(band.bottom - line.bottom));
  return 0;
};

// What is brought into the band: the whole box if the band has room for
// it (a one-line field, a short box), else the caret's line alone.
export const brought = (box, line, band) => (box.bottom - box.top <= band.bottom - band.top ? box : line);

// Whether the sheet's keyboard rules are on (`data-keyboard`): a finger's
// device, a keyboard taking room, and the caret in a text field. Never
// for a pinch zoom at a desk, nor for a phone whose bars moved with no
// caret anywhere.
export const keyboardOn = ({ coarse, short, field }) => coarse && short && field;
