module Ui.TextArea exposing (Config, Grow(..), rows, view)

{-| A text box of many lines, the shared part (docs/client.md, "Text
fields"): `Ui.Field`'s rules (16 px type on a phone, a name, the keyboard
its kind of words needs), and how tall it is:

  - `Fills`: it takes the room its place gives it and scrolls inside
    itself (a doc's text, a query's SQL);
  - `Grows`: it starts at `from` lines and grows with its words, then
    scrolls inside itself. **Its cap is the look's `max-height`**, in the
    sheet, and nothing else: one place decides it.

On a phone, when the keyboard comes up under a box that has the caret,
`workspace.js` brings the line being typed back into view (`.av-area`,
`.av-field`).

-}

import Html exposing (Attribute, Html)
import Html.Attributes as A
import Html.Events as E
import Ui.Field as Field


type Grow
    = Fills
    | Grows { from : Int }


type alias Config msg =
    { id : String
    , kind : Field.Kind
    , named : Field.Named
    , look : String
    , grow : Grow
    , value : String
    , onInput : String -> msg
    , attrs : List (Attribute msg)
    }


{-| How many lines the box is drawn with: its words' own lines, and no
fewer than `from`. (Where the browser sizes a box by its content,
`field-sizing`, wrapped lines count too; this is the same rule for a
browser that does not. Either way the look's `max-height` stops it.) A
box that fills its place has no lines of its own.
-}
rows : Grow -> String -> Maybe Int
rows grow value =
    case grow of
        Fills ->
            Nothing

        Grows { from } ->
            Just (max (max 1 from) (List.length (String.lines value)))


view : Config msg -> Html msg
view config =
    Html.textarea
        (A.id config.id
            :: A.class ("av-area " ++ config.look)
            :: A.value config.value
            :: E.onInput config.onInput
            :: (rows config.grow config.value |> Maybe.map (\n -> [ A.rows n ]) |> Maybe.withDefault [])
            ++ List.map (\( name, value ) -> A.attribute name value) (Field.hints config.kind ++ Field.named config.named)
            ++ config.attrs
        )
        []
