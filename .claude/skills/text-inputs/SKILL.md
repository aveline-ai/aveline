---
name: text-inputs
description: Use when adding, changing or reviewing any box a person types in (an input, a textarea, a search box, a form field) in the Elm client. Covers using the shared parts Ui.Field and Ui.TextArea instead of a hand-written input, choosing the kind of words, and the phone checklist. Not for buttons, pickers, checkboxes or file inputs (use frontend-components), or for the composer's own rules.
---

# Text inputs

The failure this prevents: a box that is fine at a desk and bad on a
phone. Type under 16 px, so iOS zooms the page when it takes the caret.
A box 17 px high that a thumb misses. SQL that the keyboard capitalises
and corrects. A box the keyboard covers while it is typed in. Each comes
from writing `Html.input` or `Html.textarea` by hand.

The rules, the parts and the table of kinds are `docs/client.md`, "Text
fields". Read that first. This skill is the order of work.

## 1. Never hand-roll a text box

- One line: `Ui.Field.view`.
- Many lines: `Ui.TextArea.view`, with `Fills` (it takes the room its
  place gives it) or `Grows { from }` (it grows with its words, then
  scrolls inside itself; its cap is the look's `max-height`).

Both take one record: the `id`, the `kind`, how it is `named`, the
`look` (the classes that draw it), the `value`, `onInput`, and `attrs`
for anything else (a placeholder, a `maxlength`).

A new `Html.input` or `Html.textarea` for text in a pull request is a
finding. So is a part with its checklist worked around in `attrs`.

## 2. Choose the kind by what is typed

| kind | for | the keyboard |
|---|---|---|
| `Words` | prose: a message, a note, a reason | sentences capitalised, corrections on |
| `Name` | a name or a title | as typed, no capitals added, no corrections |
| `Search` | a search box | the search key, nothing capitalised or corrected |
| `Email` | an email address | the @ keys, completed as an email |
| `Code` | SQL, code, a slug, a key | exactly what is typed |
| `Url` | a web or database address | the address keys, exactly what is typed |
| `Number` | digits | the digit pad |

If none fits, say so in the pull request and add a kind to `Ui.Field`
with its test (`assets/tests/TextFieldTest.elm`); do not pass the
attributes by hand.

## 3. The checklist

The parts carry these; check them anyway on what you built.

1. Type is 16 px or more on a phone: under 700 wide, or under a finger
   (a phone on its side, a tablet). No zoom on focus in iOS.
2. What a finger meets is 44 px high or more.
3. It has a name: a label drawn for its `id`, or `Aria "..."`. A
   placeholder is not a name.
4. The keyboard fits the words: the kind sets `inputmode`,
   `enterkeyhint`, `autocapitalize`, `autocorrect`, `autocomplete` and
   `spellcheck`.
5. Focus is visible, from the tokens (`--focus-ring`, or the look's own
   border change).
6. A box of many lines grows to a cap, then scrolls inside itself; it
   never pushes the buttons beside it under the keyboard.
7. Nothing moves when it takes the caret, and the page does not scroll
   sideways.
8. With the keyboard up, the line being typed is over the keyboard and
   nothing lies over it; a reader who scrolled away by hand is not
   pulled back until they type.
9. A box at the bottom of the screen keeps clear of the home indicator
   (`env(safe-area-inset-bottom)`) and sits on the keyboard, not under.
10. At a desk with a mouse it is drawn exactly as before.

## 4. Prove it

- In a smoke, `fieldOk(page, selector, { visible })`
  (`playwright/lib/browser.js`) at 390 (330 px in view) and at 320 (250
  px in view), on a page with `hasTouch`: it answers with what is wrong,
  in words. Assert that it answers nothing.
- An Elm test only if you added a kind or a rule.
- A still at 390 with the keyboard's room taken, before and after.

## 5. What is not on the parts yet

The composer and the mock viewer's note keep the same rules with code of
their own (`Workspace.Composer`, `Workspace.Review`) and move onto the
parts later. `docs/client.md`, "Text fields", lists every box and where
it stands. Moving one is a change of its own: keep its look, and prove
the desk unchanged.
