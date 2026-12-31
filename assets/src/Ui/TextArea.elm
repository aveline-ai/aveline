module Ui.TextArea exposing (Config, Grow(..), rows, view)

{-| A text box of many lines, the shared part (docs/client.md, "Text
fields"): `Ui.Field`'s rules (16 px type under 700 wide, a name, the
keyboard its kind of words needs), and how tall it is:

  - `Fills`: it takes the room its place gives it and scrolls inside
    itself (a doc's text, a query's SQL);
  - `Grows`: it starts at `from` lines and grows with its words to `cap`
    lines, then scrolls inside itself, so it never pushes the page's
    buttons under a keyboard.

On a phone, when the keyboard comes up under a box that has the caret,
`workspace.js` brings the box back into view (`.av-area`, `.av-field`).

-}

import Html exposing (Attribute, Html)
import Html.Attributes as A
import Html.Events as E
import Ui.Field as Field


type Grow
    = Fills
    | Grows { from : Int, cap : Int }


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


{-| How many lines the box is drawn with: its words' own lines, no fewer
than `from` and no more than `cap`. (Where the browser sizes a box by its
content, `field-sizing`, wrapped lines count too and the sheet's
`max-height` is the cap; this is the same rule for a browser that does
not.) A box that fills its place has no lines of its own.
-}
rows : Grow -> String -> Maybe Int
rows grow value =
    case grow of
        Fills ->
            Nothing

        Grows { from, cap } ->
            Just (clamp (max 1 from) (max (max 1 from) cap) (List.length (String.lines value)))


view : Config msg -> Html msg
view config =
    Html.textarea
        (A.id config.id
            :: A.class
                ("av-area "
                    ++ (case config.grow of
                            Fills ->
                                "is-filling "

                            Grows _ ->
                                "is-growing "
                       )
                    ++ config.look
                )
            :: A.value config.value
            :: E.onInput config.onInput
            :: (rows config.grow config.value |> Maybe.map (\n -> [ A.rows n ]) |> Maybe.withDefault [])
            ++ List.map (\( name, value ) -> A.attribute name value) (Field.hints config.kind ++ Field.named config.named)
            ++ config.attrs
        )
        []
