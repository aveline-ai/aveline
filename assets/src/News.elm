module News exposing (Effect(..), Event(..), News, Where, elsewhere, gap, limitedFor, missed, missing, reasked, settle, soon, start, step, unread, wait)

{-| What there is to read in the reader's other workspaces: the switcher's
badges and its dot (docs/client.md, "News in another workspace"). Pure:
data in, data out: an event in, the new state and at most one effect out,
which `Main` runs.

The counts are the server's (`GET /papi/me/news`, each the number that
workspace's own bell says). They are asked for a moment after a workspace
is come to, as the switcher opens, as the tab comes back on screen, shortly
after the server says where to look (`Nudged`, `AvelineWeb.MeChannel`), and
a minute after each answer, should that have been missed; never while the
tab is hidden, outside a workspace, or by a reader who has no other to
switch to.

One ask is on its way at a time. An ask carries its number in the order of
the changes (`count`), as `Workspace.Since` and `Workspace.Pins` number
theirs: of the workspace just left what its own bell said stays until an
ask sent after it is answered, an ask sent for somebody else says nothing,
and a nudge stands until an ask sent after it has counted its workspace: so
whatever comes last is always asked about.

-}

import Dict exposing (Dict)


{-| `count`: how many asks and changes there were; `since`: the one this
reader came at; `moved`: the one the page was last come to at; `left`: the
one each workspace was left at; `nudged`: the last of each workspace named
and not counted since; `everything`: whether the next ask is for them all,
not the nudged alone; `asking`: the ask on its way, if one is, and the
workspaces it names (none: all); `timer`: the one that holds (a later one,
or none wanted, makes it nothing), and `next`: what it is for; `failed`: how
many asks in a row counted nothing; `named`: how many since the last for all;
`quick`: how many more may follow an answer without the pause (`gap`).
-}
type alias News =
    { at : Where
    , hidden : Bool
    , counts : Dict String Int
    , count : Int
    , since : Int
    , moved : Int
    , left : Dict String Int
    , nudged : Dict String Int
    , everything : Bool
    , asking : Maybe (List String)
    , timer : Int
    , next : Next

    -- Whether the timer of that number is running: asked for (`Wait`) and
    -- not yet come due.
    , ticking : Bool
    , failed : Int
    , named : Int
    , quick : Int
    }


{-| What is waited for: an ask; the while after an answer in which a nudge
only waits its turn; or nothing but the minute, when a nudge is soon asked
about.
-}
type Next
    = Asking
    | Cooling
    | Resting


{-| Who reads, the workspace on screen, and whether they have another.
-}
type alias Where =
    { who : Maybe String, here : Maybe String, others : Bool }


type Event
    = At Where
      -- A workspace gone from, and what its bell said.
    | Left String Int
      -- Where the server says to look again; none: anywhere, as it began
      -- to listen only now.
    | Nudged (List String)
    | MenuOpened
    | Looked Bool
    | Due Int
      -- An ask's number, and each workspace the reader is in (of those it
      -- named): Nothing for one that could not be counted. Nothing at all:
      -- the ask failed.
    | Answered Int (Maybe (List ( String, Maybe Int )))
      -- An ask's number: refused, as the account has asked too often in
      -- the minute.
    | Limited Int


{-| `Ask`: an ask's number and the workspaces it names (none: all);
`Wait`: a timer's number, and for how many milliseconds.
-}
type Effect
    = NoEffect
    | Ask Int (List String)
    | Wait Int Int


start : { hidden : Bool } -> News
start { hidden } =
    { at = { who = Nothing, here = Nothing, others = False }
    , hidden = hidden
    , counts = Dict.empty
    , count = 0
    , since = 0
    , moved = 0
    , left = Dict.empty
    , nudged = Dict.empty
    , everything = False
    , asking = Nothing
    , timer = 0
    , next = Resting
    , ticking = False
    , failed = 0
    , named = 0
    , quick = quickAsks
    }


{-| After a page is come to, so its own reads and its first paint are ahead.
-}
soon : Int
soon =
    1000


{-| How long until the minute's ask, in milliseconds: a minute, twice as
long after each failure in a row, half an hour at most; and up to ten
seconds more, the same for one reader, so not everybody asks at once.
-}
wait : { who : Maybe String, failed : Int } -> Int
wait { who, failed } =
    min 1800000 (60000 * 2 ^ min 5 failed) + spread 10000 who


{-| After the first nudge: a moment, and up to two and a half seconds that
differ by reader.
-}
settle : Maybe String -> Int
settle who =
    500 + spread 2500 who


{-| News that comes right after an answer, and is read at once, is not made
to wait: two asks go without the pause, and two more after a quiet minute.
-}
quickAsks : Int
quickAsks =
    2


{-| The least between an answer and the next ask for a nudge: eight seconds
and the reader's spread, so a page asks at most some seven times a minute
(ten with its first and the two quick ones) however much is said, and two
pages of an account stay within the door's twenty; twice as long for each
ask in a row after the first that counted nothing, a minute or so at most.
-}
gap : { who : Maybe String, failed : Int } -> Int
gap { who, failed } =
    (8000 + spread 2500 who) * 2 ^ clamp 0 3 (failed - 1)


