module Workspace.Search.Select exposing (Press(..), Row, Selection, at, keep, key, move, place, queue, run, step)

{-| What is selected in the Search Desk, and how keys move it
(docs/client.md, "The Search Desk"). A selection names its result by
what it is (a thread's id, a doc's slug), never by its place in the
list, so results that change under it never move it to another row.
Pure: data in, data out.
-}

import Workspace.Search.Address exposing (Pick(..))


{-| The result picked and, in a thread, the message.
-}
type alias Selection =
    { pick : Maybe Pick
    , message : Maybe Int
    }


{-| A key the Desk acts on.
-}
type Press
    = Up
    | Down
    | Left
    | Right
    | Enter


{-| A row as the selection needs it: what it is and the messages it
shows, best first.
-}
type alias Row =
    { pick : Pick, messages : List Int }


{-| Results arrived: the selection stays on its row when the row is
still there (its message too, whether or not the row still shows it:
the pane has it), else goes to the first row and its first message;
none when there are no rows.
-}
keep : List Row -> Selection -> Selection
keep rows selection =
    case selection.pick |> Maybe.andThen (\p -> at p rows) of
        Just row ->
            { selection
                | message =
                    case ( row.pick, selection.message ) of
                        ( Thread _, Just m ) ->
                            Just m

                        ( Thread _, Nothing ) ->
                            List.head row.messages

                        ( Doc _, _ ) ->
                            Nothing
            }

        Nothing ->
            first rows


first : List Row -> Selection
first rows =
    case rows of
        row :: _ ->
            onRow row

        [] ->
            { pick = Nothing, message = Nothing }


onRow : Row -> Selection
onRow row =
    { pick = Just row.pick, message = List.head row.messages }


at : Pick -> List Row -> Maybe Row
at pick rows =
    rows |> List.filter (\r -> r.pick == pick) |> List.head


{-| Up (-1) or down (1) a row, stopping at the ends; from no selection,
the first row. The new row's first message is picked.
-}
move : Int -> List Row -> Selection -> Selection
move by rows selection =
    let
        index =
            rows
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, r ) -> Just r.pick == selection.pick)
                |> List.head
                |> Maybe.map Tuple.first
    in
    case index of
        Nothing ->
            first rows

        Just i ->
            let
                next =
                    clamp 0 (List.length rows - 1) (i + by)
            in
            if next == i then
                selection

            else
                rows |> List.drop next |> List.head |> Maybe.map onRow |> Maybe.withDefault selection


{-| Left (-1) or right (1) through a thread's matching messages (their
ids, oldest first), stopping at the ends. From a message that is not
among them (or none): the nearest one that way, else the nearest.
-}
step : Int -> List Int -> Maybe Int -> Maybe Int
step by ids message =
    case ( ids, message ) of
        ( [], _ ) ->
            message

        ( _, Nothing ) ->
            if by < 0 then
                List.head (List.reverse ids)

            else
                List.head ids

        ( _, Just m ) ->
            if by < 0 then
                ids |> List.filter (\i -> i < m) |> List.reverse |> List.head |> orElse (Just m |> inOr ids)

            else
                ids |> List.filter (\i -> i > m) |> List.head |> orElse (Just m |> inOr ids)


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback value =
    case value of
        Just _ ->
            value

        Nothing ->
            fallback


inOr : List Int -> Maybe Int -> Maybe Int
inOr ids message =
    case message of
        Just m ->
            if List.member m ids then
                Just m

            else
                -- Past the end that way: the nearest there is.
                ids |> List.sortBy (\i -> abs (i - m)) |> List.head

        Nothing ->
            Nothing


{-| "2 of 5": where a message is among the matching ones.
-}
place : List Int -> Maybe Int -> Maybe ( Int, Int )
place ids message =
    message
        |> Maybe.andThen
            (\m ->
                ids
                    |> List.indexedMap Tuple.pair
                    |> List.filter (\( _, i ) -> i == m)
                    |> List.head
                    |> Maybe.map (\( n, _ ) -> ( n + 1, List.length ids ))
            )


{-| A key pressed while the results shown are not yet the typed
search's: it waits (in order, eight at most: older ones would be of a
search long gone) and is run on the results once they arrive.
-}
queue : Press -> List Press -> List Press
queue press waiting =
    List.take 8 (waiting ++ [ press ])


{-| The keys that waited, run in order on the rows that arrived: the
selection they leave, and whether Enter was among them (it opens what
is then selected; the keys after it are dropped). Left and right step
through `matches`, which are the selected thread's only when it has
not changed.
-}
run : List Row -> List Press -> Selection -> ( Selection, Bool )
run rows presses selection =
    case presses of
        [] ->
            ( selection, False )

        Enter :: _ ->
            ( selection, selection.pick /= Nothing )

        Up :: rest ->
            run rows rest (move -1 rows selection)

        Down :: rest ->
            run rows rest (move 1 rows selection)

        -- A step through a thread's matches needs that thread's matches:
        -- with new results they are not known yet, so it is not taken.
        _ :: rest ->
            run rows rest selection


{-| The Desk's key a keydown is, if any. `on`: the tag of what has the
focus. `browsing`: the reader last moved through the results (the
arrows are the results'), and has not typed since.

Up and down are always the results' (in the box too: it has one line).
Left and right step through a thread's matches, except in the box while
the reader is typing: there they are the caret's (but right with the
caret after the last letter, `atEnd`, where it has nowhere to go, is the
next match). Enter opens what is
selected, unless a button, a link or a menu has the focus: then it is
theirs. A menu keeps its own arrows.

-}
key : { browsing : Bool, on : String, atEnd : Bool } -> String -> Maybe Press
key { browsing, on, atEnd } name =
    let
        field =
            on == "INPUT" || on == "TEXTAREA"

        own =
            on == "SELECT"

        pressed =
            on == "BUTTON" || on == "A" || own
    in
    case name of
        "ArrowDown" ->
            unless own Down

        "ArrowUp" ->
            unless own Up

        "ArrowLeft" ->
            unless (own || (field && not browsing)) Left

        "ArrowRight" ->
            unless (own || (field && not browsing && not atEnd)) Right

        "Enter" ->
            unless pressed Enter

        _ ->
            Nothing


unless : Bool -> a -> Maybe a
unless no value =
    if no then
        Nothing

    else
        Just value
