---
name: visual-hierarchy
description: Use when designing, changing or reviewing a screen, panel, list, form, empty state or navigation. Covers what the eye hits first, the one primary action, which buttons are loud, what gets a box (rarely), and the glance tests to run on your own screenshots. Not for picking an existing piece or token (use frontend-components) or for accessibility rules (use accessibility).
---

# Visual hierarchy

A person glancing at a screen for one second must know where they are,
what is selected and what to do next. Hierarchy is what makes that true:
a ranked order the eye follows, set by a few deliberate choices and kept
quiet everywhere else. Most screens fail it by too many loud things, too
many boxes, and no clear first action.

The layout itself is decided: one top bar, one two-pane frame for every
section, dark only (`docs/decisions.md`, decisions 14 to 17;
`docs/client.md`; `docs/design-system.md`). Those win over anything
here. This skill is about what goes inside the frame.

## 1. Decide before you lay anything out

Write two lines in the brief or the pull request, before any markup:

- **This screen is for:** one sentence (read a message, compare two
  plans, approve a request). If it needs two, it may be two screens.
- **Its primary action:** one verb phrase (Send, Save changes, Invite
  member), or "none: this screen is for reading".

Then rank what the eye should hit, in order, and design to that order:

1. Where am I: the title, or the selected place in the navigation.
2. The primary action, or the selected item.
3. The content the person came for.
4. Everything else: metadata, secondary actions, help.

If two things compete for rank 1 or 2, demote one.

## 2. Rank with few tools, used sparingly

The tools, from strongest: position (top and leading side first, the
order people read in), size, weight, contrast and colour, space around a
thing. Rules:

- One loud thing per region. Everything around it stays quiet: emphasis
  only works against calm.
- Three text levels, not five: a title, body, and quiet metadata. Two
  adjacent levels must differ enough to tell apart without reading
  them; if they are close, merge them.
- Prefer weight and space to colour; colour alone never carries meaning
  (it must survive greyscale).
- Raise something by quieting its neighbours before making it bigger.
- Alignment says "related"; indentation says "belongs to the item
  above". Use both on purpose, never by accident.

## 3. Buttons and calls to action

