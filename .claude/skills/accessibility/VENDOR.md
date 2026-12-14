# Vendor notes: accessibility

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/accessibility/`, MIT,
Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the folder
above). Kept, lightly edited.

## Through the Workshop: third-party sources

The Workshop's skill adapts two MIT works; their notices travel in
`LICENSE-upstream.txt` (the Workshop's file, byte for byte):

- addyosmani/web-quality-skills, `skills/accessibility/`, commit
  afa8da942115f2961fdbfa80807ea0b232ff6c00, MIT, Copyright (c) 2026
  Addy Osmani.
- vercel-labs/web-interface-guidelines (`command.md`, `README.md`),
  commit 434b7f91364665f2f733b310ec54809bf8f37937, MIT, Copyright (c)
  2025 Vercel Labs.

The Workshop's `VENDOR.md` says nothing was copied verbatim beyond
short, generic technical fragments, and that no WCAG text is quoted:
criterion numbers, levels and thresholds are facts restated (the W3C
Document License does not permit modified copies of the text). It lists
eighteen corrections of the upstream sources against WCAG 2.2, WAI-ARIA
1.2 and MDN (the large-text threshold in points, no rounding of ratios,
2.5.8's exceptions, 2.4.11 versus 2.4.13, live-region timing, and
more). Those corrections are carried here unchanged.

## What changed in this port

- "The host" became this repository's files: the tokens and their
  contrast test, `data-tip`, `Ui.Dialog`, the stills' sizes.
- The two CSS snippets (a `:focus-visible` outline with `currentColor`,
  the visually-hidden declaration list) were dropped: the sheet already
  has a focus ring from `--focus-ring` and an `sr-only` class. Those
  were the fragments the Workshop named as closest to source 1.
- Section 9 no longer says "prefer `<dialog>`": the one dialog here is
  `Ui.Dialog` (`role="dialog"`, `aria-modal`). The requirements for any
  modal are kept as the thing to check.
- "Every theme" became one scheme; the repo's stricter contrast for
  words (7 to 1 for body text) is pointed to, not restated.
- Section 11 names a tension between fixed heights (so that nothing
  moves) and 1.4.12 (text spacing) as something to look at and report.
  It is this port's observation, stated as a check and not as a rule of
  WCAG's wording or of this repository.
- Password `autocomplete` tokens dropped: there are no passwords
  (sign-in is by email).

## Checked against this repository (v2 at a20d4a3)

- `Ui.Dialog.view` sets `role="dialog"`, `aria-modal="true"`,
  `aria-label` and a close button with `aria-label="Close"`
  (`assets/src/Ui/Dialog.elm`); its doc comment says a tap beside it
  and Escape close it.
- `.sr-only` in `assets/css/parts/02-base.css`; `--focus-ring` used on
  `:focus-visible` in the sheet; both `prefers-reduced-motion: reduce`
  and `no-preference` blocks exist in the parts.
- The contrast pairs and ratios: `docs/design-system.md`, "The checks".
- `title` for a tip fails `test/aveline_web/design_tokens_test.exs`.
- The drawer returns focus to its button: `assets/src/Ui/Chrome.elm`.

## Not verified

- Whether `Ui.Dialog` keeps focus inside while open and returns it to
  the opener for every caller: the skill states these as requirements
  to check by keyboard, not as facts.
- Screen-reader behaviour (live-region timing, `role="alert"`) varies
  by browser and assistive technology; the Workshop verified it by
  reading, not on devices, and nor did this port.
- No automated accessibility check exists in the smokes; the skill does
  not claim one.
