module Workspace.Icon exposing (Size(..), icon)

{-| The Workspace's icons: Heroicons' 24px outline set (MIT, Tailwind Labs),
drawn by `workspace.css` as a mask in the text's colour (`.av-ico`), so the
host needs no icon library. Every icon is decoration: the control it sits
in carries the name (`aria-label`).
-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class)


{-| 12, 16, 20 or 24 pixels square.
-}
type Size
    = S12
    | S16
    | S20
    | S24


icon : String -> Size -> Html msg
icon name size =
    Html.span
        [ class ("av-ico av-ico-" ++ name ++ " " ++ sizeClass size)
        , attribute "aria-hidden" "true"
        ]
        []


sizeClass : Size -> String
sizeClass size =
    case size of
        S12 ->
            "is-12"

        S16 ->
            "is-16"

        S20 ->
            "is-20"

        S24 ->
            "is-24"
