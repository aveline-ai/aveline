module Workspace.Search.Select exposing (Press(..), Row, Selection, among, at, atLast, keep, key, move, place, queue, run, settle, step)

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
still there, else goes to the first row and its first message; none
when there are no rows.

Its message stays too when the words are the ones it was picked for
(`sameWords`: more results, a filter, the same search again), whether
or not the row still shows it: the pane has it. With other words the
message picked matched the old ones, so the row's first message for the
new words is taken (`settle` puts it right once the thread's matches are
known).

-}
keep : Bool -> List Row -> Selection -> Selection
keep sameWords rows selection =
    case selection.pick |> Maybe.andThen (\p -> at p rows) of
        Just row ->
            { selection
                | message =
                    case ( row.pick, selection.message, sameWords ) of
                        ( Thread _, Just m, True ) ->
                            Just m

                        ( Thread _, _, _ ) ->
                            List.head row.messages

                        ( Doc _, _, _ ) ->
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


{-| A thread's matches arrived (`ids`, oldest first): the message
selected is one of them, so "2 of 5" is said and Enter opens a message
that matches. One that already is stays; else the first of the row's
own (`shown`, best first) that is; else the nearest; none when the
thread has no matching message.
-}
settle : List Int -> List Int -> Maybe Int -> Maybe Int
settle ids shown message =
    case ( ids, message ) of
        ( [], _ ) ->
            message

        ( _, Just m ) ->
            if List.member m ids then
                message

            else
                shown |> List.filter (\i -> List.member i ids) |> List.head |> orElse (inOr ids message)

        ( _, Nothing ) ->
            shown |> List.filter (\i -> List.member i ids) |> List.head |> orElse (List.head ids)


{-| The selection is on the last row (down from it asks for more).
-}
atLast : List Row -> Selection -> Bool
atLast rows selection =
    (rows |> List.reverse |> List.head |> Maybe.map .pick) == selection.pick && selection.pick /= Nothing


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
focus. `stepping`: the last key was a step through the matches (left or
right), with nothing typed or clicked since.

Up and down are always the results' (in the box too: it has one line).
Left and right step through a thread's matches, except in the box,
where they are the caret's, so a typo is fixed with the arrows: there
right steps only with the caret after the last letter (`atEnd`, where
it has nowhere to go), and once stepping both do until something else
is pressed. Enter opens what is selected, unless a button, a link or a
menu has the focus: then it is theirs. A menu keeps its own arrows.

-}
key : { stepping : Bool, on : String, atEnd : Bool } -> String -> Maybe Press
key { stepping, on, atEnd } name =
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
            unless (own || (field && not stepping)) Left

        "ArrowRight" ->
            unless (own || (field && not stepping && not atEnd)) Right

        "Enter" ->
            unless pressed Enter

        _ ->
            Nothing


{-| Where the arrows are among `count` rows under the box (the recent
searches, with no words typed): none is the box itself. Down from the
box is the first, up from the first is the box again, and down stops
at the last.
-}
among : Int -> Int -> Maybe Int -> Maybe Int
among count by from =
    if count <= 0 then
        Nothing

    else
        case from of
            Nothing ->
                if by > 0 then
                    Just 0

                else
                    Nothing

            Just i ->
                if i + by < 0 then
                    Nothing

                else
                    Just (min (count - 1) (i + by))


unless : Bool -> a -> Maybe a
unless no value =
    if no then
        Nothing

    else
        Just value