spread : Int -> Maybe String -> Int
spread most who =
    who
        |> Maybe.withDefault ""
        |> String.toList
        |> List.foldl (\c sum -> modBy 10007 (sum * 31 + Char.toCode c)) 7
        |> (\n -> modBy most (n * 7919))


wanted : News -> Bool
wanted news =
    not news.hidden && news.at.who /= Nothing && news.at.here /= Nothing && news.at.others


step : Event -> News -> ( News, Effect )
step event news =
    case event of
        At at ->
            if at == news.at then
                ( news, NoEffect )

            else
                let
                    n =
                        news.count + 1

                    moved =
                        { news | at = at, count = n, moved = n, everything = True }

                    same =
                        { moved | nudged = Dict.remove (Maybe.withDefault "" at.here) news.nudged }
                in
                if at.who /= news.at.who then
                    -- Somebody else: nothing of the one before, nor of
                    -- an ask of theirs still on its way.
                    waitFor Asking soon { moved | counts = Dict.empty, left = Dict.empty, nudged = Dict.empty, since = n, failed = 0 }

                else if news.asking == Nothing && news.next /= Resting && news.ticking then
                    -- The same reader, gone to another of their workspaces
                    -- (through a moment at none of them, as a page is
                    -- changed) while the last answer is cooling, or an ask
                    -- is already due: the timer that runs is kept, and its
                    -- ask is for all. So one who goes back and forth asks once in a
                    -- pause, not once a hop (an account has twenty asks a
                    -- minute, shared by its tabs and devices); what is
                    -- held meanwhile is the counts as they were, the bell of
                    -- the workspace gone from (`Left`), and the nudges.
                    ( same, NoEffect )

                else
                    waitFor Asking soon same

        Left slug n ->
            ( { news | counts = Dict.insert slug n news.counts, count = news.count + 1, left = Dict.insert slug (news.count + 1) news.left }, NoEffect )

        Nudged slugs ->
            let
                -- The workspace on screen has its own bell.
                elsewhere_ =
                    List.filter (\slug -> news.at.here /= Just slug) slugs

                n =
                    news.count + 1

                heard =
                    { news
                        | count = n
                        , nudged = List.foldl (\slug -> Dict.insert slug n) news.nudged elsewhere_
                        , everything = news.everything || List.isEmpty slugs
                    }
            in
            if not (List.isEmpty slugs) && List.isEmpty elsewhere_ then
                ( news, NoEffect )

            else if news.asking == Nothing && news.next == Resting then
                -- The minute's ask for all is cut short by this one, so it
                -- is that: else a nudge now and then would put it off for
                -- good, and with it the end of a hint that was missed.
                waitFor Asking (settle news.at.who) { heard | everything = True }

            else if news.asking == Nothing && news.next == Cooling && mayBeQuick news then
                waitFor Asking (settle news.at.who) { heard | quick = news.quick - 1 }

            else
                ( heard, NoEffect )

        MenuOpened ->
            ask { news | everything = True }

        Looked seen ->
            if seen then
                ask { news | hidden = False, everything = True }

            else
                waitFor Resting 0 { news | hidden = True }

        Due timer ->
            if timer /= news.timer then
                ( news, NoEffect )

            else
                case news.next of
                    Asking ->
                        ask { news | ticking = False }

                    Cooling ->
                        if pending news then
                            ask { news | ticking = False }

                        else
                            waitFor Resting
                                (if news.named > 0 then
                                    -- Some asks named theirs alone since the
                                    -- last for all: that one is due sooner.
                                    20000

                                 else
                                    wait { who = news.at.who, failed = news.failed } - gap { who = news.at.who, failed = 0 }
                                )
                                news

                    Resting ->
                        ask { news | everything = True, quick = quickAsks }

        Limited _ ->
            -- Too many asks in the minute (429): not a failure of the
            -- server's, so the wait that grows with failures does not;
            -- after the minute it names, all are asked about, and the
            -- ordinary pace goes on.
            if news.asking == Nothing then
                ( news, NoEffect )

            else
                waitFor Asking (limitedFor news.at.who) { news | asking = Nothing, everything = True }

        Answered at found ->
            let
                asked =
                    Maybe.withDefault [] news.asking

                counted =
                    Maybe.withDefault [] found |> List.any (Tuple.second >> (/=) Nothing)

                -- One that names workspaces and counted none of them: the
                -- server was busy.
                busy =
                    not counted && Maybe.withDefault [] found /= []

                next =
                    case found of
                        Just counts ->
                            take at asked counts { news | asking = Nothing, failed = failedAfter busy, everything = news.everything || (busy && List.isEmpty asked) }

                        Nothing ->
                            { news | asking = Nothing, failed = news.failed + 1, everything = news.everything || List.isEmpty asked }

                failedAfter nothing =
                    if nothing then
                        news.failed + 1

                    else
                        0
            in
            if news.moved > at then
                waitFor Asking soon next

            else if found == Nothing && not (pending news) then
                -- Nothing was said meanwhile: the long wait, and whatever
                -- cuts it asks for all that this one did not get.
                waitFor Resting (wait { who = next.at.who, failed = next.failed }) next

            else if pending next && mayBeQuick next then
                waitFor Asking (settle next.at.who) { next | quick = next.quick - 1 }

            else if pending next then
                waitFor Asking (gap { who = next.at.who, failed = next.failed }) next

            else
                waitFor Cooling (gap { who = next.at.who, failed = 0 }) next


