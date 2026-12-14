---
name: accessibility
description: Use when building or reviewing web UI markup, controls, focus, colour contrast, motion, forms or dialogs for accessibility (WCAG 2.2 AA) in the Elm client or the shell. Not for backend, data or API work, or for native mobile apps.
---

# Accessibility for web UIs

Apply these checks to any markup you write or review, in this order.
Target WCAG 2.2 Level AA; items marked AAA are optional unless the owner
asks for them. Automated checks find only part of the problems: after
the suite, still do the keyboard and narrow-screen checks by hand.

What this repo already decides, and where: colours and their contrast
pairs (`assets/css/parts/01-tokens.css`, checked by
`test/aveline_web/design_tokens_test.exs`); tooltips (`data-tip`, never
`title`); the one dialog (`Ui.Dialog`); phone-first stills at 390, 320
and 844x390 (`AGENTS.md`, "UI"; `docs/design-system.md`). Use those
rather than inventing your own.

## 1. Semantics first

- Native element before ARIA: `<button>` for actions, `<a href>` for
  navigation, `<input>`, `<select>`, `<textarea>`, `<label>`, `<table>`,
  `<details>`. They bring focus, keyboard activation and role.
- A link that only runs script is a button; a button that changes the
  URL is a link (new-tab and middle-click must work). In Elm: `Html.a`
  with an `href` built from a route, and `Html.button` with `type_
  "button"`.
- One `<h1>` per view, then `h2`..`h6` by structure, never skipping a
  level for size. Landmarks: `<header>`, `<nav>`, one `<main>`,
  `<footer>`; label repeated ones (`<nav aria-label="Main">`).
- Set `<html lang>` and a `<title>` naming the current view; this is a
  single-page app, so the title changes on every route change
  (2.4.2, A).
- Do not convey meaning by colour alone (1.4.1, A): add text or a named
  icon. (A person and an agent never look alike here: the chip says
  AGENT or PERSON in words.)

## 2. Accessible names

