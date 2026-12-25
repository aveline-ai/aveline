module SearchLinesTest exposing (suite)

{-| An agent's searches in a thread (docs/client.md, "An agent's
searches"): what counts as neighbours and what a line says
(`Workspace.SearchLines`); where a search opens, and that it is no link
while the page has no Search Desk (`Workspace.SearchAddress`); and the
thread's rows, its live line, the fold and what a screen reader hears
(`Workspace.Page`).
-}

import Expect
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, tag, text)
import Time
import Workspace.Api as W exposing (Author(..), Message)
import Workspace.Config as Config
import Workspace.Page as Page exposing (Msg(..), Row(..))
import Workspace.Route as Route
import Workspace.SearchAddress as SearchAddress
import Workspace.SearchLines as SearchLines exposing (Search)


search : Int -> Int -> String -> Int -> Search
search n after q found =
    { id = n, threadId = 7, afterId = after, q = q, place = "docs", found = found, by = "The agent", agent = "deployer:1", at = 1000 * n }


bos : Search -> Search
bos s =
    { s | by = "Bo's agent", agent = "builder:4" }


message : Int -> String -> Message
message n body =
    { id = n, threadId = 7, kind = "text", author = Agent W.deployer, body = body, replies = [], card = Nothing, images = [], at = 1000 * n, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


thread : W.Thread
thread =
    { id = 7, title = "here", lastMessageMs = 9000, lastMessageId = 3, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


docEvent : Int -> Int -> Int -> W.DocEvent
docEvent n after at =
    { id = n, threadId = 7, afterId = after, slug = "pricing", title = Just "Pricing", change = "updated", why = "Why.", by = "The agent", changes = 1, at = at }


opened : List Message -> List W.DocEvent -> List Search -> Page.Model
opened messages events searches =
    Page.init Config.defaults (Route.Thread 7)
        |> Tuple.first
        |> step (GotThread 0 (Ok { role = "owner", me = "ann", thread = thread, shortcuts = [], messages = messages, more = False, people = [], reactionKinds = [], docEvents = events, searchEvents = searches, record = Nothing }))


step : Msg -> Page.Model -> Page.Model
step msg model =
    let
        ( next, _, _ ) =
            Page.update msg model
    in
    next


html : Page.Model -> Query.Single Msg
html model =
    Page.view model |> Query.fromHtml


live : Int -> String -> Int -> E.Value
live n q found =
    E.object
        [ ( "type", E.string "search_event" )
        , ( "payload", wire n 7 q found )
        ]


liveDoc : Int -> E.Value
liveDoc n =
    E.object
        [ ( "type", E.string "doc_event" )
        , ( "payload"
          , E.object
                [ ( "id", E.int n )
                , ( "thread_id", E.int 7 )
                , ( "after_id", E.int 1 )
                , ( "doc", E.object [ ( "slug", E.string "pricing" ), ( "title", E.string "Pricing" ) ] )
                , ( "change", E.string "updated" )
                , ( "why", E.string "Again." )
                , ( "by", E.object [ ( "kind", E.string "deployer" ), ( "name", E.string "The agent" ) ] )
                , ( "changes", E.int 1 )
                , ( "at_ms", E.int 2000 )
                , ( "updated_ms", E.int 3000 )
                ]
          )
        ]


wire : Int -> Int -> String -> Int -> E.Value
wire n threadId q found =
    E.object
        [ ( "id", E.int n )
        , ( "thread_id", E.int threadId )
        , ( "after_id", E.int 1 )
        , ( "q", E.string q )
        , ( "in", E.string "docs" )
        , ( "found", E.int found )
        , ( "by", E.object [ ( "kind", E.string "deployer" ), ( "name", E.string "The agent" ), ( "agent_key_id", E.int 1 ) ] )
        , ( "at_ms", E.int (1000 * n) )
        ]


{-| The rows as words: which kinds, and how many searches a line folds.
-}
shape : List Row -> List String
shape =
    List.map
        (\r ->
            case r of
                Day _ ->
                    "day"

                Group g ->
                    "group" ++ String.fromInt (List.length g.messages)

                DocLine _ ->
                    "doc"

                SearchRow run ->
                    "search" ++ String.fromInt (SearchLines.count run)

                _ ->
                    "other"
        )


suite : Test
suite =
    describe "An agent's searches"
        [ describe "neighbours"
            [ test "the same agent's searches, one after another, are one line, oldest first" <|
                \_ ->
                    SearchLines.runs [ search 1 1 "crop" 5, search 2 1 "44px" 0, search 3 1 "handle" 2 ]
                        |> List.map (SearchLines.all >> List.map .id)
                        |> Expect.equal [ [ 1, 2, 3 ] ]
            , test "another agent's search between ends the line: nothing is moved past it" <|
                \_ ->
                    SearchLines.runs [ search 1 1 "a" 1, bos (search 2 1 "b" 1), search 3 1 "c" 1, search 4 1 "d" 1 ]
                        |> List.map (SearchLines.all >> List.map .id)
                        |> Expect.equal [ [ 1 ], [ 2 ], [ 3, 4 ] ]
            , test "two builders are two agents; no searches, no lines; one search, a line of one" <|
                \_ ->
                    Expect.all
                        [ \_ -> SearchLines.runs [] |> Expect.equal []
                        , \_ -> SearchLines.runs [ search 1 0 "a" 1 ] |> List.map SearchLines.count |> Expect.equal [ 1 ]
                        , \_ ->
                            let
                                other s =
                                    { s | agent = "builder:9" }
                            in
                            SearchLines.runs [ bos (search 1 0 "a" 1), other (bos (search 2 0 "b" 1)) ] |> List.map SearchLines.count |> Expect.equal [ 1, 1 ]
                        , \_ -> SearchLines.join (SearchLines.one (search 1 0 "a" 1)) (bos (search 2 0 "b" 1)) |> Expect.equal Nothing
                        ]
                        ()
            , test "where it happened does not matter to a fold: a later message's search still joins the line before it" <|
                \_ ->
                    -- (The page asks only for the line just before: a message between is its to see.)
                    SearchLines.join (SearchLines.one (search 1 1 "a" 1)) (search 2 3 "b" 1)
                        |> Maybe.map SearchLines.count
                        |> Expect.equal (Just 2)
            ]
        , describe "what a line says"
            [ test "one search: who, where, the words, how many" <|
                \_ ->
                    SearchLines.sentence "The deployer" (SearchLines.one (search 1 1 "zoom" 1))
                        |> Expect.equal "The deployer searched docs for “zoom” · 1 found"
            , test "nothing found is said, not a zero; each place by its name" <|
                \_ ->
                    let
                        s =
                            search 1 1 "zoom" 0
                    in
                    [ { s | place = "threads" }, { s | place = "questions" }, { s | place = "skills" }, { s | place = "from-later" } ]
                        |> List.map (SearchLines.one >> SearchLines.sentence "Bo's agent")
                        |> Expect.equal
                            [ "Bo's agent searched threads for “zoom” · nothing found"
                            , "Bo's agent searched questions for “zoom” · nothing found"
                            , "Bo's agent searched skills for “zoom” · nothing found"
                            , "Bo's agent searched docs for “zoom” · nothing found"
                            ]
            , test "a fold: how many times, its first three different words, then how many more" <|
                \_ ->
                    SearchLines.runs [ search 1 1 "crop" 5, search 2 1 "44px" 0, search 3 1 "crop" 5, search 4 1 "handle size narrow screen" 2, search 5 1 "touch" 1, search 6 1 "thumb" 1 ]
                        |> List.map (SearchLines.sentence "The deployer")
                        |> Expect.equal [ "The deployer searched 6 times: crop, 44px, handle size narrow screen, +2" ]
            , test "a fold of the same words says them once; long words are cut" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            SearchLines.runs [ search 1 1 "crop" 5, search 2 1 "crop" 5 ]
                                |> List.map (SearchLines.sentence "The deployer")
                                |> Expect.equal [ "The deployer searched 2 times: crop" ]
                        , \_ ->
                            SearchLines.words { first = search 1 1 (String.repeat 60 "a") 1, rest = [ search 2 1 "b" 1 ] }
                                |> Expect.equal (String.repeat 39 "a" ++ "…, b")
                        ]
                        ()
            , test "the wire's line is read; a server that names no key still names the kind" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            D.decodeValue SearchLines.decoder (wire 3 7 "zoom" 2)
                                |> Expect.equal (Ok { id = 3, threadId = 7, afterId = 1, q = "zoom", place = "docs", found = 2, by = "The agent", agent = "deployer:1", at = 3000 })
                        , \_ ->
                            D.decodeString SearchLines.decoder """{"id":3,"thread_id":7,"q":"zoom","in":"threads","found":0,"by":{"kind":"builder","name":"Bo's agent"},"at_ms":5,"later":true}"""
                                |> Result.map (\s -> ( s.agent, s.afterId, s.place ))
                                |> Expect.equal (Ok ( "builder:", 0, "threads" ))
                        ]
                        ()
            ]
        , describe "where it opens"
            [ test "the Desk's address: the words encoded, where, and which search" <|
                \_ ->
                    SearchAddress.address "/w/harbor" { id = 12, q = "crop & \"44 px\"?", place = "docs" }
                        |> Expect.equal "/w/harbor/search?q=crop%20%26%20%2244%20px%22%3F&in=docs&agent_search=12"
            , test "a search of the questions looks in the docs; of the threads, in the threads; of the skills, in the skills; a base with its slash" <|
                \_ ->
                    [ SearchAddress.address "/w/harbor/" { id = 1, q = "a", place = "questions" }
                    , SearchAddress.address "/w/harbor" { id = 2, q = "a", place = "threads" }
                    , SearchAddress.address "/w/harbor" { id = 3, q = "a", place = "skills" }
                    ]
                        |> Expect.equal [ "/w/harbor/search?q=a&in=docs&agent_search=1", "/w/harbor/search?q=a&in=threads&agent_search=2", "/w/harbor/search?q=a&in=skills&agent_search=3" ]
            , test "a link, now the page has a Search Desk: the address is an address of the page" <|
                \_ ->
                    Expect.all
                        [ \_ -> Route.fromPath "/w/harbor" "/w/harbor/search" |> Expect.notEqual Nothing
                        , \_ -> SearchAddress.link "/w/harbor" { id = 12, q = "crop", place = "docs" } |> Expect.equal (Just "/w/harbor/search?q=crop&in=docs&agent_search=12")
                        ]
                        ()
            , test "an open fold's rows by the arrows: from the list the first or the last, then one at a time, never past an end" <|
                \_ ->
                    let
                        run =
                            { first = search 2 1 "a" 1, rest = [ search 3 1 "b" 1, search 5 1 "c" 1 ] }
                    in
                    [ SearchLines.step 1 Nothing run
                    , SearchLines.step -1 Nothing run
                    , SearchLines.step 1 (Just 2) run
                    , SearchLines.step 1 (Just 5) run
                    , SearchLines.step -1 (Just 3) run
                    , SearchLines.step -1 (Just 2) run
                    ]
                        |> Expect.equal [ Just 2, Just 5, Just 3, Just 5, Just 2, Just 2 ]
            ]
        , describe "in the thread"
            [ test "a line stands after its message; neighbours fold; a message or a doc line between keeps them apart" <|
                \_ ->
                    Page.rowsWith Time.utc
                        100000
                        "ann"
                        [ message 1 "Looking.", message 4 "Found it." ]
                        [ docEvent 1 1 2500 ]
                        [ search 1 0 "before" 1, search 2 1 "crop" 5, search 3 1 "44px" 0, search 5 4 "after" 1, search 6 4 "more" 1 ]
                        |> shape
                        |> Expect.equal [ "search1", "day", "group1", "search1", "doc", "search1", "group1", "search2" ]
            , test "two agents' searches after the same message are two lines" <|
                \_ ->
                    Page.rowsWith Time.utc 100000 "ann" [ message 1 "Looking." ] [] [ search 2 1 "a" 1, bos (search 3 1 "b" 1), bos (search 4 1 "c" 1) ]
                        |> shape
                        |> Expect.equal [ "day", "group1", "search1", "search2" ]
            , test "one search: a quiet line, one sentence, not a message, a link to the Desk" <|
                \_ ->
                    opened [ message 1 "Looking." ] [] [ search 2 1 "zoom" 1 ]
                        |> html
                        |> Expect.all
                            [ Query.findAll [ class "av-search-line" ] >> Query.count (Expect.equal 1)
                            , Query.find [ class "av-search-line" ] >> Query.has [ text "The deployer searched docs for “", text "” · 1 found" ]
                            , Query.find [ class "av-search-line" ] >> Query.find [ tag "bdi" ] >> Query.has [ text "zoom" ]

                            -- Not read out as it arrives; its time (its tip) by the keyboard too.
                            , Query.find [ class "av-search-line" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-live" "off") ]
                            , Query.find [ tag "a", class "av-search-line-btn" ] >> Query.has [ attribute (Html.Attributes.href (SearchAddress.address Config.defaults.pageBase { id = 2, q = "zoom", place = "docs" })), attribute (Html.Attributes.attribute "data-tip" "Open in Search: as it is now, not as it was at 12:00 am") ]
                            , Query.find [ class "av-search-line" ] >> Query.hasNot [ tag "button" ]
                            , Query.find [ class "av-search-line" ] >> Query.hasNot [ class "is-none" ]
                            , Query.findAll [ class "av-msg" ] >> Query.count (Expect.equal 1)
                            ]
            , test "a search that found nothing is dimmed and says so" <|
                \_ ->
                    opened [ message 1 "Looking." ] [] [ search 2 1 "zoom" 0 ]
                        |> html
                        |> Query.find [ class "av-search-line-btn" ]
                        |> Query.has [ class "is-none", text "” · nothing found" ]
            , test "a fold is one button that says it all, closed; pressed, it lists each search; pressed again, it closes" <|
                \_ ->
                    let
                        model =
                            opened [ message 1 "Looking." ] [] [ search 2 1 "crop" 5, search 3 1 "44px" 0 ]

                        press m =
                            m
                                |> html
                                |> Query.find [ tag "button", class "av-search-line-btn" ]
                                |> Event.simulate Event.click
                                |> Event.toResult
                                |> Result.map (\msg -> step msg m)
                                |> Result.withDefault m
                    in
                    Expect.all
                        [ html >> Query.findAll [ class "av-search-line" ] >> Query.count (Expect.equal 1)
                        , html >> Query.find [ tag "button", class "av-search-line-btn" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-label" "The deployer searched 2 times: crop, 44px"), text "The deployer searched 2 times: ", attribute (Html.Attributes.attribute "aria-expanded" "false") ]
                        , html >> Query.find [ tag "button", class "av-search-line-btn" ] >> Query.findAll [ tag "bdi" ] >> Query.count (Expect.equal 2)
                        , html >> Query.find [ class "av-search-line" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-live" "off") ]
                        , html >> Query.hasNot [ class "av-search-steps" ]
                        , press >> html >> Query.find [ tag "button", class "av-search-line-btn" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-expanded" "true"), attribute (Html.Attributes.attribute "aria-controls" "av-search-steps-2") ]
                        , press >> html >> Query.find [ class "av-search-steps" ] >> Query.has [ attribute (Html.Attributes.id "av-search-steps-2") ]
                        , press >> html >> Query.findAll [ class "av-search-step" ] >> Query.count (Expect.equal 2)

                        -- Two stops, open: the button and the list. The rows are links no Tab stops at.
                        , press >> html >> Query.find [ class "av-search-steps" ] >> Query.has [ attribute (Html.Attributes.tabindex 0) ]
                        , press >> html >> Query.findAll [ tag "a", class "av-search-step-row", attribute (Html.Attributes.tabindex -1) ] >> Query.count (Expect.equal 2)
                        , press >> html >> Query.find [ attribute (Html.Attributes.id "av-search-step-3") ] >> Query.has [ attribute (Html.Attributes.href (SearchAddress.address Config.defaults.pageBase { id = 3, q = "44px", place = "docs" })) ]
                        , press >> html >> Query.findAll [ class "av-search-step" ] >> Query.first >> Query.has [ text "crop", text "in docs", text "5 found" ]
                        , press >> html >> Query.findAll [ class "av-search-step" ] >> Query.index 1 >> Query.has [ class "is-none", text "44px", text "nothing found" ]
                        , press >> press >> html >> Query.hasNot [ class "av-search-steps" ]
                        ]
                        model
            , test "a live search is a new line; the next of the same agent folds into it, the fold kept open" <|
                \_ ->
                    let
                        one =
                            opened [ message 1 "Looking." ] [] [] |> step (Incoming (live 2 "crop" 5))

                        two =
                            one |> step (Incoming (live 3 "44px" 0))

                        three =
                            two |> step (SearchFold 2) |> step (Incoming (live 4 "handle" 1))
                    in
                    Expect.all
                        [ \_ -> one |> html |> Query.find [ class "av-search-line" ] |> Query.has [ text "The deployer searched docs for “", text "crop", text "” · 5 found" ]
                        , \_ -> two |> html |> Query.findAll [ class "av-search-line" ] |> Query.count (Expect.equal 1)
                        , \_ -> two |> html |> Query.find [ tag "button", class "av-search-line-btn" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-label" "The deployer searched 2 times: crop, 44px") ]
                        , \_ -> three |> html |> Query.findAll [ class "av-search-step" ] |> Query.count (Expect.equal 3)

                        -- Heard twice (a line already here), it is one.
                        , \_ -> three |> step (Incoming (live 4 "handle" 1)) |> html |> Query.findAll [ class "av-search-step" ] |> Query.count (Expect.equal 3)
                        ]
                        ()
            , test "a fold names three searches and how many more, each query in its own direction" <|
                \_ ->
                    opened [ message 1 "Looking." ] [] [ search 2 1 "crop" 5, search 3 1 "44px" 0, search 4 1 "שלום" 1, search 5 1 "d" 1, search 6 1 "e" 1 ]
                        |> html
                        |> Query.find [ tag "button", class "av-search-line-btn" ]
                        |> Expect.all
                            [ Query.findAll [ tag "bdi" ] >> Query.count (Expect.equal 3)
                            , Query.findAll [ tag "bdi" ] >> Query.index 2 >> Query.has [ text "שלום" ]
                            , Query.has [ text ", +2", attribute (Html.Attributes.attribute "aria-label" "The deployer searched 5 times: crop, 44px, שלום, +2") ]
                            ]
            , test "an open fold's rows: the words, where, how many, and the time by the keyboard" <|
                \_ ->
                    opened [ message 1 "Looking." ] [] [ search 2 1 "crop" 5, search 3 1 "44px" 0 ]
                        |> step (SearchFold 2)
                        |> html
                        |> Query.findAll [ class "av-search-step-row" ]
                        |> Query.first
                        |> Expect.all
                            [ Query.has [ attribute (Html.Attributes.attribute "data-tip" "Open in Search: as it is now, not as it was at 12:00 am") ]
                            , Query.hasNot [ attribute (Html.Attributes.tabindex 0) ]
                            , Query.find [ tag "bdi" ] >> Query.has [ text "crop" ]
                            , Query.has [ text "in docs" ]

                            -- Its time is said to a screen reader.
                            , Query.find [ class "sr-only" ] >> Query.has [ text ", 12:00 am" ]
                            ]
            , test "an open fold is one stop for the keyboard, however many rows it has" <|
                \_ ->
                    opened [ message 1 "Looking." ] [] (List.map (\n -> search (n + 1) 1 ("q" ++ String.fromInt n) 1) (List.range 1 40))
                        |> step (SearchFold 2)
                        |> html
                        |> Query.find [ class "av-search-line" ]
                        |> Expect.all
                            [ Query.findAll [ class "av-search-step" ] >> Query.count (Expect.equal 40)

                            -- The button and the list: two stops.
                            , Query.findAll [ attribute (Html.Attributes.tabindex 0) ] >> Query.count (Expect.equal 1)
                            , Query.find [ class "av-search-steps" ] >> Query.has [ attribute (Html.Attributes.tabindex 0), attribute (Html.Attributes.attribute "aria-label" "The deployer's searches") ]

                            -- Its rows are links to the Search Desk no Tab stops at: the arrows reach them.
                            , Query.findAll [ tag "a" ] >> Query.count (Expect.equal 40)
                            , Query.findAll [ tag "a", attribute (Html.Attributes.tabindex -1) ] >> Query.count (Expect.equal 40)
                            ]
            , test "a read that was on its way while a search was heard does not take the search away" <|
                \_ ->
                    let
                        page found =
                            GotThread 0 (Ok { role = "owner", me = "ann", thread = thread, shortcuts = [], messages = [ message 1 "Looking." ], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = found, record = Nothing })

                        ids m =
                            m |> html |> Query.findAll [ class "av-search-line" ] |> Query.count (Expect.equal 1)

                        heard =
                            opened [ message 1 "Looking." ] [] [ search 2 1 "crop" 5 ] |> step (Incoming (live 3 "44px" 0))
                    in
                    Expect.all
                        [ -- The read was written before the second search: it is kept, folded with the first.
                          \_ -> heard |> step (page [ search 2 1 "crop" 5 ]) |> html |> Query.find [ tag "button", class "av-search-line-btn" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-label" "The deployer searched 2 times: crop, 44px") ]

                        -- A read that has it too shows it once.
                        , \_ -> heard |> step (page [ search 2 1 "crop" 5, search 3 1 "44px" 0 ]) |> ids
                        , \_ -> SearchLines.readAgain 1 [ search 2 1 "a" 1, search 3 1 "b" 1 ] [ search 2 1 "a" 1, search 3 1 "b" 1 ] |> List.map .id |> Expect.equal [ 2, 3 ]

                        -- One the thread dropped (older than what the read found) is gone; a newer one stays.
                        , \_ -> SearchLines.readAgain 1 [ search 5 1 "c" 1 ] [ search 2 1 "a" 1, search 5 1 "c" 1, search 7 1 "d" 1 ] |> List.map .id |> Expect.equal [ 5, 7 ]
                        , \_ -> SearchLines.readAgain 1 [] [ search 7 1 "d" 1 ] |> List.map .id |> Expect.equal [ 7 ]
                        ]
                        ()
            , test "a read whose page holds no line drops the lines held from before its page" <|
                \_ ->
                    let
                        -- Two lines after message 1; the socket was cut, 60
                        -- messages were said, and the read gives the newest 50.
                        said =
                            List.map (\n -> message n "More.") (List.range 12 61)

                        page found events =
                            GotThread 0 (Ok { role = "owner", me = "ann", thread = thread, shortcuts = [], messages = said, more = True, people = [], reactionKinds = [], docEvents = events, searchEvents = found, record = Nothing })

                        held =
                            opened [ message 1 "Looking." ] [ docEvent 4 1 4000 ] [ search 2 1 "crop" 5, search 3 1 "44px" 0 ]
                    in
                    Expect.all
                        [ \_ -> held |> html |> Query.findAll [ class "av-search-line" ] |> Query.count (Expect.equal 1)
                        , \_ -> held |> step (page [] []) |> html |> Query.findAll [ class "av-search-line" ] |> Query.count (Expect.equal 0)

                        -- The quiet doc lines the same.
                        , \_ -> held |> html |> Query.findAll [ class "av-doc-line" ] |> Query.count (Expect.equal 1)
                        , \_ -> held |> step (page [] []) |> html |> Query.findAll [ class "av-doc-line" ] |> Query.count (Expect.equal 0)

                        -- One heard since, after the read's newest message, is kept.
                        , \_ -> SearchLines.readAgain 61 [] [ search 2 1 "a" 1, search 9 61 "b" 1 ] |> List.map .id |> Expect.equal [ 9 ]
                        , \_ -> SearchLines.readAgain 61 [] [ docEvent 4 1 4000, docEvent 9 61 9000 ] |> List.map .id |> Expect.equal [ 9 ]

                        -- A doc's change heard while the read was on its way stays; one the read has is shown once, as read.
                        , \_ ->
                            opened [ message 1 "Looking." ] [] []
                                |> step (Incoming (liveDoc 5))
                                |> step (GotThread 0 (Ok { role = "owner", me = "ann", thread = thread, shortcuts = [], messages = [ message 1 "Looking." ], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }))
                                |> html
                                |> Query.findAll [ class "av-doc-line" ]
                                |> Query.count (Expect.equal 1)
                        , \_ -> SearchLines.readAgain 1 [ docEvent 4 1 4000 ] [ docEvent 4 1 4000, docEvent 5 1 5000 ] |> List.map .id |> Expect.equal [ 4, 5 ]
                        ]
                        ()
            , test "a search of another thread is not this thread's line" <|
                \_ ->
                    opened [ message 1 "Looking." ] [] []
                        |> step (Incoming (E.object [ ( "type", E.string "search_event" ), ( "payload", wire 2 8 "crop" 5 ) ]))
                        |> html
                        |> Query.hasNot [ class "av-search-line" ]
            ]
        ]
