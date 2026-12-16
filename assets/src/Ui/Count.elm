module Ui.Count exposing (badge, capped, words)

{-| How many are unread, wherever the app says it: the bell, and a
workspace's row in the switcher. One look (`.av-count`), one cap, one way to
say it to a screen reader.
-}

import Html exposing (Attribute, Html)
import Html.Attributes exposing (attribute, class)


{-| The number as drawn: nothing at 0, "9+" past nine.
-}
capped : Int -> Maybe String
capped n =
    if n > 9 then
        Just "9+"

    else if n > 0 then
        Just (String.fromInt n)

    else
        Nothing


{-| The same to a screen reader, whole: "Notifications, 12 new".
-}
words : String -> Int -> String
words what n =
    if n > 0 then
        what ++ ", " ++ String.fromInt n ++ " new"

    else
        what


{-| The badge, nothing at 0; unread out, since its owner's name says it
(`words`).
-}
badge : List (Attribute msg) -> Int -> Html msg
badge attributes n =
    case capped n of
        Just number ->
            Html.span (class "av-count" :: attribute "aria-hidden" "true" :: attributes) [ Html.text number ]

        Nothing ->
            Html.text ""