- Every control has a name (4.1.2, A). Icon-only buttons get
  `aria-label` or visually hidden text (the sheet's `sr-only` class);
  the icon gets `aria-hidden="true"`:
  `<button type="button" aria-label="Close"><svg aria-hidden="true">...</svg></button>`.
- The name contains the visible label text, ideally first (2.5.3, A):
  a button showing "Send" is not named "Submit".
- Meaningful `<img>` gets `alt` saying what it conveys; decorative ones
  `alt=""` (1.1.1, A). A meaningful inline SVG gets `role="img"` and
  `aria-label`; a decorative one `aria-hidden="true"`.
- Link text makes sense on its own or in its sentence; never "click
  here".

## 3. Keyboard

- Everything a pointer can do, the keyboard can do (2.1.1, A). Tab
  through the whole view; every control is reachable and activates.
- No keyboard trap (2.1.2, A): focus can always leave with Tab,
  Shift+Tab or Escape. Escape closes menus, popovers and dialogs and
  returns focus to the control that opened them (the drawer does this:
  `Ui.Chrome`).
- Focus order follows reading order (2.4.3, A): fix the DOM order. Only
  `tabindex="0"` (focusable) and `tabindex="-1"` (script-focusable).
- Composite widgets (tabs, menus, listboxes) follow the ARIA Authoring
  Practices keyboard pattern (one Tab stop, arrows inside); if you
  cannot build the full pattern, use simpler native controls.
- Single-key shortcuts can be turned off or remapped, or only act while
  their control has focus (2.1.4, A).

## 4. Visible, unobscured focus

- Every focusable element shows a visible indicator (2.4.7, AA). Style
  `:focus-visible` with the `--focus-ring` token; use `:focus-within`
  for compound controls. The indicator contrasts 3:1 with adjacent
  colours (1.4.11, AA).
- A focused element is never entirely hidden by the bar, a sticky head
  or an overlay you wrote (2.4.11 Focus Not Obscured (Minimum), AA);
  reserve the space with `scroll-padding` on the scrolling box.
- 2.4.12 (no part hidden) and 2.4.13 Focus Appearance are AAA.

## 5. Colour contrast

- Text 4.5:1 against its background (1.4.3, AA). Large text 3:1: at
  least 18pt (about 24 CSS px) or 14pt bold (about 18.5 CSS px). Do not
  round: 4.49:1 fails.
- UI components and meaningful graphics (input borders, icons, focus
  rings, chart marks, a toggle's on state): 3:1 against adjacent
  colours (1.4.11, AA). Inactive (disabled) controls are exempt.
- Check every state (hover, pressed, selected, error). There is one
  scheme, dark.
- This repo asks for more than AA where words are read: the pairs and
  their ratios are in `docs/design-system.md`, "The checks", and a new
  pair that carries words gets its row in the test. AAA (1.4.6) is 7:1
  and 4.5:1.

## 6. Target size (phone first)

- Pointer targets are at least 24 by 24 CSS px (WCAG 2.2 AA, 2.5.8);
  prefer 44 by 44 on touch-first screens. An undersized target passes
  if a 24 CSS px circle centred on it intersects no other target and no
  other undersized target's circle. Other exceptions: an equivalent
  passing control on the page, links inside a sentence, unmodified
  browser controls, essential presentation.
- 44x44 CSS px is 2.5.5 (AAA); prefer it for primary controls on
  phones.
- A checkbox or radio and its label share one hit target (wrap the
  input in the `<label>`); nothing that looks tappable is dead.

## 7. Forms and errors

- Every input has a visible `<label for>` or wrapping `<label>` (3.3.2,
  A). A placeholder is not a label.
- Link hints and errors with `aria-describedby`; mark the invalid field
  `aria-invalid="true"`. Describe errors in text next to the field
  (3.3.1, A) with the fix when known (3.3.3, AA). On submit, move focus
  to the first invalid field or an error summary.
- The line an error appears on is always laid out, so nothing moves
  when it fills (`AGENTS.md`, "UI").
- Personal-data fields carry an `autocomplete` token (1.3.5, AA):
  `email`, `name`, `username`, `one-time-code`. Use the right `type`
  and `inputmode`.
- Never block paste or typing; validate and explain instead.

```html
<label for="email">Email</label>
<input id="email" name="email" type="email" autocomplete="email"
       aria-invalid="true" aria-describedby="email-hint email-err">
<p id="email-hint">We send the sign-in link here.</p>
<p id="email-err">Enter an address like name@example.com.</p>
```

## 8. Status messages and live regions

- Results, progress and errors that appear without moving focus are
  announced (4.1.3, AA): `role="status"` (implicit `aria-live="polite"`)
  for most, `role="alert"` (implicit assertive) only for urgent errors.
- The region is in the DOM, empty, before its text changes; one
  inserted together with its message is often not announced. Render it
  with the view and change only its text (the always-laid-out line
  above is the same element). Keep messages short.

## 9. Dialogs and overlays

- A dialog here is `Ui.Dialog.view`: `role="dialog"`, `aria-modal`, a
  name (its `label`), a close button, Escape and a tap beside it close
  it. Use it; do not write a second one.
- Any modal needs: a name (a dialog requires one), focus moved inside
  on open (the first sensible control), focus kept inside while it is
  open, Escape to close, and focus returned to the opener on close.
  Check each by keyboard when you add or change one.
- Every overlay is listed in `test_support/overlays.ex` with what opens
  it, and none opens by itself.
- Content shown on hover or focus can be dismissed without moving
  pointer or focus, can itself be hovered, and stays until dismissed
  (1.4.13, AA). Keep essential information out of hover-only tips: a
  `data-tip` repeats or names, it never carries the only copy.

## 10. Motion

- Honour `prefers-reduced-motion: reduce`: drop or shorten
  non-essential movement and large transitions; a short fade may stay.
  The sheet does it both ways (a `reduce` block that removes a
  transition, a `no-preference` block that adds one).
- Letting users disable interaction-triggered motion is 2.3.3 (AAA);
  honouring the preference is still the expected baseline.
- Motion, blinking or auto-updating that lasts over 5 seconds beside
  other content can be paused, stopped or hidden (2.2.2, A). Nothing
  flashes more than three times in any one second (2.3.1, A).

## 11. Zoom and reflow

- Never disable zoom (`user-scalable=no`, `maximum-scale=1`); text
  resizes to 200% without loss (1.4.4, AA).
- At 320 CSS px wide content reflows with no horizontal page scroll
  (1.4.10, AA): the 320 still is this check. Data tables, charts and
  diagrams may scroll in two dimensions; the controls around them may
  not.
- No loss of content or function when a reader enlarges text spacing
  (1.4.12, AA). A tension to check, not a rule of this repo: heights
  here are fixed so that nothing moves (`AGENTS.md`, "UI"), and a fixed
  height is where enlarged spacing clips. Where you fix a box that
  holds words, look at it with the spacing enlarged, and say in the
  pull request what you saw.
- Works in portrait and landscape (1.3.4, AA): the 844x390 still.

## 12. Dragging and gestures

- Anything done by dragging also works with single taps or clicks
  unless dragging is essential (2.5.7, AA): move buttons for a sortable
  list, step buttons beside a slider.
- Pinch, swipe and path gestures have a single-pointer alternative
  (2.5.1, A); actions fire on release, not press (2.5.2, A).

## Do not

- Make a `div` or `span` clickable; use `<button>` or `<a href>`.
- Use a positive `tabindex`.
- Add ARIA where native works (`role="button"` on a `<button>`, a
  `role="checkbox"` div instead of `<input type="checkbox">`).
- Write `outline: none` without a visible `:focus-visible` replacement.
- Use `title` as a control's name or as a tooltip: touch and keyboard
  users never see it, and the token test fails it. A visible label, or
  `data-tip` beside a real name.
- Put `aria-hidden="true"` on anything focusable.

## What this is not

Not the design system and not a rule of this repo beyond what the docs
say: `AGENTS.md` ("UI", "Tooltips", "Colours") and
`docs/design-system.md` win. Which piece to reuse is the
`frontend-components` skill; what is loud is `visual-hierarchy`.