{-| Whether an ask may go without the pause: some are left, and the last ask
counted something.
-}
mayBeQuick : News -> Bool
mayBeQuick news =
    news.quick > 0 && news.failed == 0


{-| Whether there is something to ask about before the minute is up.
-}
pending : News -> Bool
pending news =
    news.everything || not (Dict.isEmpty news.nudged)


{-| An answer's counts, to an ask that named these workspaces (none: all).
One that could not be counted keeps the number it had, and its nudge; a
workspace asked about that the answer does not name is one the reader is not
in, and its number goes. Neither touches a workspace left since it was
asked, nor a nudge come since.
-}
take : Int -> List String -> List ( String, Maybe Int ) -> News -> News
take at asked counts news =
    let
        found =
            Dict.fromList counts

        askedFor slug =
            List.isEmpty asked || List.member slug asked

        leftSince slug =
            (Dict.get slug news.left |> Maybe.withDefault 0) > at

        uncounted slug =
            not (askedFor slug) || Dict.get slug found == Just Nothing

        kept =
            Dict.filter (\slug _ -> leftSince slug || uncounted slug) news.counts

        fresh =
            List.filterMap (\( slug, n ) -> Maybe.map (Tuple.pair slug) n) counts
                |> List.filter (Tuple.first >> leftSince >> not)
                |> Dict.fromList
    in
    if at < news.since then
        news

    else
        { news
            | counts = Dict.union fresh kept
            , nudged = Dict.filter (\slug n -> n > at || uncounted slug) news.nudged
        }


{-| The next ask, unless one is on its way or none is wanted: for the nudged
workspaces, or for them all, as every sixth is however much is said.
-}
ask : News -> ( News, Effect )
ask news =
    if news.asking /= Nothing || not (wanted news) then
        ( news, NoEffect )

    else
        let
            names =
                if news.everything || news.named >= 5 || Dict.isEmpty news.nudged then
                    []

                else
                    Dict.keys news.nudged
        in
        ( { news
            | count = news.count + 1
            , asking = Just names
            , everything = False
            , timer = news.timer + 1
            , ticking = False
            , named =
                if List.isEmpty names then
                    0

                else
                    news.named + 1
          }
        , Ask (news.count + 1) names
        )


{-| The one timer that holds from here; none when nothing is wanted.
-}
waitFor : Next -> Int -> News -> ( News, Effect )
waitFor next ms news =
    ( { news | timer = news.timer + 1, next = next, ticking = wanted news }
    , if wanted news then
        Wait (news.timer + 1) ms

      else
        NoEffect
    )


{-| After an ask refused as one too many in the minute: the minute the
server says to wait ("Try again in a minute"; its window is sixty
seconds), and the reader's spread.
-}
limitedFor : Maybe String -> Int
limitedFor who =
    60000 + spread 2500 who


{-| What is missed once who the reader is has been asked again (`/papi/me`)
for it: answered, the same (the answer takes what is gone from the
reader's workspaces); failed, nothing, so that the next answer without a
workspace finds it missing anew and asks again.
-}
reasked : Bool -> List String -> List String
reasked answered before =
    if answered then
        before

    else
        []


{-| The reader's workspaces an answer leaves out though it was asked about
them (`asked`; none: all): ones they are no longer in.
-}
missing : List String -> List String -> List String -> List String
missing asked answered mine =
    mine
        |> List.filter (\slug -> (List.isEmpty asked || List.member slug asked) && not (List.member slug answered))


{-| The same, kept from one answer to the next: an answer says nothing of
a workspace it was not asked about, so one missing before stays missing
(and is not found missing anew by the next answer about them all).
-}
missed : List String -> List String -> List String -> List String -> List String
missed asked answered mine before =
    mine
        |> List.filter
            (\slug ->
                if List.isEmpty asked || List.member slug asked then
                    not (List.member slug answered)

                else
                    List.member slug before
            )


{-| What a workspace's row says: nothing (0) of the one on screen, whose
bell says it, and of one not counted yet.
-}
unread : News -> String -> Int
unread news slug =
    if news.at.here == Just slug then
        0

    else
        Dict.get slug news.counts |> Maybe.withDefault 0


{-| Whether any of these, but the one on screen, has something to read.
-}
elsewhere : News -> List String -> Bool
elsewhere news slugs =
    List.any (\slug -> unread news slug > 0) slugs
