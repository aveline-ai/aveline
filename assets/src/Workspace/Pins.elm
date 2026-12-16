module Workspace.Pins exposing (Pins, Read, answered, came, has, hear, lead, learn, now, order, press, refused, start)

{-| Pure: data in, data out. What the reader has pinned, of one kind of
thing (docs, or saved views; docs/client.md, "Pins"), by its slug.

The server's list of them (`came`) is what is so, in the order they were
pinned; what it says of one since (an answer, another tab's press) is laid
on it (`hear`). A press is drawn at once over both, until it is answered:
refused, it is simply no longer there, and all is as it was. One ask at a
time for each thing: pressed again meanwhile, it is asked again after, so
the last press is the one that holds.

Answers come in any order, so what is known is numbered: a count goes up
with each ask, each answer taken and each word of the lobby's, and every
thing has the number it last changed at. A read carries the number from
when it was sent (`now`, `Read`); for a thing that changed since, it is
the older news, and what is here stays. And the lobby's word of a thing
heard after it was asked about beats the answer: the lobby says every
change in the order they were made, the reader's own among them.

-}

import Dict exposing (Dict)


{-| `all`: in the order pinned, each with its row where that is known.
`sent`: pressed and not answered. `count`: how many changes there were;
`changed`: the one each thing last changed at. `read`, `reads`: the newest
read taken, of them all and of one.
-}
type alias Pins row =
    { all : List ( String, Maybe row )
    , sent : Dict String (Sent row)
    , count : Int
    , changed : Dict String Int
    , read : Int
    , reads : Dict String Int
    }


{-| What the reader wants, and what was asked for last, as which change.
-}
type alias Sent row =
    { row : Maybe row, want : Bool, asked : Bool, at : Int }


{-| What a read found, and how many changes were known as it was sent.
-}
type alias Read a =
    { at : Int, found : a }


start : Pins row
start =
    { all = [], sent = Dict.empty, count = 0, changed = Dict.empty, read = 0, reads = Dict.empty }


{-| The number a read sent now carries.
-}
now : Pins row -> Int
now pins =
    pins.count


{-| Whether something newer than a read of that number is known of a thing.
-}
newer : Int -> String -> Pins row -> Bool
newer at slug pins =
    max (Dict.get slug pins.changed |> Maybe.withDefault 0) (Dict.get slug pins.reads |> Maybe.withDefault 0) > at


{-| The server's whole list, as it was when the read was sent.
-}
came : Read (List ( String, Maybe row )) -> Pins row -> Pins row
came { at, found } pins =
    if at < pins.read then
        pins

    else
        let
            kept =
                List.filter (\( slug, _ ) -> newer at slug pins) pins.all

            isIn rows ( slug, _ ) =
                List.any (\( s, _ ) -> s == slug) rows
        in
        { pins
            | all =
                List.filter (\( slug, row ) -> not (newer at slug pins) || isIn kept ( slug, row )) found
                    ++ List.filter (not << isIn found) kept
            , read = at
        }


{-| What a read of one thing alone found.
-}
learn : String -> Read Bool -> Maybe row -> Pins row -> Pins row
learn slug { at, found } row pins =
    if at < pins.read || newer at slug pins then
        pins

    else
        { pins | all = place slug found row pins.all, reads = Dict.insert slug at pins.reads }


{-| One thing was pinned or unpinned, as the server says now; its row,
when it says that too. One pinned already keeps its place; a new one is
the last.
-}
hear : String -> Bool -> Maybe row -> Pins row -> Pins row
hear slug on row pins =
    changes slug { pins | all = place slug on row pins.all }


changes : String -> Pins row -> Pins row
changes slug pins =
    { pins | count = pins.count + 1, changed = Dict.insert slug (pins.count + 1) pins.changed }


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
            ( ask slug want row pins, True )


ask : String -> Bool -> Maybe row -> Pins row -> Pins row
ask slug want row pins =
    let
        next =
            changes slug pins
    in
    { next | sent = Dict.insert slug { row = row, want = want, asked = want, at = next.count } pins.sent }


{-| The ask was answered: so it is, unless the lobby has said something of
it since it was asked. What to ask next, when it was pressed again
meanwhile.
-}
answered : String -> Maybe row -> Pins row -> ( Pins row, Maybe Bool )
answered slug row pins =
    case Dict.get slug pins.sent of
        Just s ->
            let
                known =
                    if row == Nothing then
                        s.row

                    else
                        row

                taken =
                    if Dict.get slug pins.changed == Just s.at then
                        hear slug s.asked known pins

                    else
                        pins
            in
            if s.want == s.asked then
                ( { taken | sent = Dict.remove slug pins.sent }, Nothing )

            else
                ( ask slug s.want known taken, Just s.want )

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
