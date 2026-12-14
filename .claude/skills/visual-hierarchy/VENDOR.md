# Vendor notes: visual-hierarchy

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/visual-hierarchy/`,
MIT, Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the
folder above). Kept, lightly edited.

## Through the Workshop: third-party sources

One verbatim quote, kept in section 3:

> "Avoid using multiple default buttons on a single page. Having more
> than one main call to action reduces their impact, and makes it
> harder for users to know what to do next."

From the GOV.UK Design System, Button (alphagov/govuk-design-system @
8ab4698a, `src/components/button/index.md`), whose content is under the
Open Government Licence v3.0, Crown copyright. The OGL asks for an
attribution statement; it is in `LICENSE-upstream.txt` (the Workshop's
file, byte for byte): "Contains public sector information licensed
under the Open Government Licence v3.0."

Ideas restated by the Workshop, no wording copied (its `VENDOR.md`
lists each with its commit): GOV.UK Design System (OGL v3.0), IBM
Carbon (Apache-2.0), material-components/material-web (Apache-2.0),
pbakaus/impeccable (Apache-2.0), anthropics/skills frontend-design
(Apache-2.0), vercel-labs/web-interface-guidelines (MIT, Copyright (c)
2025 Vercel Labs), W3C WCAG 2.2 Understanding 1.4.1 and 1.4.8, Nielsen
Norman Group articles, Apple's Human Interface Guidelines, Baymard
Institute (the last three all rights reserved: paraphrased, nothing
copied). The Workshop notes that the list of justified reasons for a
box, and "long-form text on the surface", are its own synthesis, and
that the one-second and greyscale tests are practitioner techniques
with no primary source.

## What changed in this port

- "Light and dark" removed throughout: one scheme (decision 15).
- The layout is said to be decided (decisions 14 to 17) and the skill
  scoped to what goes inside the frame; the list-detail, empty-pane and
  "where am I" rules now name the frame's own pieces
  (`Ui.TwoPane.empty`, the rail, the back arrow under 1024px).
- Added the repository's rule that a section for reading uses the
  quiet button (`docs/design-system.md`, "Rules").
- The checklist's checkboxes became a plain list (it renders on the
  Skills page). Cross-references name this folder's skills.
- Chips: the examples are this product's (AGENT, PERSON, LIVE).

## Checked against this repository (v2 at a20d4a3)

- Decisions 14 to 17 in `docs/decisions.md` say what the skill says
  they say; under 1024px one pane at a time (`docs/client.md`).
- `--space-*`: `docs/design-system.md`. `--av-doc-measure` is the
  doc page's width (1144px, `docs/client.md`); the words inside are
  capped at `72ch` (`.av-doc .av-md` in
  `assets/css/parts/05-workspace.css`).
- "A section's primary action is in its rail's head": `docs/client.md`,
  "Every section's frame".
- The sizes for stills: `AGENTS.md`, "UI".

## Not verified

- Nothing in sections 1 to 9 is checked by a test here: it is design
  judgement. Where a rule of thumb (three text levels, 45 to 75
  characters, one primary per view) meets an existing screen that
  breaks it, the screen was not audited.
- "Aveline v1's dense, quiet look is the reference for feel" is
  decision 14's sentence, restated.
