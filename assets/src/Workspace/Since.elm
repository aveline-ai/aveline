module Workspace.Since exposing (Fact(..), Since, archived, ask, counted, have, heard, landed, line, messages, missed, newer, now, page, people, photo, quiet, read, rows, start, thread)

{-| What changed since a read was sent. Pure: data in, data out.

A read's answer is what was so when the server gave it. What the page has
heard live or done since is newer, whenever the answer lands: every such
change and every ask is counted, a fact has the number it last changed at,
and a read carries the number from when it was sent. (What is pinned of the
docs and the views is kept the same way: `Workspace.Pins`.)

-}

import Dict exposing (Dict)
import Workspace.Api exposing (Message, Someone, Thread)


{-| What can change under a read: the reader's role here, a thread's parts
by its id, a message (its card, its reactions) by its own, a person's
photo by theirs.
-}
type Fact
    = Role
    | Title Int
    | Status Int
    | Pinned Int
    | Archived Int
    | Unread Int
    | Written Int
    | Owner Int
    | Words Int
    | Photo String
    | Recorded Int


{-| `lists` and `threads`: the number of the newest read landed, of the list
and of an open thread. One sent before it says nothing any more.
`away`: whether a thread heard of was archived or brought back. `photos`:
what was last heard of each person's (its version, or none). `lines`: the
messages heard in each, so a read's counts go on from its newest; `counted`:
that newest, so a line heard after the list that has it is not counted twice.
-}
type alias Since =
    { count : Int
    , changed : Dict ( String, String ) Int
    , lists : Int
    , threads : Int
    , away : Dict Int Bool
    , photos : Dict String (Maybe Int)
    , lines : Dict Int (List Line)
    , counted : Dict Int Int
    }


{-| A text or a card heard, at which number, and whether the reader has yet to
read it.
-}
type alias Line =
    { id : Int, unread : Bool, at : Int }


start : Since
start =
    { count = 0, changed = Dict.empty, lists = 0, threads = 0, away = Dict.empty, photos = Dict.empty, lines = Dict.empty, counted = Dict.empty }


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


{-| A thread archived, or back.
-}
archived : Int -> Bool -> Since -> Since
archived id on since =
    heard [ Archived id ] { since | away = Dict.insert id on since.away }


{-| Someone's photo is another now, or none.
-}
photo : String -> Maybe Int -> Since -> Since
photo id version since =
    heard [ Photo id ] { since | photos = Dict.insert id version since.photos }


{-| The workspace's people as a read has them, but for the photos that changed
since it was sent.
-}
people : Int -> Since -> List Someone -> List Someone
people at since =
    List.map
        (\p ->
            if newer at (Photo p.id) since then
                { p | photo = Dict.get p.id since.photos |> Maybe.withDefault p.photo }

            else
                p
        )


{-| A text or a card heard in a thread, `unread` or not.
-}
line : Int -> { id : Int, unread : Bool } -> Since -> Since
line id it since =
    heard [ Written id ] { since | lines = Dict.update id (Maybe.withDefault [] >> (::) { id = it.id, unread = it.unread, at = since.count + 1 } >> Just) since.lines }


{-| Whether a list taken has the message already.
-}
counted : Int -> Int -> Since -> Bool
counted id message since =
    message <= (Dict.get id since.counted |> Maybe.withDefault 0)


{-| Rows taken from a read: what is in them is counted.
-}
have : List Thread -> Since -> Since
have found since =
    { since | counted = List.foldl (\t -> Dict.insert t.id t.lastMessageId) since.counted found }


{-| A thread read here: what was heard in it is read.
-}
read : Int -> Since -> Since
read id since =
    heard [ Unread id ] { since | lines = Dict.update id (Maybe.map (List.map (\it -> { it | unread = False }))) since.lines }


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


{-| A list's answer, or `Nothing` if one sent after it has landed. Lines heard
before it was sent are in it, and in every one to come.
-}
landed : Int -> List Thread -> Since -> Maybe Since
landed at found since =
    if at < since.lists then
        Nothing

    else
        Just
            (have found
                { since
                    | lists = at
                    , lines = Dict.map (\_ -> List.filter (\it -> it.at > at)) since.lines
                }
            )


