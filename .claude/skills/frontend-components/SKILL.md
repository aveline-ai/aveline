---
name: frontend-components
description: Use when adding or changing a UI element in the Elm client or its stylesheet (a button, input, dialog, menu, chip, row, tooltip, panel, a section's rail or head). Covers reusing the existing piece, keeping to the semantic tokens, and keeping the layout still when a control changes. Not for what a screen should emphasise (use visual-hierarchy) or for Elm state and decoders (use elm-client).
---

# Frontend components

The failure this prevents: a button with slightly different padding or
hover, a one-off dialog, a literal colour, a row that jumps when a
control changes. Each comes from writing markup before looking.

The rules are `AGENTS.md` ("UI", "Tooltips", "Colours", "CSS/JS") and
`docs/design-system.md`; the pieces are described in `docs/client.md`.
Read those first. This skill is the order of work.

## 1. Inventory: search before you write markup

Search `assets/src/Ui/`, `assets/src/Workspace/` and
`assets/css/parts/` three ways:

- **By role**: each shared module's `exposing` list; the raw element
  behind the role (`Html.button`, `Html.input`, `role="dialog"`);
  synonyms (dialog, sheet, popover, menu; chip, tag, badge; row, card,
  place).
- **By text**: grep a label you saw on screen that looks like what you
  need; the call site names the piece that drew it.
- **By token or class**: grep the sheet for the token the design needs
  (`--surface-raised`, `--border`); the rules using it belong to pieces
  that already look like this.

Write the result down before coding, and put it in the pull request:

| Need | Found | Where | Decision (reuse / variant / compose / new) |
|---|---|---|---|

What exists today, so you look in the right place:

| Role | The piece |
|---|---|
| A section's layout: rail, head, content, empty state | `Ui.TwoPane` (`view`, `head`, `empty`); every section uses it |
| A dialog | `Ui.Dialog.view`: the one frame, named, with its close |
| The top bar, the phone's drawer, the menus | `Ui.Topbar`, `Ui.Drawer`, `Ui.Shell`, state in `Ui.Chrome` |
| A workspace's tile | `Ui.Logo` |
| Moving focus after a draw | `Ui.Focus.after` |
| A primary or a quiet button | classes `av-btn-primary`, `av-btn-secondary` in `assets/css/parts/05-workspace.css` |
| Who did it (a person or an agent, with its chip) | `Workspace.Actor` |
| Time words, icons, Markdown, a message's words | `Workspace.Time`, `Workspace.Icon`, `Workspace.Markdown`, `Workspace.Text` |
| A tooltip | the attribute `data-tip` (`assets/js/tips.js`); never `title` |

## 2. Decide, in this order

1. **Reuse as is** if an existing piece does the job with what it
   takes. If what you would change is taste, not need, reuse it
   unchanged.
2. **Add a variant** to that piece when the role, anatomy and keyboard
   model are the same and it differs along a dimension the system
   already has (tone, emphasis, size, state). Once, in the piece, for
   every caller.
3. **Compose** shared pieces when the need is an arrangement (a dialog
   holding fields and a button row): layout only, no colours, radii or
   type of its own. Used in two places, it moves to a shared module.
4. **A new shared piece** only for a new role, with semantics or a
   keyboard model no piece has. It is born in a shared module with
   sections 3 to 7 done.

Never a one-off inside a page, and never markup copied from another
page. A new section never brings its own frame, and a head never gets
its own height (`docs/client.md`, "Every section's frame"). Split
rather than add a variant when the ARIA role or the keyboard behaviour
would differ.

A new class is grepped against the existing ones first: the sheet's
prefixes and the names already taken are in `docs/design-system.md`,
"The parts".

## 3. Tokens only

- Colours, radii, shadows, type sizes, spacing, layers and durations
  come from the semantic tokens in `assets/css/parts/01-tokens.css`,
  never a literal, a primitive, or an arbitrary utility value
  (`bg-[#...]`, `p-[13px]`). No colour in an Elm view at all.
- One scheme: dark. Nothing chooses a scheme (`docs/decisions.md`,
  decision 15).
- Missing a token? Rule out a near-twin first. Then add a semantic name
  for the role in the tokens file, with its contrast pair in the test
  and a line in `docs/design-system.md`, in the same change.
- A number two parts of the page must agree on (the rail's width, the
  head's height) is one custom property both read, never two values
  that happen to match.

## 4. Every interactive piece defines its states

Default, hover, focus-visible, pressed, disabled, busy, invalid,
selected; for containers, empty and overflowing. States change colour,
shadow or opacity through tokens, never size, and are decided in the
piece, not in a page.

## 5. Accessibility lives in the piece, so pages cannot forget it

- Native element first: a link navigates, a button acts. The accessible
  name is part of what the piece takes (`Ui.Dialog`'s `label`; an
  icon-only control's `aria-label`).
- A visible focus ring on `:focus-visible`, from the `--focus-ring`
  token, never removed.
- A dialog is named, closes on Escape and on a tap beside it, and gives
  focus back to what opened it; a menu floats and closes the same way.
- Pointer targets are at least 24 by 24 CSS px (WCAG 2.2 AA, 2.5.8);
  prefer 44 by 44 on a phone.
- "Loading buttons show spinner and keep original label." Never colour
  alone for a state.

The `accessibility` skill has the full checklist.

## 6. Nothing moves when a control changes

This is a rule of the repo (`AGENTS.md`, "UI"), and the smokes measure
it. How to keep it:

- Fixed height per control. Reserve width for the widest label a
  control can show (both labels in one grid cell, the inactive one
  `visibility: hidden`). A spinner overlays the label, never replaces
  it.
- A control that gives way to words does it inside a box whose size
  the frame already fixes; the words are clamped to the box, never the
  box grown to the words (`docs/design-system.md`, "Rules").
- An error or status line is always laid out, empty until it has
  something to say.
- Same border width in every state (transparent when unused); focus by
  outline or shadow; no font-weight change on hover or selection.
- `tabular-nums` on changing numbers; overlays float, never pushed
  into the flow; animate only `transform` and `opacity`.
- "Skeletons mirror final content to avoid layout shift." A box that
  waits for content (an image, a chart) keeps the size it will have.
- Check it: in a smoke, read the box of the control and its neighbours
  with `stableBox` (`playwright/lib/browser.js`), change the state,
  read again, assert equal.

## 7. Evidence

- Stills at the sizes `AGENTS.md` requires (390 and 320 portrait,
  844x390 landscape) and at 1280 for the frame, before you say a page
  fits. Open each one and look at it.
- For a changed shared piece, before and after of two or three screens
  that use it.
- A section's skeleton is measured by `frameHolds`
  (`playwright/lib/frame.js`); a new section's smoke calls it.

## 8. Enforcement: extend it, never bypass it

These exist; add your piece or token to them:

- **No colour outside the tokens file, no primitive named outside it,
  no undefined custom property, the contrast pairs, no colour in Elm,
  no `title` tip**: `test/aveline_web/design_tokens_test.exs`.
- **Every overlay is catalogued** with what opens it:
  `test_support/overlays.ex`, checked by
  `test/aveline_web/overlays_test.exs`. A new dialog or full-screen
  layer gets its entry in the same change. None opens by itself.
- **No old names in the bundles**:
  `test/aveline_web/bundle_names_test.exs`.

Never loosen a check, add an allowlist entry or rename something to
dodge a rule. If a rule blocks a real need, change the shared piece or
ask the owner.

Never restyle a shared piece from a page (extra classes, a wrapper,
higher specificity, `!important`, an outside `z-index`), never
`@apply`, and never add a second tooltip, dialog or CSS mechanism
beside the one there is.

## What this is not

Not the design system: `docs/design-system.md` is, with `AGENTS.md` for
the rules and `docs/client.md` for the pieces. They win over this
skill. What is loud on a screen and what gets a box is the
`visual-hierarchy` skill's.