- **One primary per view** (a page, a dialog, a card's own actions).
  Most design systems agree; one public design system puts it: "Avoid
  using multiple default buttons on a single page. Having more than one
  main call to action reduces their impact, and makes it harder for
  users to know what to do next."
- **Never two filled buttons side by side.** The second is the quiet
  button, or a text button.
- **The primary button is for what the section is for.** A section for
  reading whose head holds an action uses the quiet button
  (`docs/design-system.md`, "Rules": Skills' Sync).
- **In toolbars, lists and dense rows**, repeated actions are quiet
  (icon or text buttons), or every row shouts.
- **Labels are verbs** naming the outcome ("Save changes", "Invite
  member"), never "OK", "Submit" or a noun alone; the same action keeps
  the same name through a flow.
- **Destructive is never the primary**, even when likely: people press
  the prominent button without reading it. Make it quiet or
  danger-toned, confirm it or offer undo, and never rely on red alone.
- **More than three actions:** keep the main one, put the rest in a
  menu. Many calls to action is a sign to simplify or split the screen
  first.
- **Placement is consistent**: the primary sits where attention already
  is, after the content it acts on, in the same place in every section
  (a section's primary action is in its rail's head).
- Avoid disabled buttons where you can: say what is missing instead.

## 4. Whitespace first; a box only for a reason

Boxes are the most overused tool. A border, card, tinted panel or shadow
is a strong grouping cue: it overrides proximity, adds clutter, and
nested boxes make it impossible to tell which group wins.

- **Group with space and alignment first.** Related things sit closer
  to each other than to anything else; groups are separated by more
  space. Use the spacing scale (`--space-*`) with a clear rhythm, tight
  inside a group and generous between groups, never one gap everywhere.
- **A box must mean something specific**, and you should be able to say
  what: an input or a field; a message or a bubble; a code block; a
  thing awaiting a decision (a card to approve, a dialog); the selected
  row; a set of mixed items that each act as one unit. Decoration is
  not a reason.
- **Never a box inside a box.** If an inner group needs separating, use
  space, a heading or a hairline inside the outer one.
- **Never a small box around a line of metadata** (a date, a count, a
  name). Quiet text beside the thing it describes is enough.
- **Lists are rows, not cards**: rows separated by space or a hairline,
  the selected row marked. Cards suit mixed, browsable items, not a
  list people scan or compare.
- **Long-form text** (a doc, a skill, a long message) sits on the
  surface itself, set like a good document: a capped measure, generous
  line and paragraph spacing, real headings. Not inside a card.
- **Chips only for real tags and states** (a tag, a filter, AGENT or
  PERSON, LIVE). Not for links, not for metadata, not for decoration.

## 5. Navigation, selection and nesting

- **"Where am I" has one consistent place** (the lit section in the
  bar, the lit row in the rail, the content's head) and it is
  unmistakable at a glance: a subtle change is missed.
- **List and detail:** the rail on one side, the picked item beside it,
  the selection lit in the rail while its detail shows. Under 1024px,
  one at a time, with the back arrow.
- **Never an empty pane.** If nothing is picked, the space says what
  goes there and offers the section's action (`Ui.TwoPane.empty`).
- **Nested things look nested**: inside their parent's area, indented
  or aligned under it, never floating beside it as a peer.
- **The same control in the same place** across sections (back, the
  primary action, filters): a person learns it once.
- **Progressive disclosure:** show what most people need; put the rest
  one step away. More than two levels of disclosure gets lost.
- The address reflects the state (the picked item, the section), so a
  link or a reload lands on the same view.

## 6. Empty states

An empty state is the first thing a new person sees: it says what this
place is for, in one short sentence, and offers the action that fills
it. Never a blank area, never a dead end; a second action, if any, is a
quiet link.

## 7. Density and measure

- Body text at the body size of the type scale; lines of about 45 to 75
  characters, never past 80. Cap long text with a measure (a doc's
  words are capped at `72ch` inside the page's `--av-doc-measure`), not
  by boxing it.
- Align to shared edges: nothing placed by eye a few pixels off. Shared
  edges make a screen read as one design (the one line under the rail's
  head and the content's head is the example).
- Dense is fine when the rows are calm: hierarchy, not emptiness, makes
  a dense screen readable. Aveline v1's dense, quiet look is the
  reference for feel.

## 8. The glance tests: run them on your own screenshots

Take stills at 390 and 320 portrait and 844x390 landscape (`AGENTS.md`,
"UI"), and at 1280 wide where the two panes are side by side, with
real-looking data at realistic extremes (the `mocks-first` skill), then:

- **One second:** look away, look for one second. Can you say where you
  are, what is selected and what to do? If not, the rank order failed.
- **Squint or blur:** blur the still. The primary element, then the
  secondary, then the major groups must still be visible in that order.
- **Greyscale:** view it in greys. Every emphasis, state and selection
  must survive without colour.
- **Count the loud things:** filled buttons, bold text, strong colour.
  More than one per region needs a reason.
- **Count the boxes on the screen; justify each or remove it.** Any box
  inside a box, or around a single line, goes.

## 9. Hand it over

Give the reviewer, with the change: the two lines from section 1 (what
the screen is for, its primary action); the stills, with the primary
action named; and which glance test each still passed. A reviewer who
cannot find the primary action in one second has found a fault, not a
taste difference.

## Checklist

- One sentence of purpose and one primary action, written down.
- A rank order, and the screen follows it.
- One filled button per view; destructive never primary; verb labels.
- Three text levels at most; nothing carried by colour alone.
- Grouping by space and alignment; every box justified; no box in a
  box; lists as rows; long text on the surface at a capped measure.
- "Where am I" and the selection unmistakable; no empty pane.
- The empty state says what it is and offers the action.
- One-second, squint and greyscale tests run on real stills.

## Where other things win

- `docs/decisions.md` (14 to 17), `docs/client.md` and
  `docs/design-system.md`: the layout, the frame and the tokens. Never
  invent a new button style or a second frame to get emphasis.
- The `frontend-components` skill: which piece and token to use.
- The `accessibility` skill: contrast ratios, focus, target sizes,
  motion. Hierarchy never trades away a requirement there.
- The `mocks-first` skill: show options before building a layout
  change; use this skill to judge each option.
