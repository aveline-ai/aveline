module Workspace.Pins exposing (Pins, answered, came, has, hear, lead, order, press, refused, start)

{-| Pure: data in, data out. What the reader has pinned, of one kind of
thing (docs, or saved views; docs/client.md, "Pins"), by its slug.

The server's list of them (`came`) is what is so, in the order they were
pinned; what it says of one since (an answer, another tab's press) is laid
on it (`hear`). A press is drawn at once over both, until it is answered:
refused, it is simply no longer there, and all is as it was. One ask at a
time for each thing: pressed again meanwhile, it is asked again after, so
the last press is the one that holds.

-}

import Dict exposing (Dict)


{-| `all`: in the order pinned, each with its row where that is known.
`sent`: pressed and not answered.
-}
type alias Pins row =
    { all : List ( String, Maybe row ), sent : Dict String (Sent row) }


{-| What the reader wants, and what was asked for last.
-}
type alias Sent row =
    { row : Maybe row, want : Bool, asked : Bool }


start : Pins row
start =
    { all = [], sent = Dict.empty }


{-| The server's whole list.
-}
came : List ( String, Maybe row ) -> Pins row -> Pins row
came rows pins =
    { pins | all = rows }


{-| One thing is pinned or not, as the server says; its row, when it says
that too. One pinned already keeps its place; a new one is the last.
-}
hear : String -> Bool -> Maybe row -> Pins row -> Pins row
hear slug on row pins =
    { pins | all = place slug on row pins.all }


place : String -> Bool -> Maybe row -> List ( String, Maybe row ) -> List ( String, Maybe row )
place slug on row all =
    if not on then
        List.filter (\( s, _ ) -> s /= slug) all

    else if List.any (\( s, _ ) -> s == slug) all then
        List.map
            (\( s, known ) ->
                if s == slug && row /= Nothing then
                    ( s, row )

                else
                    ( s, known )
            )
            all

    else
        all ++ [ ( slug, row ) ]


{-| As drawn: the presses not answered yet over what is so.
-}
shown : Pins row -> List ( String, Maybe row )
shown pins =
    Dict.foldl (\slug s all -> place slug s.want s.row all) pins.all pins.sent


has : String -> Pins row -> Bool
has slug pins =
    List.any (\( s, _ ) -> s == slug) (shown pins)


{-| A press. Whether to ask the server now: not while an ask about the
same thing is out.
-}
press : String -> Bool -> Maybe row -> Pins row -> ( Pins row, Bool )
press slug want row pins =
    case Dict.get slug pins.sent of
        Just s ->
            ( { pins | sent = Dict.insert slug { s | want = want } pins.sent }, False )

        Nothing ->
            ( { pins | sent = Dict.insert slug { row = row, want = want, asked = want } pins.sent }, True )


{-| The ask was answered: so it is. What to ask next, when it was pressed
again since.
-}
answered : String -> Maybe row -> Pins row -> ( Pins row, Maybe Bool )
answered slug row pins =
    case Dict.get slug pins.sent of
        Just s ->
            let
                heard =
                    hear slug
                        s.asked
                        (if row == Nothing then
                            s.row

                         else
                            row
                        )
                        pins
            in
            if s.want == s.asked then
                ( { heard | sent = Dict.remove slug pins.sent }, Nothing )

            else
                ( { heard | sent = Dict.insert slug { s | asked = s.want } pins.sent }, Just s.want )

        Nothing ->
            ( pins, Nothing )


{-| The ask was refused, or lost: as it was before the press.
-}
refused : String -> Pins row -> Pins row
refused slug pins =
    { pins | sent = Dict.remove slug pins.sent }


{-| A list led by what is pinned: those rows, whether the list has come to
them or not, then the others as they were, none twice.
-}
lead : Pins { row | slug : String } -> List { row | slug : String } -> List { row | slug : String }
lead pins rows =
    let
        pinned =
            shown pins

        here slug =
            List.filter (\r -> r.slug == slug) rows |> List.head

        first ( slug, row ) =
            -- The list's own row is as new or newer.
            case here slug of
                Just r ->
                    Just r

                Nothing ->
                    row
    in
    List.filterMap first pinned ++ List.filter (\r -> not (List.any (\( s, _ ) -> s == r.slug) pinned)) rows


{-| The same rows, the pinned first.
-}
order : Pins anything -> List { row | slug : String } -> List { row | slug : String }
order pins rows =
    let
        pinned =
            List.map Tuple.first (shown pins)
    in
    List.concatMap (\slug -> List.filter (\r -> r.slug == slug) rows) pinned ++ List.filter (\r -> not (List.member r.slug pinned)) rows
