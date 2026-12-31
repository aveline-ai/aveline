# Vendor notes: text-inputs

Written here, 2026-12-31, for this repository. It derives from no other
skill and carries no third-party text: its source is this repository's
own audit of its text boxes on a phone and the parts built from it.

## What it points at

- `docs/client.md`, "Text fields": the rules, the kinds and where each
  box stands. The checklist and the table of kinds are restated here in
  short, at the owner's request (a builder should meet them when the
  skill loads); the doc is the one to follow where they differ, and a
  change to either list needs a change to both.
- `assets/src/Ui/Field.elm`, `assets/src/Ui/TextArea.elm`: the parts.
- `assets/tests/TextFieldTest.elm`: the parts' rules.
- `playwright/lib/browser.js`, `fieldOk`: the smoke helper.

## What was checked

- The names `Ui.Field.view`, `Ui.TextArea.view`, `Fills`, `Grows { from,
  cap }`, `ByLabel`, `Aria`, and the six kinds, against the two modules.
- The table of kinds against `Field.hints` and its tests.
- `fieldOk(page, selector, { visible })` against the helper, and the
  two sizes against the smokes that call it (`playwright/test-docs`,
  `playwright/test-chat`).
- The frontmatter against `test/aveline/skills_frontmatter_test.exs`.

## Not verified

- Points 5, 7 and 9 of the checklist (visible focus, nothing moving on
  focus, the safe area) are not asserted by `fieldOk`: they are checked
  by eye and by the walks of the boxes that sit at the bottom of the
  screen (the composer, the mock viewer's note).
