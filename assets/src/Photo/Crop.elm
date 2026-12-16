module Photo.Crop exposing (Crop, Hands, Point, Press, drag, encode, free, key, lift, maxZoom, move, place, press, start, zoom, zoomTo)

{-| Which square of a picture becomes the photo. Pure: data in, data out.

A crop is the picture's size and a square on it, in the picture's own
pixels: the whole of what is drawn on the stage, in the previews and in the
file saved comes from it (`place`, `encode`), so they cannot disagree. The
square never leaves the picture, and is at most its shorter side (`zoom` 1)
and at least a quarter of that (`maxZoom`).

A point is a place in the frame, from 0 to 1 across and down, so nothing
here knows how large the frame is on this screen.

-}

import Dict exposing (Dict)
import Json.Encode as E


type alias Crop =
    { width : Float
    , height : Float
    , x : Float
    , y : Float
    , side : Float
    }


type alias Point =
    { x : Float, y : Float }


type alias Press =
    { key : String, shift : Bool }


{-| The fingers (or the mouse) holding the picture, by pointer, each where it
last was.
-}
type alias Hands =
    Dict Int Point


maxZoom : Float
maxZoom =
    4


{-| The largest square there is, in the middle.
-}
start : Float -> Float -> Crop
start width height =
    let
        ( w, h ) =
            ( max 1 width, max 1 height )

        side =
            min w h
    in
    { width = w, height = h, x = (w - side) / 2, y = (h - side) / 2, side = side }


{-| How far in: 1 for the largest square there is.
-}
zoom : Crop -> Float
zoom crop =
    min crop.width crop.height / crop.side


{-| In (or out) to `z`, what is under `at` staying under it.
-}
zoomTo : Float -> Point -> Crop -> Crop
zoomTo z at crop =
    let
        side =
            min crop.width crop.height / clamp 1 maxZoom z
    in
    within { crop | side = side, x = crop.x + at.x * (crop.side - side), y = crop.y + at.y * (crop.side - side) }


{-| The picture moved by that much of the frame: right and down for more than
nothing, as a hand moves it.
-}
move : Point -> Crop -> Crop
move by crop =
    within { crop | x = crop.x - by.x * crop.side, y = crop.y - by.y * crop.side }


within : Crop -> Crop
within crop =
    { crop | x = clamp 0 (crop.width - crop.side) crop.x, y = clamp 0 (crop.height - crop.side) crop.y }


free : Hands
free =
    Dict.empty


press : Int -> Point -> Hands -> Hands
press id at hands =
    if Dict.size hands < 2 || Dict.member id hands then
        Dict.insert id at hands

    else
        -- A third finger holds nothing.
        hands


lift : Int -> Hands -> Hands
lift =
    Dict.remove


{-| A pointer moved. One alone moves the picture; two move it with the point
between them and zoom it by how far apart they are.
-}
drag : Int -> Point -> ( Hands, Crop ) -> ( Hands, Crop )
drag id to ( hands, crop ) =
    case Dict.get id hands of
        Nothing ->
            ( hands, crop )

        Just was ->
            ( Dict.insert id to hands
            , case Dict.values (Dict.remove id hands) of
                other :: _ ->
                    let
                        ( before, after ) =
                            ( middle was other, middle to other )

                        spread =
                            if apart was other > 0.01 then
                                apart to other / apart was other

                            else
                                1
                    in
                    crop |> zoomTo (zoom crop * spread) before |> move (less after before)

                [] ->
                    move (less to was) crop
            )


middle : Point -> Point -> Point
middle a b =
    { x = (a.x + b.x) / 2, y = (a.y + b.y) / 2 }


less : Point -> Point -> Point
less a b =
    { x = a.x - b.x, y = a.y - b.y }


apart : Point -> Point -> Float
apart a b =
    sqrt ((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)


{-| What a key does to it, or Nothing for a key that is not one of these: the
arrows move the picture a twentieth of the frame (with Shift, a hundredth),
`+` and `-` zoom on the middle.
-}
key : Press -> Crop -> Maybe Crop
key pressed crop =
    let
        step =
            if pressed.shift then
                0.01

            else
                0.05

        by z =
            zoomTo (zoom crop * z) { x = 0.5, y = 0.5 } crop
    in
    case pressed.key of
        "ArrowLeft" ->
            Just (move { x = -step, y = 0 } crop)

        "ArrowRight" ->
            Just (move { x = step, y = 0 } crop)

        "ArrowUp" ->
            Just (move { x = 0, y = -step } crop)

        "ArrowDown" ->
            Just (move { x = 0, y = step } crop)

        "+" ->
            Just (by 1.1)

        "=" ->
            Just (by 1.1)

        "-" ->
            Just (by (1 / 1.1))

        "_" ->
            Just (by (1 / 1.1))

        _ ->
            Nothing


{-| Where the whole picture goes in a box that shows the square: its width in
hundredths of the box's, and how far it is pulled left and up in hundredths
of its own size.
-}
place : Crop -> { width : Float, left : Float, up : Float }
place crop =
    { width = 100 * crop.width / crop.side
    , left = 100 * crop.x / crop.width
    , up = 100 * crop.y / crop.height
    }


{-| The square, as the browser's half is told it.
-}
encode : Crop -> List ( String, E.Value )
encode crop =
    [ ( "x", E.float crop.x ), ( "y", E.float crop.y ), ( "side", E.float crop.side ) ]
