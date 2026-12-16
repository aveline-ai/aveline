module Ui.Pin exposing (Place(..), toggle)

{-| The reader's own pin, one control everywhere (a thread, a doc, a saved
view): a pushpin, hollow while it is not pinned and full while it is,
saying what a press does ("Pin", "Unpin"). The same box in both, so
nothing moves as it flips.

`Head` sits beside what is open. `Row` floats over a list's row, beside
its link and never in it: quiet until the row is pointed at or focused,
faint but there under a finger, always there while full; the row keeps
`av-pin-room` for it. `MenuRow` is the same on a menu's row, where it is a
menu's item and the arrow keys reach it.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Workspace.Icon as Icon


type Place
    = Head
    | Row
    | MenuRow


{-| `name`: what it pins, where more than one pin is on the page.
-}
toggle : { place : Place, id : String, name : Maybe String, on : Bool, press : msg } -> Html msg
toggle c =
    let
        words =
            if c.on then
                "Unpin"

            else
                "Pin"

        state =
            if c.on then
                "true"

            else
                "false"
    in
    Html.button
        ([ A.type_ "button"
         , class
            (case c.place of
                Head ->
                    "av-icon-btn av-head-pin"

                Row ->
                    "av-pin"

                MenuRow ->
                    "av-pin"
            )
         , classList [ ( "is-on", c.on ) ]
         , id c.id
         , A.attribute "data-tip" words
         , A.attribute "aria-label" (c.name |> Maybe.map (\name -> words ++ " " ++ name) |> Maybe.withDefault words)
         , E.onClick c.press
         ]
            ++ (case c.place of
                    MenuRow ->
                        [ A.attribute "role" "menuitemcheckbox", A.attribute "aria-checked" state, A.attribute "tabindex" "-1" ]

                    Row ->
                        [ A.attribute "aria-pressed" state ]

                    Head ->
                        [ A.attribute "aria-pressed" state ]
               )
        )
        [ Icon.icon
            (if c.on then
                "pin-solid"

             else
                "pin"
            )
            (case c.place of
                Head ->
                    Icon.S20

                Row ->
                    Icon.S16

                MenuRow ->
                    Icon.S16
            )
        ]
