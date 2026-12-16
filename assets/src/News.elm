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

Answers come in any order, so they are numbered as `Workspace.Since` and
`Workspace.Pins` number theirs: an ask carries its number, an answer older
than one taken is dropped, and of the workspace just left what its own
bell said stays until an ask sent after it is answered.

-}

import Dict exposing (Dict)


{-| `count`: how many asks and changes there were; `read`: the number of the
newest answer taken; `left`: the one each workspace was left at; `asking`:
the ask on its way, if one is; `timer`: the one that holds (a later one, or
none wanted, makes it nothing); `failed`: how many in a row.
-}
type alias News =
    { at : Where
    , hidden : Bool
    , counts : Dict String Int
    , count : Int
    , read : Int
    , left : Dict String Int
    , asking : Maybe Int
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
    | Answered Int (Maybe (List ( String, Int )))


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
    , read = 0
    , left = Dict.empty
    , asking = Nothing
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
                waitFor soon { news | at = at, counts = Dict.empty, left = Dict.empty, count = news.count + 1, read = news.count + 1, asking = Nothing, failed = 0 }

            else
                -- (An ask on its way is of the page before: its answer is
                -- taken, and this page's own is sent all the same.)
                waitFor soon { news | at = at, asking = Nothing }

        Left slug n ->
            ( { news | counts = Dict.insert slug n news.counts, count = news.count + 1, left = Dict.insert slug (news.count + 1) news.left }, NoEffect )

        MenuOpened ->
            askUnless (news.asking /= Nothing) news

        Looked seen ->
            if seen then
                askUnless (news.asking /= Nothing) { news | hidden = False }

            else
                waitFor 0 { news | hidden = True }

        Due timer ->
            askUnless (timer /= news.timer) news

        Answered at found ->
            let
                done =
                    if news.asking == Just at then
                        { news | asking = Nothing }

                    else
                        news
            in
            (case found of
                Just counts ->
                    { done | failed = 0 } |> take at counts

                Nothing ->
                    { done | failed = done.failed + 1 }
            )
                |> (\next ->
                        -- Only the newest ask's answer sets the next.
                        if news.asking == Just at then
                            waitFor (wait { who = next.at.who, failed = next.failed }) next

                        else
                            ( next, NoEffect )
                   )


{-| An answer's counts, but of a workspace left since it was asked. One the
answer does not name could not be counted: what is known of it stays.
-}
take : Int -> List ( String, Int ) -> News -> News
take at counts news =
    if at < news.read then
        news

    else
        { news
            | read = at
            , counts =
                counts
                    |> List.filter (\( slug, _ ) -> (Dict.get slug news.left |> Maybe.withDefault 0) < at)
                    |> Dict.fromList
                    |> (\fresh -> Dict.union fresh news.counts)
        }


askUnless : Bool -> News -> ( News, Effect )
askUnless not_ news =
    if not_ || not (wanted news) then
        ( news, NoEffect )

    else
        ( { news | count = news.count + 1, asking = Just (news.count + 1), timer = news.timer + 1 }, Ask (news.count + 1) )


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