{-| The same of an open thread's.
-}
page : Int -> Since -> Maybe Since
page at since =
    if at < since.threads then
        Nothing

    else
        Just { since | threads = at }


key : Fact -> ( String, String )
key fact =
    case fact of
        Role ->
            ( "role", "" )

        Title id ->
            ( "title", String.fromInt id )

        Status id ->
            ( "status", String.fromInt id )

        Pinned id ->
            ( "pinned", String.fromInt id )

        Archived id ->
            ( "archived", String.fromInt id )

        Unread id ->
            ( "unread", String.fromInt id )

        Written id ->
            ( "written", String.fromInt id )

        Owner id ->
            ( "owner", String.fromInt id )

        Words id ->
            ( "words", String.fromInt id )

        Recorded id ->
            ( "recorded", String.fromInt id )

        Photo id ->
            ( "photo", id )


{-| The lines heard that a read of the thread has not got.
-}
above : Thread -> List Line -> List Line
above t =
    List.filter (\it -> it.id > t.lastMessageId)


{-| A thread as a read has it, but for what changed since: on the one held,
or known without one (its archive, its counts).
-}
thread : Int -> Since -> Maybe Thread -> Thread -> Thread
thread at since held found =
    let
        pick fact get =
            case ( held, newer at (fact found.id) since ) of
                ( Just h, True ) ->
                    get h

                _ ->
                    get found

        heardIn =
            Dict.get found.id since.lines |> Maybe.withDefault []

        count which =
            List.length << List.filter which

        -- The newest line, and who wrote: the held one's if it is further on.
        latest =
            case held of
                Just h ->
                    if h.lastMessageId > found.lastMessageId then
                        { found
                            | preview = h.preview
                            , lastMessageMs = h.lastMessageMs
                            , lastMessageId = h.lastMessageId
                            , participants = found.participants ++ List.filter (\p -> not (List.any (\o -> o.id == p.id) found.participants)) h.participants
                        }

                    else
                        found

                Nothing ->
                    found
    in
    { latest
        | title = pick Title .title
        , status = pick Status .status
        , pinned = pick Pinned .pinned
        , agent = pick Owner .agent
        , archived =
            if newer at (Archived found.id) since then
                Dict.get found.id since.away |> Maybe.withDefault found.archived

            else
                found.archived
        , unread =
            if newer at (Unread found.id) since then
                count .unread heardIn

            else
                found.unread + count .unread (above found heardIn)
        , messages = found.messages + List.length (above found heardIn)
    }


{-| A list's rows, the same way, in no order: only those its view keeps
(`keep`, by whether a thread is archived now: the open list has none
archived since, the archived list none brought back); one begun or written
in since stays though the list has not got it, unless the list is `whole` (no page after it) and one before it had
the thread: then it was archived while nobody here could hear.
-}
rows : { at : Int, keep : Bool -> Bool, whole : Bool } -> Since -> List Thread -> List Thread -> List Thread
rows { at, keep, whole } since held found =
    let
        mine =
            Dict.fromList (List.map (\t -> ( t.id, t )) held)

        theirs =
            Dict.fromList (List.map (\t -> ( t.id, () )) found)
    in
    (found
        |> List.map (\t -> thread at since (Dict.get t.id mine) t)
        |> List.filter (\t -> keep t.archived)
    )
        ++ List.filter (\t -> not (Dict.member t.id theirs) && keep t.archived && newer at (Written t.id) since && not (whole && Dict.member t.id since.counted)) held


{-| Whether something was heard of a thread after a read of that number was
sent: with the thread not held yet there was nothing to keep it on, and the
read has to be sent again. (Its archive and its counts are known without.)
-}
missed : Int -> Since -> Int -> Bool
missed at since id =
    List.any (\fact -> newer at (fact id) since) [ Title, Status, Pinned, Owner ]


{-| An open thread's messages as a read has them, but for those whose card
or reactions changed since.
-}
messages : Int -> Since -> List Message -> List Message -> List Message
messages at since held found =
    let
        mine =
            held |> List.filter (\m -> newer at (Words m.id) since) |> List.map (\m -> ( m.id, m )) |> Dict.fromList
    in
    List.map (\m -> Dict.get m.id mine |> Maybe.withDefault m) found
