module Workspace.Since exposing (Fact(..), Since, ask, heard, landed, messages, missed, newer, now, page, quiet, rows, start, thread)

{-| What changed since a read was sent. Pure: data in, data out.

A read's answer is what was so when the server gave it. What the page has
heard live or done since is newer, whenever the answer lands: every such
change and every ask is counted, a fact has the number it last changed at,
and a read carries the number from when it was sent. (What is pinned of the
docs and the views is kept the same way: `Workspace.Pins`.)

-}

import Dict exposing (Dict)
import Workspace.Api exposing (Message, Thread)


{-| What can change under a read: the reader's role here, a thread's parts
by its id, a message (its card, its reactions) by its own.
-}
type Fact
    = Role
    | Title Int
    | Status Int
    | Pinned Int
    | Archived Int
    | Unread Int
    | Counts Int
    | Owner Int
    | Words Int


{-| `lists` and `threads`: the number of the newest read landed, of the list
and of an open thread. One sent before it says nothing any more.
-}
type alias Since =
    { count : Int
    , changed : Dict ( String, Int ) Int
    , lists : Int
    , threads : Int
    }


start : Since
start =
    { count = 0, changed = Dict.empty, lists = 0, threads = 0 }


{-| The number a read sent now carries.
-}
now : Since -> Int
now since =
    since.count


{-| A read about to be sent: newer than those before it.
-}
ask : Since -> Since
ask since =
    { since | count = since.count + 1 }


heard : List Fact -> Since -> Since
heard facts since =
    { since
        | count = since.count + 1
        , changed = List.foldl (\fact -> Dict.insert (key fact) (since.count + 1)) since.changed facts
    }


{-| Whether the fact changed after a read of that number was sent.
-}
newer : Int -> Fact -> Since -> Bool
newer at fact since =
    (Dict.get (key fact) since.changed |> Maybe.withDefault 0) > at


{-| Whether nothing changed after it.
-}
quiet : Int -> Since -> Bool
quiet at since =
    Dict.values since.changed |> List.all (\n -> n <= at)


{-| A list's answer, or `Nothing` if one sent after it has landed.
-}
landed : Int -> Since -> Maybe Since
landed at since =
    if at < since.lists then
        Nothing

    else
        Just { since | lists = at }


{-| The same of an open thread's.
-}
page : Int -> Since -> Maybe Since
page at since =
    if at < since.threads then
        Nothing

    else
        Just { since | threads = at }


key : Fact -> ( String, Int )
key fact =
    case fact of
        Role ->
            ( "role", 0 )

        Title id ->
            ( "title", id )

        Status id ->
            ( "status", id )

        Pinned id ->
            ( "pinned", id )

        Archived id ->
            ( "archived", id )

        Unread id ->
            ( "unread", id )

        Counts id ->
            ( "counts", id )

        Owner id ->
            ( "owner", id )

        Words id ->
            ( "words", id )


{-| A thread as a read has it, but for what changed since on the one held.
-}
thread : Int -> Since -> Thread -> Thread -> Thread
thread at since held read =
    let
        pick fact get =
            if newer at (fact read.id) since then
                get held

            else
                get read
    in
    { read
        | title = pick Title .title
        , status = pick Status .status
        , pinned = pick Pinned .pinned
        , archived = pick Archived .archived
        , unread = pick Unread .unread
        , messages = pick Counts .messages
        , participants = pick Counts .participants
        , preview = pick Counts .preview
        , lastMessageMs = pick Counts .lastMessageMs
        , lastMessageId = pick Counts .lastMessageId
        , agent = pick Owner .agent
    }


{-| A list's rows, the same way: one archived since stays away, and one
begun or written in since stays though the list has not got it. In no order.
-}
rows : Int -> Since -> List Thread -> List Thread -> List Thread
rows at since held read =
    let
        mine =
            Dict.fromList (List.map (\t -> ( t.id, t )) held)

        theirs =
            Dict.fromList (List.map (\t -> ( t.id, () )) read)

        row t =
            case Dict.get t.id mine of
                Just h ->
                    Just (thread at since h t)

                Nothing ->
                    if newer at (Archived t.id) since then
                        Nothing

                    else
                        Just t
    in
    List.filterMap row read ++ List.filter (\t -> not (Dict.member t.id theirs) && newer at (Counts t.id) since) held


{-| Whether something was heard of a thread after a read of that number was
sent: with the thread not held yet there was nothing to keep it on, and the
read has to be sent again.
-}
missed : Int -> Since -> Int -> Bool
missed at since id =
    List.any (\fact -> newer at (fact id) since) [ Title, Status, Pinned, Owner, Counts ]


{-| An open thread's messages as a read has them, but for those whose card
or reactions changed since.
-}
messages : Int -> Since -> List Message -> List Message -> List Message
messages at since held read =
    let
        mine =
            held |> List.filter (\m -> newer at (Words m.id) since) |> List.map (\m -> ( m.id, m )) |> Dict.fromList
    in
    List.map (\m -> Dict.get m.id mine |> Maybe.withDefault m) read
