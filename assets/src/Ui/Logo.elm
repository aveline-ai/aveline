module Ui.Logo exposing (Size(..), view)

{-| A workspace's small square tile, wherever a workspace is shown (the
switcher and its menu, the phone's slim bar, home's list, the settings):
its logo when it has one (`Session.logoUrl`), else Aveline's mark. The box
is a fixed square whatever is in it, or nothing yet, so nothing moves as
an image loads; an image that fails to load falls back to the mark
(`data-fallback`, `assets/js/app.js`). Each logo is an image of its own
(keyed by its address), so one never shows as another while it loads.
-}

import Html exposing (Html)
import Html.Attributes exposing (alt, attribute, class, height, src, width)
import Html.Keyed as Keyed
import Session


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


{-| Aveline's mark: what stands in for a workspace with no logo.
-}
fallback : String
fallback =
    "/favicon.svg"
