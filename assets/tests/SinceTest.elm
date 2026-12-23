module SinceTest exposing (suite)

{-| A read answered after something it does not know of (`Workspace.Since`):
what was heard live, or done here, after the read was sent stays, whenever
its answer comes; the rest of it is taken.
-}

import Dict
import Expect
import Fuzz exposing (Fuzzer)
import Json.Encode as E
import Test exposing (Test, describe, fuzz2, test)
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Page as Page exposing (Model, Msg(..))
import Workspace.Route as Route
import Workspace.Since as Since
import Workspace.ThreadList as TL


thread : Int -> W.Thread
thread id =
    { id = id, title = "old", lastMessageMs = 1000 - id, lastMessageId = 1, unread = 2, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Just "sam", starterAgent = Nothing, messages = 1, releases = 0, participants = [], pinned = False }


listing : String -> List W.Thread -> W.Listing
listing role threads =
    { role = role, me = "sam", shortcuts = [], records = [], threads = threads, more = Nothing, people = [] }


card : Int -> String -> W.Message
card id body =
    { id = id, threadId = 7, kind = "text", author = W.Agent { id = Nothing, name = "Agent" }, body = body, replies = [], card = Nothing, images = [], at = 1, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


opened : String -> W.Thread -> List W.Message -> W.ThreadPage
opened role t messages =
    { role = role, me = "sam", thread = t, shortcuts = [], messages = messages, more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }


step : Msg -> Model -> Model
step msg model =
    Page.update msg model |> (\( next, _, _ ) -> next)


hear : String -> List ( String, E.Value ) -> Model -> Model
hear kind payload =
    step (Incoming (E.object [ ( "type", E.string kind ), ( "payload", E.object payload ) ]))


activity : String -> Int -> List ( String, E.Value ) -> Model -> Model
activity kind id more =
    hear "activity" ([ ( "kind", E.string kind ), ( "thread_id", E.int id ) ] ++ more)


line : Int -> Int -> Model -> Model
line id message =
    activity "text" id [ ( "author_id", E.string "bo" ), ( "message_id", E.int message ) ]


at : Model -> Int
at model =
    Since.now model.since


{-| The list landed, thread 7 open.
-}
page : Model
page =
    Page.init Config.defaults (Route.Thread 7)
        |> Tuple.first
        |> step (GotListing 0 (Ok (listing "member" [ thread 7, thread 8 ])))
        |> step (GotThread 0 (Ok (opened "member" (thread 7) [ card 1 "as it was" ])))


{-| What happens between a read's asking and its answer, what shows it, and
whether an open thread's read can undo it too.
-}
facts : List ( String, Model -> Model, Model -> String )
facts =
    let
        row id get model =
            model.threads |> List.filter (\t -> t.id == id) |> List.map get |> String.join ","

        head get model =
            model.current |> Maybe.map (.thread >> get) |> Maybe.withDefault ""

        yes on =
            if on then
                "yes"

            else
                "no"

        both get model =
            row 7 get model ++ " " ++ head get model
    in
    [ ( "promoted", hear "role" [ ( "role", E.string "owner" ) ], .role )
    , ( "a title", activity "thread" 7 [ ( "title", E.string "new" ) ], both .title )
    , ( "pinned", hear "pinned" [ ( "thread_id", E.int 7 ), ( "pinned", E.bool True ) ], both (.pinned >> yes) )
    , ( "pinned here", step (TogglePin 7 True), both (.pinned >> yes) )
    , ( "archived", activity "archived" 7 [], both (.archived >> yes) )
    , ( "another archived", activity "archived" 8 [], row 8 .title )
    , ( "a message in another", line 8 2, row 8 (.unread >> String.fromInt) )
    ]


suite : Test
suite =
    describe "A read that was overtaken"
        [ describe "what came since it was asked stays" <|
            List.map
                (\( name, happens, shown ) ->
                    test name <|
                        \_ ->
                            let
                                after =
                                    happens page
                            in
                            Expect.all
                                [ \_ -> shown after |> Expect.notEqual (shown page)
                                , \_ -> after |> step (GotListing (at page) (Ok (listing "member" [ thread 7, thread 8 ]))) |> shown |> Expect.equal (shown after)
                                , \_ -> after |> step (GotThread (at page) (Ok (opened "member" (thread 7) []))) |> shown |> Expect.equal (shown after)
                                ]
                                ()
                )
                facts
        , test "a list's rows are its view's: one written since stays only where the view keeps it" <|
            \_ ->
                let
                    -- Thread 9 was written in after the read was asked (at 0)
                    -- and the read has not got it: it is held.
                    since =
                        Since.start |> Since.ask |> Since.heard [ Since.Written 9 ]

                    held archived =
                        [ { base | id = 9, archived = archived } ]

                    base =
                        thread 9

                    ids keep archived =
                        Since.rows { at = 0, keep = keep, whole = False } since (held archived) [ thread 7 ] |> List.map .id
                in
                Expect.all
                    [ \_ -> ids (TL.keeps TL.Open) False |> Expect.equal [ 7, 9 ]
                    , \_ -> ids (TL.keeps TL.Open) True |> Expect.equal [ 7 ]
                    , \_ -> ids (TL.keeps TL.Archived) True |> Expect.equal [ 9 ]
                    , \_ -> ids (TL.keeps TL.Archived) False |> Expect.equal []
                    , \_ -> ids (TL.keeps TL.All) True |> Expect.equal [ 7, 9 ]
                    ]
                    ()
        , test "demoted: the owner's buttons stay away" <|
            \_ ->
                let
                    owner =
                        hear "role" [ ( "role", E.string "owner" ) ] page
                in
                owner
                    |> hear "role" [ ( "role", E.string "member" ) ]
                    |> step (GotListing (at owner) (Ok (listing "owner" [])))
                    |> step (GotThread (at owner) (Ok (opened "owner" (thread 7) [])))
                    |> .role
                    |> Expect.equal "member"
        , test "a read asked after it is the newer" <|
            \_ ->
                let
                    owner =
                        hear "role" [ ( "role", E.string "owner" ) ] page
                in
                owner |> step (GotListing (at owner) (Ok (listing "member" []))) |> .role |> Expect.equal "member"
        , test "what else it knows is taken: a card that waits" <|
            \_ ->
                let
                    old =
                        thread 8
                in
                activity "thread" 8 [ ( "title", E.string "new" ) ] page
                    |> step (GotListing (at page) (Ok (listing "member" [ { old | needsYou = True } ])))
                    |> .threads
                    |> List.map (\t -> ( t.title, t.needsYou ))
                    |> Expect.equal [ ( "new", True ) ]
        , test "two lists, the older one last: a card answered waits no more" <|
            \_ ->
                let
                    old =
                        thread 8

                    again =
                        activity "answer" 8 [] page
                in
                again
                    |> step (GotListing (at again) (Ok (listing "member" [ old ])))
                    |> step (GotListing (at page) (Ok (listing "member" [ { old | needsYou = True } ])))
                    |> .threads
                    |> List.map .needsYou
                    |> Expect.equal [ False ]
        , test "a card answered in the open thread is not asked again" <|
            \_ ->
                page
                    |> step (Answered 1 (Ok (card 1 "answered")))
                    |> step (GotThread (at page) (Ok (opened "member" (thread 7) [ card 1 "as it was" ])))
                    |> .current
                    |> Maybe.map (.messages >> List.map .body)
                    |> Expect.equal (Just [ "answered" ])
        , test "heard of before the list or the thread is here: each is asked for again, once" <|
            \_ ->
                let
                    cold =
                        Page.init Config.defaults (Route.Thread 7) |> Tuple.first |> activity "thread" 7 [ ( "title", E.string "new" ) ]

                    asks msg model =
                        at (step msg model) - at model
                in
                Expect.all
                    [ \_ -> asks (GotListing 0 (Ok (listing "member" [ thread 7 ]))) cold |> Expect.equal 1
                    , \_ -> asks (GotListing 0 (Ok (listing "member" [ thread 8 ]))) cold |> Expect.equal 0
                    , \_ -> asks (GotThread 0 (Ok (opened "member" (thread 7) []))) cold |> Expect.equal 2
                    , \_ -> asks (GotThread (at cold) (Ok (opened "member" (thread 7) []))) cold |> Expect.equal 1
                    ]
                    ()
        , describe "All threads picked, its list on its way, and a thread archived or brought back" <|
            List.map
                (\( kind, was ) ->
                    test kind <|
                        \_ ->
                            let
                                old =
                                    thread 8

                                asked =
                                    step (PickListView TL.All) page

                                landed =
                                    asked
                                        |> activity kind 8 []
                                        |> step (GotAll (at asked) (Ok (listing "member" [ thread 7, { old | archived = was } ])))

                                second =
                                    { landed | loadingMore = True }
                                        |> activity kind 9 []
                                        |> step (GotMoreThreads (at asked) TL.All (Ok (listing "member" [ { old | id = 9, archived = was } ])))
                            in
                            second.threads |> List.map (\t -> ( t.id, t.archived )) |> Expect.equal [ ( 7, False ), ( 8, not was ), ( 9, not was ) ]
                )
                [ ( "archived", False ), ( "unarchived", True ) ]
        , test "the lobby joined again after a drop: the list is read once more, the first join reads nothing" <|
            \_ ->
                let
                    joined =
                        hear "lobby" [] page
                in
                ( at joined - at page, at (hear "lobby" [] joined) - at joined ) |> Expect.equal ( 0, 1 )
        , test "four lines missed while away, and one heard over the read that has them" <|
            \_ ->
                let
                    old =
                        thread 8

                    back =
                        page |> hear "lobby" [] |> line 8 2 |> hear "lobby" []
                in
                back
                    |> line 8 7
                    |> step (GotListing (at back) (Ok (listing "member" [ { old | unread = 7, messages = 6, lastMessageId = 6 } ])))
                    |> line 8 8
                    |> .threads
                    |> List.map (\t -> ( t.unread, t.messages, t.lastMessageId ))
                    |> Expect.equal [ ( 9, 8, 8 ) ]
        , test "a thread read here before its row is: a list from before that marks nothing new, and asks nothing more" <|
            \_ ->
                let
                    read =
                        Page.init Config.defaults (Route.Thread 7)
                            |> Tuple.first
                            |> step (GotThread 0 (Ok (opened "member" (thread 7) [])))

                    left =
                        Page.open Route.Inbox read |> Tuple.first

                    landed =
                        left |> step (GotListing 0 (Ok (listing "member" [ thread 7, thread 8 ])))
                in
                ( landed.threads |> List.map .unread, at landed - at left ) |> Expect.equal ( [ 0, 2 ], 0 )
        , test "fifty lines in ten new threads: the answers they overtook ask for nothing more" <|
            \_ ->
                let
                    lines =
                        List.range 0 49 |> List.foldl (\n -> line (10 + modBy 10 n) (100 + n)) page

                    new n =
                        let
                            t =
                                thread (10 + n)
                        in
                        { t | unread = 1, lastMessageId = 100 + n }

                    landed =
                        lines |> step (GotListing (at page + 1) (Ok (listing "member" (List.map new (List.range 0 9)))))
                in
                ( at landed - at lines, landed.threads |> List.map .unread ) |> Expect.equal ( 0, List.repeat 10 5 )
        , fuzz2 steps Fuzz.int "whatever order reads land in, the list ends as the server has it" <|
            \all seed ->
                let
                    end =
                        List.foldl run start all |> settle seed
                in
                ( end.page.role, end.page.threads |> List.map short |> List.sort )
                    |> Expect.equal ( end.role, end.threads |> List.filter (\t -> TL.keeps end.page.listView t.archived) |> List.map short |> List.sort )
        ]


short : W.Thread -> ( Int, String, Int )
short t =
    ( t.id
    , t.title
        ++ String.fromInt t.unread
        ++ (if t.archived then
                " archived"

            else
                ""
           )
    , if t.pinned then
        1

      else
        0
    )



-- THE SERVER, AND WHAT IS ON ITS WAY: the live words in the order things
-- were done, the reads in any.


type alias World =
    { page : Model
    , role : String
    , threads : List W.Thread
    , words : List (Model -> Model)
    , down : Bool
    , asked : List ( TL.View, Int )
    , found : List ( TL.View, Int, W.Listing )
    }


type Step
    = Roles Bool
    | Titled Int Int
    | Pins Int Bool
    | Archives Int Bool
    | Line Int
    | Down
    | Up
    | Pick TL.View
    | Ask
    | Serve Int
    | Hear
    | Land Int


start : World
start =
    { page = Page.init Config.defaults Route.Inbox |> Tuple.first |> hear "lobby" [], down = False, role = "member", threads = List.map thread [ 1, 2, 3 ], words = [], asked = [ ( TL.Open, 0 ) ], found = [] }


take : Int -> List a -> Maybe ( a, List a )
take n all =
    let
        i =
            modBy (max 1 (List.length all)) n
    in
    List.drop i all |> List.head |> Maybe.map (\it -> ( it, List.take i all ++ List.drop (i + 1) all ))


{-| The page after it, and the read it asked for, if it did: the newest
number is then an ask's, no fact's.
-}
moved : (Model -> Model) -> World -> World
moved change w =
    let
        next =
            change w.page
    in
    { w
        | page = next
        , asked =
            if at next /= at w.page && not (List.member (at next) (Dict.values next.since.changed)) then
                w.asked ++ [ ( next.listView, at next ) ]

            else
                w.asked
    }


run : Step -> World -> World
run it w =
    let
        put id change =
            List.map
                (\t ->
                    if t.id == id then
                        change t

                    else
                        t
                )
                w.threads

        say word next =
            if w.down then
                next

            else
                { next | words = w.words ++ [ word ] }

        with all next =
            Maybe.map next all |> Maybe.withDefault w
    in
    case it of
        Roles owner ->
            let
                role =
                    if owner then
                        "owner"

                    else
                        "member"
            in
            say (hear "role" [ ( "role", E.string role ) ]) { w | role = role }

        Titled id n ->
            let
                title =
                    "title " ++ String.fromInt n
            in
            say (activity "thread" id [ ( "title", E.string title ) ]) { w | threads = put id (\t -> { t | title = title }) }

        Pins id on ->
            say (hear "pinned" [ ( "thread_id", E.int id ), ( "pinned", E.bool on ) ]) { w | threads = put id (\t -> { t | pinned = on }) }

        Archives id on ->
            say
                (activity
                    (if on then
                        "archived"

                     else
                        "unarchived"
                    )
                    id
                    []
                )
                { w | threads = put id (\t -> { t | archived = on }) }

        Line id ->
            let
                newest =
                    w.threads |> List.map .lastMessageId |> List.maximum |> Maybe.withDefault 0
            in
            say (line id (newest + 1)) { w | threads = put id (\t -> { t | unread = t.unread + 1, lastMessageId = newest + 1 }) }

        -- The socket is gone, what it had not yet given with it.
        Down ->
            { w | down = True, words = [] }

        Up ->
            if w.down then
                moved (hear "lobby" []) { w | down = False }

            else
                w

        Pick view ->
            moved (step (PickListView view)) w

        Ask ->
            moved (\next -> { next | since = Since.ask next.since }) w

        Serve n ->
            with (take n w.asked) <|
                \( ( view, number ), asked ) -> { w | asked = asked, found = w.found ++ [ ( view, number, listing w.role (List.filter (\t -> TL.keeps view t.archived) w.threads) ) ] }

        Hear ->
            with (take 0 w.words) <|
                \( word, words ) -> moved word { w | words = words }

        Land n ->
            with (take n w.found) <|
                \( ( view, number, found ), rest ) ->
                    moved
                        (step
                            (case view of
                                TL.All ->
                                    GotAll number (Ok found)

                                TL.Archived ->
                                    GotArchived number (Ok found)

                                TL.Open ->
                                    GotListing number (Ok found)
                            )
                        )
                        { w | found = rest }


settle : Int -> World -> World
settle seed w =
    if w.down then
        settle seed (run Up w)

    else if w.words == [] && w.asked == [] && w.found == [] then
        w

    else
        settle (seed + 1) (List.foldl run w [ Serve seed, Hear, Land seed ])


steps : Fuzzer (List Step)
steps =
    let
        id =
            Fuzz.intRange 1 3

        some =
            Fuzz.intRange 0 9
    in
    Fuzz.listOfLengthBetween 0
        40
        (Fuzz.oneOf
            [ Fuzz.map Roles Fuzz.bool
            , Fuzz.map2 Titled id some
            , Fuzz.map2 Pins id Fuzz.bool
            , Fuzz.map2 Archives id Fuzz.bool
            , Fuzz.map Line id
            , Fuzz.map Line id
            , Fuzz.constant Down
            , Fuzz.constant Up
            , Fuzz.map Pick (Fuzz.oneOfValues TL.views)
            , Fuzz.constant Ask
            , Fuzz.map Serve some
            , Fuzz.constant Hear
            , Fuzz.map Land some
            ]
        )
