# Vendor notes: frontend-components

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/frontend-components/`,
MIT, Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the
folder above). Rewritten for this repository.

## Through the Workshop: third-party sources

Verbatim quotes, whose notices travel in `LICENSE-upstream.txt` (the
Workshop's file, byte for byte):

| Quote | Source | Licence | Still in this SKILL.md |
|---|---|---|---|
| "Loading buttons show spinner and keep original label." | vercel-labs/web-interface-guidelines `AGENTS.md` @ 434b7f91364665f2f733b310ec54809bf8f37937 | MIT, Copyright (c) 2025 Vercel Labs | yes (section 5) |
| "Skeletons mirror final content to avoid layout shift." | same file | same | yes (section 6) |
| "`className` for layout, not styling." | shadcn-ui/ui `skills/shadcn/SKILL.md` @ c1ead5c92572ce6e95dc7bb3221feaf2b3aa59a7 | MIT, Copyright (c) 2023 shadcn | **no**: dropped in this port |

`LICENSE-upstream.txt`'s preamble still says the skill quotes three
lines; it now quotes two. The file was left untouched so the notices
stay verbatim; the shadcn notice is carried though nothing of that work
is quoted any more, which the MIT licence permits.

Ideas restated by the Workshop, no wording copied (its `VENDOR.md` has
the full list with commits): shadcn-ui/ui (MIT), vercel-labs
web-interface-guidelines (MIT), addyosmani/web-quality-skills (MIT,
Copyright (c) 2026 Addy Osmani), NoRedInk/noredink-ui (BSD-3-Clause),
jfmengels/elm-review and rule packages (BSD-3-Clause),
AndyOGo/stylelint-declaration-strict-value (MIT), the Tailwind CSS
docs, web.dev's CLS article, bitovi/ai-enablement-prompts (MIT: the
inventory table), mwillbanks/agent-skills (Apache-2.0: the decide
order), anthropics/skills frontend-design (Apache-2.0), the Storybook
AI docs.

## What changed in this port

- Dropped: the compiled `Ui.Button` option-list example (this
  repository has no such module: its buttons are the classes
  `av-btn-primary` and `av-btn-secondary`), the gallery (there is
  none), light and dark (one scheme), the elm-review rules
  (`NoFunctionOutsideOfModules`, `NoDeprecated`: no elm-review here),
  the stylelint rule, the CLS note.
- Second pass (the same day): the table of the pieces that exist was
  replaced by where the pieces are and two commands that list them, so
  the skill names no module that can be renamed under it.
- Added: the rules of
  `docs/design-system.md` ("a control that gives way to words", the
  skeleton sized once), the checks that exist
  (`design_tokens_test.exs`, the overlays catalogue,
  `bundle_names_test.exs`), `stableBox` and `frameHolds`.

## Checked against this repository (v2 at a20d4a3)

- The two listing commands were run: 37 modules under
  `assets/src/Ui/` and `assets/src/Workspace/`, 606 `av-` classes in
  `assets/css/parts/`. `docs/client.md` heads a section with each
  shared piece's module name.
- `.av-btn-primary`, `.av-btn-secondary` and their `:focus-visible`
  rule with `--focus-ring`: `assets/css/parts/05-workspace.css`.
- `data-tip` and `assets/js/tips.js`; the token test's six tests by
  name; `test_support/overlays.ex` and
  `test/aveline_web/overlays_test.exs`.
- The sizes for stills: `AGENTS.md`, "UI". 1280 for the frame:
  `docs/testing.md`, "The skeleton".

## Not verified

- Section 4's list of states and section 6's techniques (one grid cell
  for both labels, transparent borders, `tabular-nums`) are general
  practice from the Workshop's sources; whether every existing piece
  here follows each was not audited.
- "A dialog ... gives focus back to what opened it" is stated as what a
  dialog must do. It was verified for the drawer (`Ui.Chrome`), not for
  every `Ui.Dialog` caller.
- "Prefer 44 by 44 on a phone" is a preference (WCAG 2.5.5 is AAA).
