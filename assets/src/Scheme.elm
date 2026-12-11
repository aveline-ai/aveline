module Scheme exposing (Scheme(..), fromString, toString)

{-| The colour scheme: light, dark, or the device's own. Painted by the
server on `<html data-theme>` from the `avl_scheme` cookie before the
first frame, and flipped in place by app.js (`applyScheme`), which keeps
the cookie. The bar's sun and moon pick Light or Dark, the opposite of
what is on screen. Everyone starts on Light.
-}


type Scheme
    = Light
    | Dark
    | Device


fromString : String -> Maybe Scheme
fromString value =
    case value of
        "light" ->
            Just Light

        "dark" ->
            Just Dark

        "device" ->
            Just Device

        _ ->
            Nothing


toString : Scheme -> String
toString scheme =
    case scheme of
        Light ->
            "light"

        Dark ->
            "dark"

        Device ->
            "device"
