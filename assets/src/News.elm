module News exposing (Effect(..), Event(..), News, Where, elsewhere, start, step, unread, wait)

{-| What there is to read in the reader's other workspaces: the switcher's
badges and its dot (docs/client.md, "News in another workspace"). Pure:
data in, data out: an event in, the new state and at most one effect out,
which `Main` runs.

The counts are the server's (`GET /papi/me/news`, each the number that
workspace's own bell says). They are asked for a moment after a workspace
is come to, as the switcher opens, as the tab comes back on screen, and a
while after each answer (`wait`); never while the tab is hidden, outside a
workspace, or by a reader who has no other to switch to.

One ask is on its way at a time. An ask carries its number in the order of
the changes (`count`), as `Workspace.Since` and `Workspace.Pins` number
theirs: of the workspace just left what its own bell said stays until an
ask sent after it is answered, an ask sent for somebody else says nothing,
and the answer of one sent before a change is followed by the next soon.

-}

import Dict exposing (Dict)


{-| `count`: how many asks and changes there were; `since`: the one this
reader came at; `left`: the one each workspace was left at; `asking`:
whether an ask is on its way; `timer`: the one that holds (a later one, or
none wanted, makes it nothing); `failed`: how many in a row.
-}
type alias News =
    { at : Where
    , hidden : Bool
    , counts : Dict String Int
    , count : Int
    , since : Int
    , left : Dict String Int
    , asking : Bool
    , timer : Int
    , failed : Int
    }


{-| Who reads, the workspace on screen, and whether they have another.
-}
type alias Where =
    { who : Maybe String, here : Maybe String, others : Bool }


type Event
    = At Where
      -- A workspace gone from, and what its bell said.
    | Left String Int
    | MenuOpened
    | Looked Bool
    | Due Int
      -- An ask's number, and each workspace the reader is in: Nothing for
      -- one that could not be counted. Nothing at all: the ask failed.
    | Answered Int (Maybe (List ( String, Maybe Int )))


{-| `Wait`: a timer's number, and for how many milliseconds.
-}
type Effect
    = NoEffect
    | Ask Int
    | Wait Int Int


start : { hidden : Bool } -> News
start { hidden } =
    { at = { who = Nothing, here = Nothing, others = False }
    , hidden = hidden
    , counts = Dict.empty
    , count = 0
    , since = 0
    , left = Dict.empty
    , asking = False
    , timer = 0
    , failed = 0
    }


{-| After a page is come to, so its own reads and its first paint are ahead.
-}
soon : Int
soon =
    1000


{-| How long until the next ask, in milliseconds: a minute, twice as long
after each failure in a row, half an hour at most; and up to ten seconds
more, the same for one reader, so not everybody asks at once.
-}
wait : { who : Maybe String, failed : Int } -> Int
wait { who, failed } =
    let
        spread =
            who |> Maybe.withDefault "" |> String.toList |> List.foldl (\c sum -> modBy 10007 (sum * 31 + Char.toCode c)) 7
    in
    min 1800000 (60000 * 2 ^ min 5 failed) + modBy 10000 (spread * 7919)


wanted : News -> Bool
wanted news =
    not news.hidden && news.at.who /= Nothing && news.at.here /= Nothing && news.at.others


step : Event -> News -> ( News, Effect )
step event news =
    case event of
        At at ->
            if at == news.at then
                ( news, NoEffect )

            else if at.who /= news.at.who then
                -- Somebody else: nothing of the one before, nor of an ask
                -- of theirs still on its way.
                waitFor soon { news | at = at, counts = Dict.empty, left = Dict.empty, count = news.count + 1, since = news.count + 1, failed = 0 }

            else
                waitFor soon { news | at = at, count = news.count + 1 }

        Left slug n ->
            ( { news | counts = Dict.insert slug n news.counts, count = news.count + 1, left = Dict.insert slug (news.count + 1) news.left }, NoEffect )

        MenuOpened ->
            ask news

        Looked seen ->
            if seen then
                ask { news | hidden = False }

            else
                waitFor 0 { news | hidden = True }

        Due timer ->
            if timer == news.timer then
                ask news

            else
                ( news, NoEffect )

        Answered at found ->
            let
                next =
                    case found of
                        Just counts ->
                            take at counts { news | asking = False, failed = 0 }

                        Nothing ->
                            { news | asking = False, failed = news.failed + 1 }
            in
            waitFor
                (if news.count > at then
                    soon

                 else
                    wait { who = next.at.who, failed = next.failed }
                )
                next


{-| An answer's counts. One that could not be counted keeps the number it
had; a workspace the answer does not name is one the reader is not in, and
its number goes. Neither touches a workspace left since it was asked.
-}
take : Int -> List ( String, Maybe Int ) -> News -> News
take at counts news =
    let
        found =
            Dict.fromList counts

        leftSince slug =
            (Dict.get slug news.left |> Maybe.withDefault 0) > at

        kept =
            Dict.filter (\slug _ -> leftSince slug || Dict.get slug found == Just Nothing) news.counts

        fresh =
            List.filterMap (\( slug, n ) -> Maybe.map (Tuple.pair slug) n) counts
                |> List.filter (Tuple.first >> leftSince >> not)
                |> Dict.fromList
    in
    if at < news.since then
        news

    else
        { news | counts = Dict.union fresh kept }


{-| The next ask, unless one is on its way or none is wanted.
-}
ask : News -> ( News, Effect )
ask news =
    if news.asking || not (wanted news) then
        ( news, NoEffect )

    else
        ( { news | count = news.count + 1, asking = True, timer = news.timer + 1 }, Ask (news.count + 1) )


{-| The one timer that holds from here; none when nothing is wanted.
-}
waitFor : Int -> News -> ( News, Effect )
waitFor ms news =
    ( { news | timer = news.timer + 1 }
    , if wanted news then
        Wait (news.timer + 1) ms

      else
        NoEffect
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
