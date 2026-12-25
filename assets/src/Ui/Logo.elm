module Ui.Logo exposing (Size(..), tile, view)

{-| A workspace's small square tile, wherever a workspace is shown (the
switcher and its menu, the phone's slim bar, home's list, the settings):
its logo when it has one (`Session.logoUrl`); else, where the workspace's
name and id are known (`tile`: the bars, the switcher's menu, home's
list), the first letter of its name on one of six colours, by its id, so
two workspaces without a logo can be told apart; else Aveline's mark
(`view`: the settings' panel, which shows the logo there is to set). The box
is a fixed square whatever is in it, or nothing yet, so nothing moves as
an image loads; an image that fails to load falls back to the mark
(`data-fallback`, `assets/js/app.js`). Each logo is an image of its own
(keyed by its address), so one never shows as another while it loads.
-}

import Html exposing (Html)
import Html.Attributes exposing (alt, attribute, class, height, src, width)
import Html.Keyed as Keyed
import Session
import Ui.Person as Person


type Size
    = Small
    | Medium
    | Large


view : Size -> { a | slug : String, logo : Maybe Int } -> Html msg
view size place =
    let
        ( px, sizeClass ) =
            case size of
                Small ->
                    ( 20, "is-20" )

                Medium ->
                    ( 32, "is-32" )

                Large ->
                    ( 64, "is-64" )
    in
    Keyed.node "span"
        [ class ("av-logo " ++ sizeClass), attribute "data-logo" (Maybe.map String.fromInt place.logo |> Maybe.withDefault "none") ]
        [ case Session.logoUrl place of
            Just url ->
                ( url, Html.img [ src url, width px, height px, alt "", class "av-logo-img", attribute "data-fallback" fallback, attribute "decoding" "async" ] [] )

            Nothing ->
                ( fallback, Html.img [ src fallback, width px, height px, alt "", class "av-logo-img is-mark" ] [] )
        ]


{-| A workspace's tile where its name and id are known: its logo, or its
letter on its colour (`Ui.Person`'s six, by the workspace's id alone: the
same for everyone, whatever it is called now). An image that fails to
load still falls back to Aveline's mark.
-}
tile : Size -> { a | slug : String, logo : Maybe Int, name : String, id : String } -> Html msg
tile size place =
    case place.logo of
        Just _ ->
            view size place

        Nothing ->
            Html.span
                [ class ("av-logo is-letter " ++ tileClass size ++ " is-tint-" ++ String.fromInt (Person.hue place.id))
                , attribute "data-logo" "none"
                , attribute "aria-hidden" "true"
                ]
                [ Html.text (Person.initial place.name) ]


tileClass : Size -> String
tileClass size =
    case size of
        Small ->
            "is-20"

        Medium ->
            "is-32"

        Large ->
            "is-64"


{-| Aveline's mark: what stands in for a workspace with no logo.
-}
fallback : String
fallback =
    "/favicon.svg"
