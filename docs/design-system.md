# The design system

A calm, neutral skeleton (no redesign effort yet): one cool grey family,
ink-on-paper in light and paper-on-ink in dark, one blue for links and
focus, IBM Plex Sans (self-hosted, OFL). Built on ermwut's.

## Tokens (`assets/css/parts/01-tokens.css`)

The one place a colour, size, radius, shadow, layer or duration is
written as a value:

1. **Primitives**: the palette by hue and step (`--grey-600`,
   `--night-800`, `--blue-600`). Only the tokens file names them.
2. **Semantic tokens**: what a value is for (`--surface-page`,
   `--surface-raised`, `--fg`, `--fg-muted`, `--border`, `--focus-ring`,
   `--link`, `--fg-error`, ...). Each colour is written plain (light) and
   again as `light-dark(<light>, <dark>)`; the light halves agree.
3. **Scales**: type (`--fs-*`), space (`--space-*`), radii (`--round-*`),
   elevation (`--elev-*`), layers (`--z-*`), motion (`--motion-*`).

The theme is `<html data-theme>`: `light`, `dark`, or `device` (follows
`prefers-color-scheme`, with no script). The server paints it from the
`avl_scheme` cookie, so the first frame is right; the bar's sun and moon
flip it in one frame (no transition runs), and nothing moves.

## The checks (`test/aveline_web/design_tokens_test.exs`)

- every part under `assets/css/parts/` is imported by `app.css` and opens
  with its anchor (`========== <area>`) once;
- no part but the tokens writes a colour literal or names a primitive;
- every semantic colour's light value is the same in its plain and its
  `light-dark()` form, and every one has both;
- no Elm file writes a colour, and nothing draws a tooltip but `data-tip`.

## The parts

`00-preamble`, `01-tokens`, `02-base` (the document, fonts), `03-shell`
(the bar, its menus, tips), `04-signin` (the dialog, the form, the win:
ermwut's), `05-pages` (home, new workspace, the workspace page). Class
prefixes: `av-` (Aveline's own), `fm-` (form pieces), `si-`/`un-`/`lg-`/
`dlg-` (sign-in, kept from ermwut).

## Rules

Phone first: 390 and 320 portrait and 844x390 landscape. Nothing moves
when a control changes: fixed heights, reserved widths, an error line
always laid out, menus and dialogs that float, held places while who is
reading is not known.
