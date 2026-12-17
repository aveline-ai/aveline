# The design system

Dark only, in Aveline v1's palette (the owner's decision 15: "just do dark
mode only like aveline, keep it easier to code"): v1's near-black grounds
(sidebar `#070707` < page `#0F1010` < card `#171718`), its text greys, its
calm blue for primary actions, links and focus, its attention amber for
the agent in the chat. IBM Plex Sans (self-hosted, OFL).

## Tokens (`assets/css/parts/01-tokens.css`)

The one place a colour, size, radius, shadow, layer or duration is
written as a value. One set: no light half, no `light-dark()`, no
`data-theme`, no scheme cookie, no toggle.

1. **Primitives**: v1's values by name (`--ink-bg`, `--ink-card`,
   `--paper`, `--paper-secondary`, `--hue-blue`, `--hue-amber`), and the
   few the chat needs that v1 never had (a press, a hint, a strong ink, a
   green, a soft red for words, the six people's colours). Only the tokens
   file names them.
2. **Semantic tokens**: what a value is for (`--surface-page`,
   `--surface-raised`, `--fg`, `--fg-muted`, `--border`, `--focus-ring`,
   `--link`, `--fg-error`, ...), one value each. The chat's sheet
   (05-workspace) reads the Workshop's token names, all defined here:
   `--accent` (the agent: its avatar and chip, Ship it, Needs you; v1's
   amber), `--notice`, `--danger`, `--warning`, `--warning-fg`,
   `--success-fg`, `--success-soft`, `--info-soft` (your own words: v1's
   accent dim), `--person-0`..`5` with `--fg-on-person`, `--fg-secondary`,
   `--fg-on-accent`, `--fg-on-notice`, `--fg-on-danger`, `--border-bold`,
   `--surface-scrim-soft`, `--skeleton`, `--code-bg`, `--code-fg`. 
3. **Scales**: type (`--fs-xs`..`--fs-3xl`), space (`--space-*`), radii
   (`--round-*`), elevation (`--elev-1`, `--elev-card`, `--elev-pop`,
   `--elev-raised`, `--elev-float`, `--elev-sheet`), layers (`--z-*`),
   motion (`--motion-*`), faces (`--family-text`, `--family-pixel` for the
   chat's tiny AGENT, PERSON, SHIP and LIVE chips).

## The checks (`test/aveline_web/design_tokens_test.exs`)

- every part under `assets/css/parts/` is imported by `app.css` and opens
  with its anchor (`========== <area>`) once;
- no part but the tokens writes a colour literal or names a primitive;
- one scheme: nothing in the sheet, the Elm, the JS or the shell chooses
  one (`light-dark(`, `data-theme`, `data-scheme`, `prefers-color-scheme`);
- contrast (WCAG 2.2) for the pairs that carry words: body text 7 to 1 on
  its grounds; muted, hint, link, error, success and warning words 4.5;
  the agent's chip, notices, an initial on each of the six people's colours
  4.5; the primary button's
  bold white label on v1's blue and the bell's count 3 (v1's choice of
  blue gives 3.7 to 1: large or bold text only);
- every custom property a part reads is defined by a part;
- no Elm file writes a colour, and nothing draws a tooltip but `data-tip`.

`test/aveline_web/bundle_names_test.exs` checks the built bundles carry
none of the Workshop's old names (`workshop-`, `ws-`, `workshop:`).

## The parts

`00-preamble`, `01-tokens`, `02-base` (the document, fonts, the frame's
sizes: `--bar-h`, `--slim-h`, and a section's frame: `--rail-w`, the
rail's width, which the top bar's row starts at, and `--head-h`, the one
height of the rail's head and the content's), `03-shell` (the plain bar, its menus, tips,
and a workspace's frame: its top bar, the phone's slim bar and drawer), `04-signin` (the dialog, the form, the win:
ermwut's), `05-workspace` (a workspace's page and the bell: the
Workshop's sheet at 0.15.0, renamed `ws-`/`workshop-` -> `av-` by one
scripted pass, the page's root `.av-chat`), `06-pages` (home, new
workspace), `07-person` (a person's picture, the agent's mark, the photo
dialog). Class prefixes: `av-` (Aveline's own and the chat's), `fm-`
(form pieces), `si-`/`un-`/`lg-`/`dlg-` (sign-in, kept from ermwut), `ph-` (the photo
dialog). A new
class is grepped against the others first: the lift renamed the
skeleton's `av-card`, `av-empty`, `av-badge`, `av-form` and `av-icon-btn`
(now `av-place`, `av-blank`, `av-role-tag`, `av-new-form`, `av-bar-btn`)
because the chat's sheet has classes of those names.

## People and agents

A person is a rounded square (`.av-av.is-person`, drawn by `Ui.Person`
alone): their photo, or their initial, light, on one of six muted
colours (`--person-0`..`5`) that sit quietly on the dark ground beside
photos. An agent is a round mark in the agent's amber (`.is-agent`). The
two shapes are never swapped: the shape says who is a person before any
word is read. In the chat a person is 24px, beside the name (the owner's
pick). The radius grows with the size (4 to 20px, 6 at 24, 8 to 40, 14 at
96); nothing is drawn around it.

A person's card (`.av-person-card`, 264px) is a floating surface like a
menu's, the photo as wide as it; on a phone a sheet (`--z-sheet`) with the
photo at 128 beside the words. Under a mouse and pressed it is the same card
(docs/client.md).

Online is a filled dot in `--success-fg` over a picture's lower right
corner: 6px on 18, 7 on 20, 8 on 24, 10 on 32 and 34, 11 on 40, 18 on 96,
ringed by a gap cut out of the picture. Away has no mark.

## Overlays

Every overlay over the page (a `Ui.Dialog` call, a class that is
`position: fixed; inset: 0`) is in one catalogue,
`AvelineWeb.Overlays.sites/0` (`test_support/overlays.ex`), with what
opens it; `test/aveline_web/overlays_test.exs` fails on one not listed.
None opens by itself.

## Rules

Phone first: 390 and 320 portrait and 844x390 landscape, dark. Nothing moves
when a control changes: fixed heights, reserved widths, an error line
always laid out, menus and dialogs that float, held places while who is
reading is not known. What filters a list stays in sight: outside its
scroller, wrapping, never a strip that scrolls sideways (Docs' `.av-on`).

A section whose rail's head holds an action that is not what the section
is for (Skills is for reading; its Sync only asks) uses the quiet button
(`av-btn-secondary`), not the primary one. A control that gives way to words (Skills' Sync, while a request waits:
"Asked 2 min ago by bo: waiting for the deployer") does it inside a box
whose size the frame already fixes (the rail's head), on the line that
is always laid out there for what was said; the words are clamped to the
box, never the box grown to the words. A rail's foot (Skills' last sync)
is one fixed line under the rows, cut with an ellipsis.

A pane that scrolls inside a full-screen layer (the viewer's stage, at
full width) scrolls by the browser, draws no scrollbar of the browser's
(it takes width on one system and shows nothing on another) and says
where it is with a thin thumb the layer draws over it
(`.av-viewer-pos`); it takes the focus, with a name, so the keys reach
it. What floats over its ends is cleared by room at the ends of what
scrolls, not by moving the floating thing.

A large choice with a small one beside it (a review's dock: pick the
whole variant, or just this page) is one filled, bordered button in two
lines, what it does and how much that is, and one plain one; the filled
one says its part-way state with a dash in its ring and the count in its
second line (`.av-pick-circle`, `.av-pick-whole`: a ring, a check, a
dash, never colour alone). Both are one box in every state, and a name
someone else wrote is cut inside it. Where the two would do the same thing
the small one is not offered and its room stays.

A name that has to hold still while what is under it changes (a mock
grid's variant, in the viewer's bar) has room for the longest it will
hold, decided once for the set, not for the one on show.

What floats over a person's content on a phone and is mostly looked at
(the grid's mini-map) is drawn small there and opens to a finger's size
by a tap; a control too small to press is never left as a control.

The skeleton is sized once: a number that two parts of the page must
agree on (the rail's width for the frame and the top bar; the head's
height for the rail and the content) is one custom property both read,
never two values that happen to match. The smokes measure it
(`playwright/lib/frame.js`; docs/testing.md).
