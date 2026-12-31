module SearchDeskTest exposing (suite)

{-| The Search Desk (docs/client.md, "The Search Desk"): its address, what
is selected and how keys move it, what Escape goes back to, what the
server says, and the Desk itself: rows kept until the next arrive, an
answer to an older asking dropped, a key that waits for its rows, the
selection that survives them, and the page under it left as it was.
-}

import Expect
import Html
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (attribute, class, id, tag, text)
import Time
import Url
import Workspace.Api as W
import Workspace.Composer as Composer
import Workspace.Config as Config
import Workspace.DocsPane as DocsPane
import Workspace.Found as Found
import Workspace.Http as Http
import Workspace.Page as Page
import Workspace.Route as Route
import Workspace.Search.Address as Address exposing (Kinds(..), Pick(..), State(..))
import Workspace.Search.Api as Api exposing (Hit(..))
import Workspace.Search.Ask as Ask
import Workspace.Search.Back as Back
import Workspace.Search.Desk as Desk exposing (Msg(..), Out(..))
import Workspace.Search.Select as Select exposing (Press(..))


empty : Address.Address
empty =
    Address.empty


rows : List Select.Row
rows =
    [ { pick = Thread 7, messages = [ 71, 72 ] }
    , { pick = Doc "pictures", messages = [] }
    , { pick = Thread 9, messages = [ 91 ] }
    ]


thread : Int -> String -> W.Thread
thread n title =
    { id = n, title = title, lastMessageMs = 1000, lastMessageId = 1, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Just "sam", starterAgent = Nothing, messages = 1, releases = 0, participants = [], pinned = False }


message : Int -> Int -> String -> W.Message
message n threadId body =
    { id = n, threadId = threadId, kind = "text", author = W.Agent { id = Nothing, name = "Agent" }, body = body, replies = [], card = Nothing, images = [], at = 1, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


opened : W.Thread -> List W.Message -> W.ThreadPage
opened t messages =
    { role = "owner", me = "sam", thread = t, shortcuts = [], messages = messages, more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }


threadHit : Int -> List Int -> Hit
threadHit n found =
    ThreadHit
        { found = { thread = thread n ("thread-" ++ String.fromInt n), record = Nothing, matchedIn = [ "message" ], title = [ "thread-" ++ String.fromInt n ], summary = Nothing, questions = [] }
        , messageCount = List.length found + 3
        , some = False
        , messages = List.map (\m -> { id = m, author = W.Agent { id = Nothing, name = "Agent" }, at = 1, aside = False, parts = [ "the ", "crop", " box" ] }) found
        }


docHit : String -> Hit
docHit slug =
    DocHit { slug = slug, title = "Pictures", at = 1, matchedIn = [ "body" ], questions = [], snippets = [ { heading = Just "The crop", parts = [ "every ", "crop", " is square" ] } ] }


answer : List Hit -> Api.Answer
answer found =
    { hits = found, matched = "all", count = List.length found, docs = 1, threads = 2, skills = 0, read = { q = "crop", near = Nothing, maybe = Nothing, from = Nothing, noTags = [], skillsOut = Nothing }, next = Nothing }


three : Api.Answer
three =
    answer [ threadHit 7 [ 71, 72 ], docHit "pictures", threadHit 9 [ 91 ] ]


ctx : Desk.Context
ctx =
    { config = Config.defaults, focus = \_ -> Cmd.none, find = \_ -> Cmd.none, pane = \_ -> Cmd.none, keep = \_ -> Cmd.none }


step : Desk.Msg -> Desk.Model -> Desk.Model
step msg model =
    Desk.update ctx msg model |> (\( next, _, _ ) -> next)


out : Desk.Msg -> Desk.Model -> Desk.Out
out msg model =
    Desk.update ctx msg model |> (\( _, _, o ) -> o)


arrive : String -> Desk.Model -> Desk.Model
arrive query model =
    Desk.arrive ctx query model |> (\( next, _, _ ) -> next)


{-| The Desk up, "crop" typed and settled: asked, not answered.
-}
opensDoc : Desk.Out -> Maybe String
opensDoc o =
    case o of
        OpenDoc slug _ ->
            Just slug

        _ ->
            Nothing


asked : Desk.Model
asked =
    Desk.init |> arrive "" |> step (Typed "crop") |> (\m -> step (Settled m.typed) m)


{-| And answered: three rows, the first selected.
-}
shown : Desk.Model
shown =
    asked |> step (Got 1 (Ok three))


picked : Desk.Model -> ( Maybe Pick, Maybe Int )
picked model =
    ( model.address.pick, model.address.message )


view : Desk.Model -> Query.Single Desk.Msg
view model =
    Desk.view
        { config = Config.defaults
        , zone = Time.utc
        , now = 200000000
        , people = []
        , threads = [ thread 7 "thread-7" ]
        , toMsg = identity
        , thread = \_ _ -> []
        , head = \_ -> Html.text ""
        , authorName = \_ -> "Agent"
        , backTo = \t -> "/workspace/t/" ++ String.fromInt (Maybe.withDefault 0 t)
        }
        model
        |> Query.fromHtml


pageStep : Page.Msg -> Page.Model -> Page.Model
pageStep msg model =
    Page.update msg model |> (\( next, _, _ ) -> next)


pageOut : Page.Msg -> Page.Model -> Page.Out
pageOut msg model =
    Page.update msg model |> (\( _, _, o ) -> o)


{-| A thread open, with words in its composer.
-}
onThread : Page.Model
onThread =
    Page.init Config.defaults (Route.Thread 7)
        |> Tuple.first
        |> pageStep (Page.GotListing 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ thread 7 "thread-7" ], more = Nothing, people = [] }))
        |> pageStep (Page.GotThread 0 (Ok (opened (thread 7 "thread-7") [ message 71 7 "the crop box", message 72 7 "crop again" ])))
        |> pageStep (Page.DraftChanged (Just (Composer.Thread 7)) "half a thought")


go : Route.Route -> Page.Model -> Page.Model
go at model =
    Page.open at model |> Tuple.first


suite : Test
suite =
    describe "The Search Desk"
        [ describe "its address"
            [ test "the empty Desk is no query; every part is said once, in one order" <|
                \_ ->
                    Expect.all
                        [ \_ -> Address.toQuery empty |> Expect.equal ""
                        , \_ ->
                            Address.toQuery { empty | q = "crop box", kinds = Threads, state = Archived, from = Just "mara", pick = Just (Thread 12), message = Just 45, exact = True, agentSearch = Just 3 }
                                |> Expect.equal "q=crop%20box&in=threads&state=archived&from=mara&thread=12&m=45&exact=1&agent_search=3"
                        , \_ -> Address.toQuery { empty | q = "zoom", pick = Just (Doc "pictures"), message = Just 4 } |> Expect.equal "q=zoom&doc=pictures"
                        ]
                        ()
            , test "what is written is what is read back" <|
                \_ ->
                    [ empty
                    , { empty | q = "crop box" }
                    , { empty | q = "a&b=c d+e \"f\" %", kinds = Docs }
                    , { empty | q = "x", kinds = Threads, state = Address.Open, from = Just "bo yer", pick = Just (Thread 3), message = Just 9 }
                    , { empty | q = "x", pick = Just (Doc "a-doc-1"), exact = True, agentSearch = Just 77 }
                    ]
                        |> List.map (\a -> Address.fromQuery (Address.toQuery a))
                        |> Expect.equal
                            [ empty
                            , { empty | q = "crop box" }
                            , { empty | q = "a&b=c d+e \"f\" %", kinds = Docs }
                            , { empty | q = "x", kinds = Threads, state = Address.Open, from = Just "bo yer", pick = Just (Thread 3), message = Just 9 }
                            , { empty | q = "x", pick = Just (Doc "a-doc-1"), exact = True, agentSearch = Just 77 }
                            ]
            , test "the other builder's link is read as it is written: q, in, agent_search" <|
                \_ ->
                    Address.fromQuery ("q=" ++ Url.percentEncode "handle size" ++ "&in=threads&agent_search=12")
                        |> Expect.equal { empty | q = "handle size", kinds = Threads, agentSearch = Just 12 }
            , test "a plus is a space; what it does not know it leaves out; it never fails" <|
                \_ ->
                    Expect.all
                        [ \_ -> Address.fromQuery "q=crop+box" |> .q |> Expect.equal "crop box"
                        , \_ -> Address.fromQuery "in=everything&state=closed&thread=abc&m=7&doc=Not%20A%20Slug&exact=yes&agent_search=-4&zzz=1" |> Expect.equal empty
                        , \_ -> Address.fromQuery "&&=&q" |> Expect.equal empty
                        , \_ -> Address.fromQuery "q=x&m=7" |> .message |> Expect.equal Nothing
                        , \_ -> Address.fromQuery "q=x&thread=3&doc=a" |> .pick |> Expect.equal (Just (Thread 3))
                        ]
                        ()
            , test "two addresses are the same search whatever is picked in them; the words are trimmed" <|
                \_ ->
                    Expect.all
                        [ \_ -> Address.sameSearch { empty | q = "crop", pick = Just (Thread 1) } { empty | q = "crop ", pick = Just (Doc "x"), agentSearch = Just 1 } |> Expect.equal True
                        , \_ -> Address.sameSearch { empty | q = "crop" } { empty | q = "crop", kinds = Docs } |> Expect.equal False
                        , \_ -> Address.sameSearch { empty | q = "crop" } { empty | q = "crop", exact = True } |> Expect.equal False
                        , \_ -> Address.sameSearch { empty | q = "crop" } { empty | q = "crop", from = Just "mara" } |> Expect.equal False
                        ]
                        ()
            , test "the page knows the address: `<base>/search`, its query kept" <|
                \_ ->
                    Expect.all
                        [ \_ -> Route.fromPath "/w/harbor" "/w/harbor/search" |> Expect.equal (Just (Route.Search ""))
                        , \_ ->
                            Url.fromString "https://aveline.test/w/harbor/search?q=crop&in=docs"
                                |> Maybe.andThen (Route.fromUrl "/w/harbor")
                                |> Expect.equal (Just (Route.Search "q=crop&in=docs"))
                        , \_ -> Route.toPath "/w/harbor" (Route.Search "q=crop") |> Expect.equal "/w/harbor/search?q=crop"
                        , \_ -> Route.toPath "/w/harbor" (Route.Search "") |> Expect.equal "/w/harbor/search"
                        ]
                        ()
            ]
        , describe "what is selected"
            [ test "results arrive: the row still there keeps the selection, and its message" <|
                \_ ->
                    Expect.all
                        [ \_ -> Select.keep True rows { pick = Just (Thread 9), message = Just 91 } |> Expect.equal { pick = Just (Thread 9), message = Just 91 }
                        , \_ -> Select.keep True (List.reverse rows) { pick = Just (Doc "pictures"), message = Nothing } |> Expect.equal { pick = Just (Doc "pictures"), message = Nothing }

                        -- A message the row no longer shows is still the one: the pane has it.
                        , \_ -> Select.keep True rows { pick = Just (Thread 7), message = Just 70 } |> Expect.equal { pick = Just (Thread 7), message = Just 70 }
                        , \_ -> Select.keep True rows { pick = Just (Thread 7), message = Nothing } |> Expect.equal { pick = Just (Thread 7), message = Just 71 }
                        ]
                        ()
            , test "other words: the row stays, its message is the row's first for the new words, never the old one" <|
                \_ ->
                    Expect.all
                        [ \_ -> Select.keep False rows { pick = Just (Thread 7), message = Just 70 } |> Expect.equal { pick = Just (Thread 7), message = Just 71 }
                        , \_ -> Select.keep False rows { pick = Just (Thread 7), message = Just 72 } |> Expect.equal { pick = Just (Thread 7), message = Just 71 }
                        , \_ -> Select.keep False [ { pick = Thread 7, messages = [] } ] { pick = Just (Thread 7), message = Just 70 } |> Expect.equal { pick = Just (Thread 7), message = Nothing }
                        , \_ -> Select.keep False rows { pick = Just (Doc "pictures"), message = Nothing } |> Expect.equal { pick = Just (Doc "pictures"), message = Nothing }
                        ]
                        ()
            , test "a thread's matches arrive: the message is one of them (the row's own first, else the nearest)" <|
                \_ ->
                    Expect.all
                        [ \_ -> Select.settle [ 60, 71, 80 ] [ 71, 72 ] (Just 71) |> Expect.equal (Just 71)
                        , \_ -> Select.settle [ 60, 72, 80 ] [ 71, 72 ] (Just 500) |> Expect.equal (Just 72)
                        , \_ -> Select.settle [ 60, 80 ] [ 71, 72 ] (Just 75) |> Expect.equal (Just 80)
                        , \_ -> Select.settle [ 60, 80 ] [] Nothing |> Expect.equal (Just 60)
                        , \_ -> Select.settle [] [ 71 ] (Just 71) |> Expect.equal (Just 71)
                        , \_ -> Select.settle [] [] Nothing |> Expect.equal Nothing
                        ]
                        ()
            , test "the last row: down from it asks for more" <|
                \_ ->
                    Expect.all
                        [ \_ -> Select.atLast rows { pick = Just (Thread 9), message = Just 91 } |> Expect.equal True
                        , \_ -> Select.atLast rows { pick = Just (Thread 7), message = Just 71 } |> Expect.equal False
                        , \_ -> Select.atLast [] { pick = Nothing, message = Nothing } |> Expect.equal False
                        ]
                        ()
            , test "the row gone: the first row and its first message; no rows, nothing" <|
                \_ ->
                    Expect.all
                        [ \_ -> Select.keep True rows { pick = Just (Thread 4), message = Just 41 } |> Expect.equal { pick = Just (Thread 7), message = Just 71 }
                        , \_ -> Select.keep True rows { pick = Nothing, message = Nothing } |> Expect.equal { pick = Just (Thread 7), message = Just 71 }
                        , \_ -> Select.keep True [] { pick = Just (Thread 7), message = Just 71 } |> Expect.equal { pick = Nothing, message = Nothing }
                        ]
                        ()
            , test "up and down go a row at a time and stop at the ends" <|
                \_ ->
                    let
                        first =
                            { pick = Just (Thread 7), message = Just 72 }
                    in
                    Expect.all
                        [ \_ -> Select.move 1 rows first |> Expect.equal { pick = Just (Doc "pictures"), message = Nothing }
                        , \_ -> Select.move 1 rows first |> Select.move 1 rows |> Expect.equal { pick = Just (Thread 9), message = Just 91 }
                        , \_ -> Select.move 1 rows first |> Select.move 1 rows |> Select.move 1 rows |> Expect.equal { pick = Just (Thread 9), message = Just 91 }
                        , \_ -> Select.move -1 rows first |> Expect.equal first
                        , \_ -> Select.move 1 rows { pick = Nothing, message = Nothing } |> Expect.equal { pick = Just (Thread 7), message = Just 71 }
                        , \_ -> Select.move 1 [] first |> Expect.equal { pick = Nothing, message = Nothing }
                        ]
                        ()
            , test "left and right step through a thread's matches, oldest first, and stop at the ends" <|
                \_ ->
                    Expect.all
                        [ \_ -> Select.step 1 [ 3, 5, 9 ] (Just 5) |> Expect.equal (Just 9)
                        , \_ -> Select.step 1 [ 3, 5, 9 ] (Just 9) |> Expect.equal (Just 9)
                        , \_ -> Select.step -1 [ 3, 5, 9 ] (Just 5) |> Expect.equal (Just 3)
                        , \_ -> Select.step -1 [ 3, 5, 9 ] (Just 3) |> Expect.equal (Just 3)

                        -- From a message that is not a match: the next one that way.
                        , \_ -> Select.step 1 [ 3, 5, 9 ] (Just 4) |> Expect.equal (Just 5)
                        , \_ -> Select.step -1 [ 3, 5, 9 ] (Just 4) |> Expect.equal (Just 3)
                        , \_ -> Select.step 1 [ 3, 5, 9 ] (Just 12) |> Expect.equal (Just 9)
                        , \_ -> Select.step 1 [ 3, 5, 9 ] Nothing |> Expect.equal (Just 3)
                        , \_ -> Select.step -1 [ 3, 5, 9 ] Nothing |> Expect.equal (Just 9)
                        , \_ -> Select.step 1 [] (Just 4) |> Expect.equal (Just 4)
                        ]
                        ()
            , test "where a message is among them: \"2 of 3\"" <|
                \_ ->
                    Expect.all
                        [ \_ -> Select.place [ 3, 5, 9 ] (Just 5) |> Expect.equal (Just ( 2, 3 ))
                        , \_ -> Select.place [ 3, 5, 9 ] (Just 4) |> Expect.equal Nothing
                        , \_ -> Select.place [ 3, 5, 9 ] Nothing |> Expect.equal Nothing
                        ]
                        ()
            , test "keys that waited run in order on the rows that arrived; Enter opens what is then selected and drops the rest" <|
                \_ ->
                    let
                        none =
                            { pick = Nothing, message = Nothing }
                    in
                    Expect.all
                        [ \_ -> Select.run rows [ Down, Down ] (Select.keep True rows none) |> Expect.equal ( { pick = Just (Thread 9), message = Just 91 }, False )
                        , \_ -> Select.run rows [ Down, Enter, Down ] (Select.keep True rows none) |> Expect.equal ( { pick = Just (Doc "pictures"), message = Nothing }, True )
                        , \_ -> Select.run [] [ Enter ] none |> Expect.equal ( none, False )

                        -- A step through a thread's matches is of the thread before: not taken.
                        , \_ -> Select.run rows [ Right, Left ] (Select.keep True rows none) |> Expect.equal ( { pick = Just (Thread 7), message = Just 71 }, False )
                        , \_ -> List.foldl Select.queue [] (List.repeat 20 Down) |> List.length |> Expect.equal 8
                        ]
                        ()
            , test "whose a key is: up and down always; left and right the caret's in the box, the matches' once stepping or with the caret at the end" <|
                \_ ->
                    Expect.all
                        [ \_ -> Select.key { atEnd = False, stepping = False, on = "INPUT" } "ArrowDown" |> Expect.equal (Just Down)
                        , \_ -> Select.key { atEnd = False, stepping = False, on = "INPUT" } "ArrowLeft" |> Expect.equal Nothing
                        , \_ -> Select.key { atEnd = False, stepping = False, on = "INPUT" } "ArrowRight" |> Expect.equal Nothing

                        -- The caret after the last letter: right has nowhere to go, so it is the next match.
                        , \_ -> Select.key { atEnd = True, stepping = False, on = "INPUT" } "ArrowRight" |> Expect.equal (Just Right)

                        -- Left there is the caret's (a typo is fixed by the arrows) ...
                        , \_ -> Select.key { atEnd = True, stepping = False, on = "INPUT" } "ArrowLeft" |> Expect.equal Nothing

                        -- ... unless the last key stepped: then both go on stepping.
                        , \_ -> Select.key { atEnd = True, stepping = True, on = "INPUT" } "ArrowLeft" |> Expect.equal (Just Left)
                        , \_ -> Select.key { atEnd = False, stepping = True, on = "INPUT" } "ArrowRight" |> Expect.equal (Just Right)
                        , \_ -> Select.key { atEnd = False, stepping = False, on = "DIV" } "ArrowRight" |> Expect.equal (Just Right)
                        , \_ -> Select.key { atEnd = False, stepping = True, on = "SELECT" } "ArrowDown" |> Expect.equal Nothing
                        , \_ -> Select.key { atEnd = False, stepping = True, on = "SELECT" } "ArrowRight" |> Expect.equal Nothing
                        , \_ -> Select.key { atEnd = False, stepping = False, on = "INPUT" } "Enter" |> Expect.equal (Just Enter)
                        , \_ -> Select.key { atEnd = False, stepping = False, on = "BUTTON" } "Enter" |> Expect.equal Nothing
                        , \_ -> Select.key { atEnd = False, stepping = False, on = "A" } "Enter" |> Expect.equal Nothing
                        , \_ -> Select.key { atEnd = False, stepping = False, on = "INPUT" } "a" |> Expect.equal Nothing
                        ]
                        ()
            ]
        , describe "what Escape goes back to"
            [ test "opened from a page of this visit: the browser's Back; opened cold: the agent's search's thread, else the chat" <|
                \_ ->
                    Expect.all
                        [ \_ -> Back.escape { came = Just "/w/harbor/t/7", thread = Just 3 } |> Expect.equal Back.History
                        , \_ -> Back.escape { came = Nothing, thread = Just 3 } |> Expect.equal (Back.Thread 3)
                        , \_ -> Back.escape { came = Nothing, thread = Nothing } |> Expect.equal Back.Chat
                        ]
                        ()
            , test "where it came from: remembered as the Desk opens, kept while it is moved in, forgotten when it is left" <|
                \_ ->
                    Expect.all
                        [ \_ -> Back.opened { before = Just "/t/7", wasDesk = False, isDesk = True } Nothing |> Expect.equal (Just "/t/7")
                        , \_ -> Back.opened { before = Just "/search?q=a", wasDesk = True, isDesk = True } (Just "/t/7") |> Expect.equal (Just "/t/7")
                        , \_ -> Back.opened { before = Just "/search?q=a", wasDesk = True, isDesk = True } Nothing |> Expect.equal Nothing
                        , \_ -> Back.opened { before = Just "/search?q=a", wasDesk = True, isDesk = False } (Just "/t/7") |> Expect.equal Nothing
                        ]
                        ()
            ]
        , describe "what the server says"
            [ test "a search's answer: a doc and a thread, how it was read" <|
                \_ ->
                    D.decodeString Api.answerDecoder """{"results":[
                        {"kind":"doc","slug":"pictures","title":"Pictures","tags":[],"version":2,"orientation":false,"by":{"kind":"user","name":"mara"},"at_ms":5,"matched_in":["body"],"matched_questions":[{"text":"How do I crop?","parts":["How do I ","crop","?"]}],"snippets":[{"heading":"The crop","text":"x","parts":["a ","crop",""]}]},
                        {"kind":"thread","id":7,"title":"logo","last_message_ms":9,"last_message_id":3,"archived":true,"matched_in":["message"],"title_parts":["logo"],"summary_parts":null,"matched_questions":[],"message_count":4,
                         "found_messages":[{"id":71,"kind":"text","author":{"kind":"agent","agent_id":null,"name":"Agent"},"at_ms":8,"aside":true,"text":"x","parts":["the ","crop",""]}]}],
                        "matched":"near","count":2,"counts":{"docs":1,"threads":1},
                        "read":{"q":"crpo","near":"crop","in":"all","state":"all","from":{"written":"zed","kind":null,"id":null,"name":null}}}"""
                        |> Result.map
                            (\a ->
                                ( ( List.map Api.pickOf a.hits, a.matched, ( a.count, a.docs, a.threads ) )
                                , a.read
                                , Api.rows a.hits
                                )
                            )
                        |> Expect.equal
                            (Ok
                                ( ( [ Doc "pictures", Thread 7 ], "near", ( 2, 1, 1 ) )
                                , { q = "crpo", near = Just "crop", maybe = Nothing, from = Just { written = "zed", known = False }, noTags = [], skillsOut = Nothing }
                                , [ { pick = Doc "pictures", messages = [] }, { pick = Thread 7, messages = [ 71 ] } ]
                                )
                            )
            , test "an answer with nothing but its results still reads" <|
                \_ ->
                    D.decodeString Api.answerDecoder """{"results":[]}"""
                        |> Result.map (\a -> ( a.matched, a.count, a.read.near ))
                        |> Expect.equal (Ok ( "all", 0, Nothing ))
            , test "an agent's search, as its door says it: whose it was in words" <|
                \_ ->
                    let
                        by kind for =
                            D.decodeString Api.agentSearchDecoder
                                ("""{"search":{"id":4,"thread_id":9,"after_id":3,"q":"crop","in":"threads","found":5,"at_ms":77,"by":{"kind":\""""
                                    ++ kind
                                    ++ """","name":"builder","agent_key_id":"k1","for":"""
                                    ++ for
                                    ++ "}}}"
                                )
                    in
                    Expect.all
                        [ \_ -> by "deployer" "null" |> Expect.equal (Ok { id = 4, threadId = 9, q = "crop", place = "threads", found = 5, by = "The deployer", atMs = 77 })
                        , \_ -> by "builder" """{"id":"u1","name":"bodhi"}""" |> Result.map .by |> Expect.equal (Ok "bodhi's agent")
                        , \_ -> D.decodeString Api.agentSearchDecoder """{"error":{"code":"not_found"}}""" |> Result.toMaybe |> Expect.equal Nothing
                        ]
                        ()
            , test "the search's address at the server: the words, the filters, the last word as its beginning; exactly when asked" <|
                \_ ->
                    Expect.all
                        [ \_ -> Api.searchUrl "/papi/w" { empty | q = "crop box" } |> Expect.equal "/papi/w/search?prefix=1&q=crop%20box&in=all&state=all"
                        , \_ -> Api.searchUrl "/papi/w" { empty | q = "x", kinds = Docs, state = Address.Open, from = Just "mara", exact = True, pick = Just (Thread 1) } |> Expect.equal "/papi/w/search?prefix=1&q=x&in=docs&state=open&from=mara&exact=1"
                        ]
                        ()
            , test "the words a result's parts mark: the odd places, lowercase, each once" <|
                \_ -> Api.words [ [ "the ", "Crop", " box ", "crop", "" ], [ "", "Cropped", "" ], [ "plain" ] ] |> Expect.equal [ "crop", "cropped" ]
            , test "marks: odd parts are marked, even parts plain, all of it text" <|
                \_ ->
                    Html.div [] (Found.parts [ "the ", "crop", " <b>box</b>" ])
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.findAll [ tag "mark" ] >> Query.count (Expect.equal 1)
                            , Query.find [ tag "mark" ] >> Query.has [ text "crop", class "av-found-mark" ]
                            , Query.has [ text " <b>box</b>" ]
                            , Query.findAll [ tag "b" ] >> Query.count (Expect.equal 0)
                            ]
            ]
        , describe "typing"
            [ test "a key asks nothing until the typing pauses; then one search, and the address says it" <|
                \_ ->
                    let
                        typed =
                            Desk.init |> arrive "" |> step (Typed "c") |> step (Typed "cr") |> step (Typed "crop")
                    in
                    Expect.all
                        [ \_ -> typed.asked |> Expect.equal Nothing
                        , \_ -> out (Typed "crop b") typed |> Expect.equal None

                        -- A pause of older words is not the pause.
                        , \_ -> step (Settled 1) typed |> .asked |> Expect.equal Nothing
                        , \_ -> step (Settled 3) typed |> .asked |> Maybe.map .seq |> Expect.equal (Just 1)
                        , \_ -> out (Settled 3) typed |> Expect.equal (Replace "q=crop")
                        ]
                        ()
            , test "one search for one question: the address's echo of words half typed asks nothing, and the rest asks once" <|
                \_ ->
                    let
                        typed =
                            Desk.init |> arrive "" |> step (Typed "c") |> step (Typed "cr") |> step (Typed "crop")

                        -- The first key's pause fires with the word whole:
                        -- it writes the address, whose echo comes back.
                        echoed =
                            typed |> step (Settled 1) |> arrive "q=crop"

                        rested =
                            echoed |> step (Settled 3)
                    in
                    Expect.all
                        [ \_ -> out (Settled 1) typed |> Expect.equal (Replace "q=crop")
                        , \_ -> ( echoed.seq, echoed.asked ) |> Expect.equal ( 0, Nothing )
                        , \_ -> ( rested.seq, Maybe.map .key rested.asked /= Nothing ) |> Expect.equal ( 1, True )

                        -- Its own echo, and the same question asked again
                        -- while it is on its way: still the one search.
                        , \_ -> rested |> arrive "q=crop" |> .seq |> Expect.equal 1
                        , \_ -> rested |> step (Settled 3) |> .seq |> Expect.equal 1

                        -- More typed while it is on its way: a new search,
                        -- and the first one's late answer is dropped.
                        , \_ ->
                            rested
                                |> step (Typed "crop box")
                                |> (\m -> step (Settled m.typed) m)
                                |> step (Got 1 (Ok (answer [])))
                                |> (\m -> ( m.seq, Maybe.map .seq m.asked, m.answer == Nothing ))
                                |> Expect.equal ( 2, Just 2, True )

                        -- Try again asks whatever is on its way.
                        , \_ -> rested |> step Again |> .seq |> Expect.equal 2
                        ]
                        ()
            , test "a key that leaves the search the same does not lose the search: a space typed before the rest" <|
                \_ ->
                    let
                        -- "crop", then a space inside the rest: the word's
                        -- own rest is stale by then, and its echo asks nothing.
                        spaced =
                            Desk.init |> arrive "" |> step (Typed "crop") |> step (Typed "crop ")

                        rested =
                            spaced |> step (Settled 1) |> arrive "q=crop" |> step (Settled 2)
                    in
                    Expect.all
                        [ \_ -> ( rested.seq, Maybe.map .seq rested.asked ) |> Expect.equal ( 1, Just 1 )

                        -- On its way, or shown: a space more asks nothing, and starts no rest.
                        , \_ -> rested |> step (Typed "crop  ") |> (\m -> step (Settled m.typed) m) |> .seq |> Expect.equal 1
                        , \_ -> shown |> step (Typed "crop ") |> (\m -> step (Settled m.typed) m) |> .seq |> Expect.equal 1
                        , \_ ->
                            [ Ask.unasked { key = "crop", flying = Nothing, shown = Nothing }
                            , Ask.unasked { key = "crop", flying = Just "crop", shown = Nothing }
                            , Ask.unasked { key = "crop", flying = Nothing, shown = Just "crop" }
                            , Ask.unasked { key = "crop", flying = Just "cro", shown = Just "cr" }
                            ]
                                |> Expect.equal [ True, False, False, True ]
                        ]
                        ()
            , test "one search for one question, by every way in: a word typed slowly, a chip, a link, Back, a late answer" <|
                \_ ->
                    let
                        -- Keys slower than the rest: each key's pause is stale
                        -- by the next key, writes the words so far, and asks nothing.
                        slowly =
                            Desk.init |> arrive "" |> step (Typed "c") |> step (Typed "cr") |> step (Settled 1) |> arrive "q=cr"

                        chip =
                            shown |> step (SetKinds Docs)

                        link =
                            Desk.init |> arrive "q=crop"
                    in
                    Expect.all
                        [ \_ -> ( slowly.seq, slowly.asked ) |> Expect.equal ( 0, Nothing )

                        -- A chip pressed: asked at once, once; its echo and a second press of it ask nothing.
                        , \_ -> ( chip.seq, Maybe.map .seq chip.asked ) |> Expect.equal ( 2, Just 2 )
                        , \_ -> chip |> arrive (Address.toQuery chip.address) |> .seq |> Expect.equal 2
                        , \_ -> chip |> step (SetKinds Docs) |> .seq |> Expect.equal 2

                        -- The answer to the search before the chip, late: dropped.
                        , \_ -> chip |> step (Got 1 (Ok (answer []))) |> (\m -> ( Maybe.map .seq m.asked, Maybe.map .key m.answer == Maybe.map .key shown.answer )) |> Expect.equal ( Just 2, True )

                        -- Arrived by a link: asked once; the same link again while it is on its way, not again.
                        , \_ -> ( link.seq, link |> arrive "q=crop" |> .seq ) |> Expect.equal ( 1, 1 )

                        -- Back to another search's entry: that search, once; forward to the one shown before is asked again (its rows are gone).
                        , \_ -> shown |> arrive "q=box" |> (\m -> ( m.seq, Maybe.map .seq m.asked )) |> Expect.equal ( 2, Just 2 )
                        , \_ -> shown |> arrive "q=box" |> arrive "q=box" |> .seq |> Expect.equal 2

                        -- Back to the address the Desk shows already (answered): nothing asked.
                        , \_ -> shown |> arrive (Address.toQuery shown.address) |> .seq |> Expect.equal 1
                        ]
                        ()
            , test "a Desk put away and come back to at its address asks its search; one up does not" <|
                \_ ->
                    let
                        -- Typed on past the rows shown, then put away
                        -- before the typing rested.
                        away =
                            asked |> step (Got 1 (Ok (answer []))) |> step (Typed "crop box") |> Desk.leave ctx |> Tuple.first

                        back =
                            away |> arrive (Address.toQuery away.address)
                    in
                    Expect.all
                        [ \_ -> Ask.echo { up = False, fresh = False, flying = False, empty = False } |> Expect.equal True
                        , \_ ->
                            [ Ask.echo { up = True, fresh = False, flying = False, empty = False }
                            , Ask.echo { up = False, fresh = True, flying = False, empty = False }
                            , Ask.echo { up = False, fresh = False, flying = True, empty = False }
                            , Ask.echo { up = False, fresh = False, flying = False, empty = True }
                            ]
                                |> Expect.equal [ False, False, False, False ]
                        , \_ ->
                            ( Ask.next { key = "crop", flying = Just "crop" }, Ask.next { key = "crop box", flying = Just "crop" }, Ask.next { key = "crop", flying = Nothing } )
                                |> Expect.equal ( Ask.Wait, Ask.Send, Ask.Send )
                        , \_ ->
                            if Address.isEmpty away.address then
                                Expect.pass

                            else
                                ( away.on, back.seq - away.seq ) |> Expect.equal ( False, 1 )
                        , \_ -> Desk.init |> arrive "q=crop" |> .seq |> Expect.equal 1
                        ]
                        ()
            , test "the answer: its rows, the first one selected with its best message, said in the address" <|
                \_ ->
                    Expect.all
                        [ \_ -> picked shown |> Expect.equal ( Just (Thread 7), Just 71 )
                        , \_ -> Desk.fresh shown |> Expect.equal True
                        , \_ -> out (Got 1 (Ok three)) asked |> Expect.equal (Replace "q=crop&thread=7&m=71")
                        , \_ -> view shown |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)
                        , \_ -> view shown |> Query.find [ id "av-desk-r-t7" ] |> Query.has [ class "is-sel", attribute (Html.Attributes.attribute "aria-selected" "true") ]
                        , \_ -> view shown |> Query.find [ id "av-desk-q" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-activedescendant" "av-desk-r-t7") ]
                        , \_ -> view shown |> Query.find [ id "av-desk-count" ] |> Query.has [ text "3 results · 9 messages" ]
                        ]
                        ()
            , test "no flicker: the rows shown stay while the next search is typed and asked" <|
                \_ ->
                    let
                        typing =
                            shown |> step (Typed "crop box")

                        again =
                            typing |> step (Settled typing.typed)
                    in
                    Expect.all
                        [ \_ -> Desk.fresh typing |> Expect.equal False
                        , \_ -> view typing |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)
                        , \_ -> view again |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)
                        , \_ -> view again |> Query.find [ id "av-desk-list" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-busy" "true") ]
                        , \_ -> view again |> Query.find [ id "av-desk-list" ] |> Query.findAll [ class "av-desk-skel" ] |> Query.count (Expect.equal 0)

                        -- The pane does not move while typing: what it shows is not asked again.
                        , \_ -> typing.pane |> Expect.equal shown.pane
                        , \_ -> picked again |> Expect.equal (picked shown)
                        ]
                        ()
            , test "an answer to an older asking is dropped; one to words since typed over is shown but is not the search's" <|
                \_ ->
                    let
                        second =
                            shown |> step (Typed "crop box") |> (\m -> step (Settled m.typed) m)

                        typedOn =
                            asked |> step (Typed "crop box")
                    in
                    Expect.all
                        [ \_ -> second.asked |> Maybe.map .seq |> Expect.equal (Just 2)
                        , \_ -> step (Got 1 (Ok (answer []))) second |> Expect.equal second
                        , \_ -> step (Got 2 (Ok (answer [ docHit "pictures" ]))) second |> picked |> Expect.equal ( Just (Doc "pictures"), Nothing )
                        , \_ -> step (Got 1 (Ok three)) typedOn |> Desk.fresh |> Expect.equal False
                        , \_ -> step (Got 1 (Ok three)) typedOn |> picked |> Expect.equal ( Nothing, Nothing )
                        , \_ -> step (Got 1 (Ok three)) typedOn |> view |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)
                        ]
                        ()
            , test "emptied: no rows, no pane, nothing asked; the address is the empty Desk's" <|
                \_ ->
                    Expect.all
                        [ \_ -> step (Typed "") shown |> (\m -> ( m.answer, m.pane, picked m )) |> Expect.equal ( Nothing, Nothing, ( Nothing, Nothing ) )
                        , \_ -> out (Typed " ") shown |> Expect.equal (Replace "q=%20")
                        , \_ -> out Clear shown |> Expect.equal (Replace "")
                        , \_ -> step Clear shown |> .address |> Expect.equal empty
                        ]
                        ()
            ]
        , describe "keys"
            [ test "on the search's own rows a key moves at once, and the address follows" <|
                \_ ->
                    Expect.all
                        [ \_ -> shown |> step (Key Down) |> picked |> Expect.equal ( Just (Doc "pictures"), Nothing )
                        , \_ -> shown |> out (Key Down) |> Expect.equal (Replace "q=crop&doc=pictures")
                        , \_ -> shown |> step (Key Down) |> step (Key Down) |> step (Key Down) |> picked |> Expect.equal ( Just (Thread 9), Just 91 )
                        , \_ -> shown |> out (Key Up) |> Expect.equal None
                        ]
                        ()
            , test "fast keys never land on a stale row: pressed while the rows are another search's, they wait for their own" <|
                \_ ->
                    let
                        typing =
                            shown |> step (Typed "box") |> step (Key Down) |> step (Key Down)

                        settled =
                            typing |> step (Settled typing.typed)

                        fresh =
                            answer [ docHit "handles", threadHit 4 [ 41 ], threadHit 9 [ 91 ] ]
                    in
                    Expect.all
                        [ \_ -> picked typing |> Expect.equal (picked shown)
                        , \_ -> typing.waiting |> Expect.equal [ Down, Down ]
                        , \_ -> settled |> step (Got 2 (Ok fresh)) |> picked |> Expect.equal ( Just (Thread 9), Just 91 )
                        , \_ -> settled |> step (Got 2 (Ok fresh)) |> .waiting |> Expect.equal []

                        -- Enter typed ahead opens the first of the new rows, never the old one.
                        , \_ -> shown |> step (Typed "box") |> step (Key Enter) |> (\m -> step (Settled m.typed) m) |> out (Got 2 (Ok fresh)) |> opensDoc |> Expect.equal (Just "handles")
                        , \_ -> shown |> step (Typed "box") |> out (Key Enter) |> Expect.equal None

                        -- The search not reached: the keys that waited are dropped.
                        , \_ -> settled |> step (Got 2 (Err Http.NetworkError)) |> (\m -> ( m.waiting, picked m )) |> Expect.equal ( [], picked shown )
                        ]
                        ()
            , test "the selection survives a refresh of results where its row still is; else the first row" <|
                \_ ->
                    let
                        onNine =
                            shown |> step (Key Down) |> step (Key Down) |> step (SetKinds Threads)
                    in
                    Expect.all
                        [ \_ -> onNine.asked |> Maybe.map .seq |> Expect.equal (Just 2)
                        , \_ -> onNine |> step (Got 2 (Ok (answer [ threadHit 9 [ 91, 92 ], threadHit 7 [ 71 ] ]))) |> picked |> Expect.equal ( Just (Thread 9), Just 91 )
                        , \_ -> onNine |> step (Got 2 (Ok (answer [ threadHit 4 [ 41 ], threadHit 7 [ 71 ] ]))) |> picked |> Expect.equal ( Just (Thread 4), Just 41 )
                        , \_ -> onNine |> step (Got 2 (Ok (answer []))) |> picked |> Expect.equal ( Nothing, Nothing )
                        ]
                        ()
            , test "left and right step through the selected thread's matches once the server has said them" <|
                \_ ->
                    let
                        known =
                            shown |> step (GotMatches 7 (Address.searchKey shown.address) (Ok { ids = [ 60, 71, 72, 80 ], words = [ "crop" ] }))
                    in
                    Expect.all
                        [ \_ -> shown |> step (Key Right) |> picked |> Expect.equal ( Just (Thread 7), Just 71 )
                        , \_ -> known |> step (Key Right) |> picked |> Expect.equal ( Just (Thread 7), Just 72 )
                        , \_ -> known |> step (Key Right) |> step (Key Right) |> step (Key Right) |> picked |> Expect.equal ( Just (Thread 7), Just 80 )
                        , \_ -> known |> step (Key Left) |> picked |> Expect.equal ( Just (Thread 7), Just 60 )
                        , \_ -> known |> out (Key Left) |> Expect.equal (Replace "q=crop&thread=7&m=60")

                        -- Another search's, or another thread's, are not these.
                        , \_ -> shown |> step (GotMatches 7 "other" (Ok { ids = [ 1 ], words = [] })) |> .matches |> Expect.equal Nothing
                        , \_ -> shown |> step (GotMatches 9 (Address.searchKey shown.address) (Ok { ids = [ 1 ], words = [] })) |> .matches |> Expect.equal Nothing
                        , \_ -> known |> view |> Query.find [ id "av-desk-q" ] |> Query.has [ attribute (Html.Attributes.attribute "role" "combobox") ]
                        ]
                        ()
            , test "Enter opens what is selected for real, at its message; Escape leaves" <|
                \_ ->
                    Expect.all
                        [ \_ -> out (Key Enter) shown |> Expect.equal (OpenThread 7 (Just 71))
                        , \_ -> shown |> step (Key Down) |> out (Key Enter) |> Expect.equal (OpenDoc "pictures" [ "crop" ])
                        , \_ -> out Desk.Open shown |> Expect.equal (OpenThread 7 (Just 71))
                        , \_ -> out Escape shown |> Expect.equal Leave
                        , \_ -> out (Key Enter) (Desk.init |> arrive "") |> Expect.equal None
                        ]
                        ()
            , test "a row pressed is selected (its message, one of its messages); under 1024px that is the second step, and back is the first" <|
                \_ ->
                    Expect.all
                        [ \_ -> shown |> step (Picked (Thread 9) Nothing) |> picked |> Expect.equal ( Just (Thread 9), Just 91 )
                        , \_ -> shown |> step (Picked (Thread 7) (Just 72)) |> picked |> Expect.equal ( Just (Thread 7), Just 72 )
                        , \_ -> shown |> step (Picked (Thread 7) (Just 72)) |> step (Picked (Thread 7) Nothing) |> picked |> Expect.equal ( Just (Thread 7), Just 72 )
                        , \_ -> shown |> .address |> .reading |> Expect.equal False

                        -- On a wide screen a row pressed is not a step: the entry is replaced.
                        , \_ -> Desk.update ctx (Tapped (Doc "pictures") Nothing False) shown |> (\( m, _, o ) -> ( m.address.reading, o )) |> Expect.equal ( False, Replace "q=crop&doc=pictures" )

                        -- On a narrow one it is the second step, with an entry of its own, so the browser's Back is the results.
                        , \_ -> Desk.update ctx (Tapped (Doc "pictures") Nothing True) shown |> (\( m, _, o ) -> ( m.address.reading, m.pushed, o )) |> Expect.equal ( True, True, Push "q=crop&doc=pictures&pane=1" )
                        , \_ -> shown |> step (Tapped (Doc "pictures") Nothing True) |> out Unread |> Expect.equal Back
                        , \_ -> shown |> step (Tapped (Doc "pictures") Nothing True) |> arrive "q=crop&doc=pictures" |> (\m -> ( m.address.reading, m.pushed, picked m )) |> Expect.equal ( False, False, ( Just (Doc "pictures"), Nothing ) )

                        -- Reloaded on the second step there is no entry to go back to: the address is replaced.
                        , \_ -> Desk.init |> arrive "q=crop&doc=pictures&pane=1" |> step (Got 1 (Ok three)) |> (\m -> Desk.update ctx Unread m) |> (\( m, _, o ) -> ( m.address.reading, o )) |> Expect.equal ( False, Replace "q=crop&doc=pictures" )
                        , \_ -> view shown |> Query.find [ id "av-desk-r-t9" ] |> Event.simulate Event.click |> Event.expect (Tapped (Thread 9) Nothing False)
                        , \_ -> view shown |> Query.find [ id "av-desk-m-72" ] |> Event.simulate Event.click |> Event.expect (Tapped (Thread 7) (Just 72) False)
                        ]
                        ()
            ]
        , describe "the pane"
            [ test "an answer for something no longer selected is dropped; the one selected is shown" <|
                \_ ->
                    let
                        page =
                            opened (thread 7 "thread-7") [ message 71 7 "the crop box" ]

                        moved =
                            shown |> step (Key Down)
                    in
                    Expect.all
                        [ \_ -> shown.paneAsked |> Expect.equal (Just ( Thread 7, Just 71 ))
                        , \_ -> shown |> step (GotThread ( Thread 7, Just 71 ) (Ok page)) |> .pane |> Expect.equal (Just (Desk.ThreadPane page))
                        , \_ -> moved |> step (GotThread ( Thread 7, Just 71 ) (Ok page)) |> .pane |> Expect.equal Nothing
                        , \_ -> moved |> step (GotDoc ( Doc "pictures", Nothing ) (Ok { slug = "pictures", title = "Pictures", body = "# The crop" })) |> .pane |> Expect.equal (Just (Desk.DocPane { slug = "pictures", title = "Pictures", body = "# The crop" }))
                        ]
                        ()
            , test "a message already in the pane is not read again; one outside it is" <|
                \_ ->
                    let
                        held =
                            shown
                                |> step (GotThread ( Thread 7, Just 71 ) (Ok (opened (thread 7 "thread-7") [ message 71 7 "a", message 72 7 "b" ])))
                                |> step (GotMatches 7 (Address.searchKey shown.address) (Ok { ids = [ 10, 71, 72 ], words = [ "crop" ] }))
                    in
                    Expect.all
                        [ \_ -> held |> step (Key Right) |> .paneAsked |> Expect.equal Nothing
                        , \_ -> held |> step (Key Left) |> .paneAsked |> Expect.equal (Just ( Thread 7, Just 10 ))

                        -- What it shows stays until the new arrives.
                        , \_ -> held |> step (Key Left) |> .pane |> Expect.equal held.pane
                        , \_ -> held |> step (Key Down) |> .pane |> Expect.equal held.pane
                        ]
                        ()
            ]
        , describe "what it says"
            [ test "slow: said, the rows before kept and dimmed; not reached: said, with Try again, which asks again" <|
                \_ ->
                    let
                        again =
                            shown |> step (SetKinds Docs)

                        failed =
                            again |> step (Got 2 (Err Http.NetworkError))
                    in
                    Expect.all
                        [ \_ -> again |> step (Late 2) |> view |> Query.has [ id "av-desk-slow" ]
                        , \_ -> again |> step (Late 2) |> view |> Query.find [ id "av-desk-list" ] |> Query.has [ class "is-old" ]
                        , \_ -> again |> step (Late 2) |> view |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)

                        -- An older asking's lateness is not this one's.
                        , \_ -> again |> step (Late 1) |> view |> Query.hasNot [ id "av-desk-slow" ]
                        , \_ -> failed |> view |> Query.find [ id "av-desk-failed" ] |> Query.has [ text "The search could not be reached. These are the last results. " ]
                        , \_ -> failed |> view |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)
                        , \_ -> failed |> view |> Query.find [ id "av-desk-again" ] |> Event.simulate Event.click |> Event.expect Again
                        , \_ -> failed |> step Again |> .asked |> Maybe.map .seq |> Expect.equal (Just 3)
                        , \_ -> failed |> step Again |> step (Got 3 (Ok (answer [ docHit "pictures" ]))) |> view |> Query.hasNot [ id "av-desk-failed" ]
                        ]
                        ()
            , test "near: what the words were read as, and the way to search them exactly as typed" <|
                \_ ->
                    let
                        near =
                            Desk.init
                                |> arrive ""
                                |> step (Typed "crpo")
                                |> (\m -> step (Settled m.typed) m)
                                |> step (Got 1 (Ok { three | matched = "near", read = { q = "crop", near = Just "crop", maybe = Nothing, from = Nothing, noTags = [], skillsOut = Nothing } }))

                        exact =
                            near |> step Exactly
                    in
                    Expect.all
                        [ \_ -> view near |> Query.find [ id "av-desk-near" ] |> Query.has [ text "Showing results for ", text "crop", text "Search for crpo instead" ]
                        , \_ -> view near |> Query.find [ id "av-desk-exact" ] |> Event.simulate Event.click |> Event.expect Exactly
                        , \_ -> exact.address.exact |> Expect.equal True
                        , \_ -> exact.asked |> Maybe.map .seq |> Expect.equal (Just 2)
                        , \_ -> out Exactly near |> Expect.equal (Replace "q=crpo&thread=7&m=71&exact=1")
                        , \_ -> exact |> step (Got 2 (Ok (answer []))) |> view |> Query.find [ id "av-desk-none" ] |> Query.has [ text "Nothing has “crpo”" ]

                        -- Typing again is a search like any other.
                        , \_ -> exact |> step (Typed "crpoo") |> .address |> .exact |> Expect.equal False
                        ]
                        ()
            , test "a doc's title is marked by the words the server marked in the doc" <|
                \_ ->
                    Expect.all
                        [ \_ -> Api.marked [ "crop", "cropped" ] "Pictures: upload and crop" |> Expect.equal [ "Pictures: upload and ", "crop", "" ]
                        , \_ -> Api.marked [ "crop" ] "Crop, then re-crop the crops" |> Expect.equal [ "", "Crop", ", then re-", "crop", " the crops" ]
                        , \_ -> Api.marked [ "crop" ] "Runbook" |> Expect.equal [ "Runbook" ]
                        , \_ -> Api.marked [] "" |> Expect.equal [ "" ]
                        ]
                        ()
            , test "another reading that holds every word is offered, and searching it keeps the forms typed" <|
                \_ ->
                    let
                        offered =
                            Desk.init
                                |> arrive ""
                                |> step (Typed "logo uplaod from:mara")
                                |> (\m -> step (Settled m.typed) m)
                                |> step (Got 1 (Ok { three | matched = "any", read = { q = "logo uplaod", near = Nothing, maybe = Just "logo upload", from = Nothing, noTags = [], skillsOut = Nothing } }))
                    in
                    Expect.all
                        [ \_ -> view offered |> Query.find [ id "av-desk-maybe" ] |> Query.has [ text "Did you mean ", text "logo upload" ]
                        , \_ -> view offered |> Query.find [ id "av-desk-suggest" ] |> Event.simulate Event.click |> Event.expect (Suggest "logo upload")
                        , \_ -> offered |> step (Suggest "logo upload") |> .address |> .q |> Expect.equal "logo upload from:mara"
                        , \_ -> offered |> step (Suggest "logo upload") |> .asked |> Maybe.map .seq |> Expect.equal (Just 2)
                        , \_ -> view asked |> Query.hasNot [ id "av-desk-maybe" ]
                        ]
                        ()
            , test "past the first twenty: More asks from where these end and adds what comes, once" <|
                \_ ->
                    let
                        first =
                            asked |> step (Got 1 (Ok { three | count = 5, next = Just 3 }))

                        key =
                            first.answer |> Maybe.map .key |> Maybe.withDefault ""

                        page =
                            { three | hits = [ docHit "pictures", docHit "runbook" ], count = 5, next = Nothing }

                        more =
                            first |> step More |> step (GotMore key 3 (Ok page))
                    in
                    Expect.all
                        [ \_ -> view first |> Query.find [ id "av-desk-more" ] |> Query.has [ text "More results (2)" ]
                        , \_ -> view first |> Query.find [ id "av-desk-more" ] |> Event.simulate Event.click |> Event.expect More
                        , \_ -> first |> step More |> .moreAsked |> Expect.equal True
                        , \_ -> first |> step More |> view |> Query.find [ id "av-desk-more" ] |> Query.has [ Selector.disabled True ]

                        -- A result already shown is not shown twice; the selection stays.
                        , \_ -> more |> view |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 4)
                        , \_ -> more.address.pick |> Expect.equal first.address.pick
                        , \_ -> more |> view |> Query.hasNot [ id "av-desk-more" ]

                        -- An answer for another search, or for another place, is dropped.
                        , \_ -> first |> step More |> step (GotMore "other" 3 (Ok page)) |> view |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)
                        , \_ -> first |> step More |> step (GotMore key 9 (Ok page)) |> view |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)

                        -- Typing on ends the wait.
                        , \_ -> first |> step More |> step (Typed "cropp") |> (\m -> step (Settled m.typed) m) |> .moreAsked |> Expect.equal False
                        , \_ -> view asked |> Query.hasNot [ id "av-desk-more" ]
                        ]
                        ()
            , test "some of the words only, a name nobody has, nothing at all: each is said" <|
                \_ ->
                    let
                        got a =
                            asked |> step (Got 1 (Ok a)) |> view
                    in
                    Expect.all
                        [ \_ -> got { three | matched = "any", read = { q = "crop zebra", near = Nothing, maybe = Nothing, from = Nothing, noTags = [], skillsOut = Nothing } } |> Query.find [ id "av-desk-any" ] |> Query.has [ text "Nothing has both words. These have one of them." ]
                        , \_ -> got { three | matched = "any", read = { q = "a b c", near = Nothing, maybe = Nothing, from = Nothing, noTags = [], skillsOut = Nothing } } |> Query.find [ id "av-desk-any" ] |> Query.has [ text "Nothing has every word. These have some of them." ]
                        , \_ -> got { three | read = { q = "crop", near = Nothing, maybe = Nothing, from = Just { written = "zed", known = False }, noTags = [], skillsOut = Nothing } } |> Query.find [ id "av-desk-nobody" ] |> Query.has [ text "Nobody here is called “zed”." ]
                        , \_ -> got three |> Query.hasNot [ class "av-desk-note" ]
                        , \_ -> got (answer []) |> Query.find [ id "av-desk-none" ] |> Query.has [ text "Nothing has “crop”", text "Start a thread about “crop”", text "Write a doc" ]
                        , \_ -> asked |> step (Got 1 (Ok (answer []))) |> out Start |> Expect.equal (StartThread "crop")
                        , \_ -> got { three | count = 31 } |> Query.find [ id "av-desk-count" ] |> Query.has [ text "3 of 31 results · 9 messages" ]
                        ]
                        ()
            , test "the first search of all has no rows to keep: a skeleton; before any words, how to search" <|
                \_ ->
                    Expect.all
                        [ \_ -> view asked |> Query.findAll [ class "av-desk-skel" ] |> Query.count (Expect.atLeast 1)
                        , \_ -> Desk.init |> arrive "" |> view |> Query.find [ id "av-desk-tips" ] |> Query.has [ text "Search everything", text "from:name" ]
                        , \_ -> Desk.init |> arrive "" |> view |> Query.has [ text "Jump back in", text "thread-7" ]
                        , \_ -> Desk.init |> view |> Query.hasNot [ id "av-desk" ]
                        ]
                        ()
            , test "the box: text, never the browser's own search field; a label; the cursor's place said to a screen reader" <|
                \_ ->
                    view shown
                        |> Query.find [ id "av-desk-q" ]
                        |> Query.has
                            [ attribute (Html.Attributes.type_ "text")
                            , attribute (Html.Attributes.value "crop")
                            , attribute (Html.Attributes.attribute "aria-controls" "av-desk-list")
                            , class "av-kn-input"
                            ]
            ]
        , describe "the kinds and the filters"
            [ test "a kind, which threads, whose messages: each asks at once and is said in the address" <|
                \_ ->
                    Expect.all
                        [ \_ -> out (SetKinds Docs) shown |> Expect.equal (Replace "q=crop&in=docs&thread=7&m=71")
                        , \_ -> step (SetKinds Docs) shown |> .asked |> Maybe.map .seq |> Expect.equal (Just 2)
                        , \_ -> out (SetState "archived") shown |> Expect.equal (Replace "q=crop&state=archived&thread=7&m=71")
                        , \_ -> step (SetState "all") (step (SetState "open") shown) |> .address |> .state |> Expect.equal Any
                        , \_ -> out (SetFrom "mara") shown |> Expect.equal (Replace "q=crop&from=mara&thread=7&m=71")
                        , \_ -> step (SetFrom "") (step (SetFrom "mara") shown) |> .address |> .from |> Expect.equal Nothing
                        , \_ -> view shown |> Query.find [ id "av-desk-in-docs" ] |> Event.simulate Event.click |> Event.expect (SetKinds Docs)
                        , \_ -> view (step (SetKinds Threads) shown) |> Query.find [ id "av-desk-in-threads" ] |> Query.has [ class "is-on", attribute (Html.Attributes.attribute "aria-pressed" "true") ]

                        -- Docs have no state and no author to pick.
                        , \_ -> view (step (SetKinds Docs) shown) |> Query.hasNot [ id "av-desk-state" ]
                        , \_ -> view shown |> Query.has [ id "av-desk-state", id "av-desk-from" ]
                        ]
                        ()
            ]
        , describe "the address and the Desk"
            [ test "what the Desk wrote comes back and changes nothing" <|
                \_ ->
                    Expect.all
                        [ \_ -> shown |> arrive "q=crop&thread=7&m=71" |> Expect.equal { shown | wrote = "q=crop&thread=7&m=71" }

                        -- An echo of an older write, while the reader typed on.
                        , \_ ->
                            { shown | wrote = "q=crop&thread=7&m=71" }
                                |> step (Typed "crop b")
                                |> arrive "q=crop&thread=7&m=71"
                                |> .address
                                |> .q
                                |> Expect.equal "crop b"
                        ]
                        ()
            , test "the last search is kept until cleared: the tab, the keys and a section's button find it there" <|
                \_ ->
                    let
                        left =
                            Desk.leave ctx shown |> Tuple.first

                        back query =
                            Desk.arrive ctx query left
                    in
                    Expect.all
                        [ \_ -> left.on |> Expect.equal False
                        , \_ -> back "" |> (\( m, _, o ) -> ( m.on, m.address.q, o )) |> Expect.equal ( True, "crop", Replace "q=crop&thread=7&m=71" )
                        , \_ -> back "" |> (\( m, _, _ ) -> view m) |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)

                        -- From Docs: the same words, the docs alone, asked.
                        , \_ -> back "in=docs" |> (\( m, _, o ) -> ( ( m.address.q, m.address.kinds, m.address.pick ), Maybe.map .seq m.asked, o )) |> Expect.equal ( ( "crop", Docs, Nothing ), Just 2, Replace "q=crop&in=docs" )
                        , \_ -> Desk.arrive ctx "in=threads" (Desk.leave ctx (step Clear shown) |> Tuple.first) |> (\( m, _, _ ) -> ( m.address.q, m.address.kinds, m.asked )) |> Expect.equal ( "", Threads, Nothing )
                        , \_ -> left.recent |> Expect.equal [ "crop" ]
                        ]
                        ()
            , test "an address from elsewhere (Back, a link, a reload) is read: its search asked, its pick kept if the rows have it" <|
                \_ ->
                    let
                        cold =
                            Desk.init |> arrive "q=zoom&in=docs&doc=pictures"
                    in
                    Expect.all
                        [ \_ -> ( cold.address.q, cold.address.kinds, cold.asked |> Maybe.map .seq ) |> Expect.equal ( "zoom", Docs, Just 1 )
                        , \_ -> cold |> step (Got 1 (Ok (answer [ docHit "storage", docHit "pictures" ]))) |> picked |> Expect.equal ( Just (Doc "pictures"), Nothing )
                        , \_ -> cold |> step (Got 1 (Ok (answer [ docHit "storage" ]))) |> picked |> Expect.equal ( Just (Doc "storage"), Nothing )

                        -- Back to another pick of the same search: nothing is asked.
                        , \_ -> shown |> arrive "q=crop&thread=9&m=91" |> (\m -> ( picked m, m.asked, Desk.fresh m )) |> Expect.equal ( ( Just (Thread 9), Just 91 ), Nothing, True )
                        ]
                        ()
            ]
        , describe "an agent's search"
            [ test "the banner is what the door says, never the address: whose, when, how many then and now, back to its thread" <|
                \_ ->
                    let
                        from =
                            Desk.init |> arrive "q=crop&in=threads&agent_search=4"

                        search =
                            { id = 4, threadId = 7, q = "crop", place = "threads", found = 5, by = "The deployer", atMs = 0 }

                        bannered =
                            from |> step (GotBanner 4 (Ok search)) |> step (Got 1 (Ok three))
                    in
                    Expect.all
                        [ \_ -> view from |> Query.hasNot [ id "av-desk-banner" ]
                        , \_ -> view bannered |> Query.find [ id "av-desk-banner" ] |> Query.has [ text "The deployer", text " searched this at 12:00 am on 1 January 1970", text "thread-7", text ". It found 5. You see 3 as of now." ]
                        , \_ -> view bannered |> Query.find [ id "av-desk-banner-back" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/t/7"), text "Back to the thread" ]
                        , \_ -> Desk.bannerThread bannered |> Expect.equal (Just 7)
                        , \_ -> from |> step (GotBanner 4 (Ok { search | found = 0 })) |> view |> Query.find [ id "av-desk-banner" ] |> Query.has [ text ". It found nothing." ]

                        -- An id that names nothing: the plain search.
                        , \_ -> from |> step (GotBanner 4 (Err Http.NetworkError)) |> step (Got 1 (Ok three)) |> view |> Expect.all [ Query.hasNot [ id "av-desk-banner" ], Query.findAll [ class "av-desk-hit" ] >> Query.count (Expect.equal 3) ]
                        , \_ -> from |> step (GotBanner 9 (Ok { search | id = 9 })) |> view |> Query.hasNot [ id "av-desk-banner" ]

                        -- The banner is shown only over the search it is of: an address with other
                        -- words (or another place) and that id is a plain search, and says so.
                        , \_ ->
                            Desk.init
                                |> arrive "q=somethingelse&in=threads&agent_search=4"
                                |> (\m -> Desk.update ctx (GotBanner 4 (Ok search)) m)
                                |> (\( m, _, o ) -> ( m.address.agentSearch, Desk.bannerThread m, o ))
                                |> Expect.equal ( Nothing, Nothing, Replace "q=somethingelse&in=threads" )
                        , \_ -> Desk.init |> arrive "q=crop&in=docs&agent_search=4" |> step (GotBanner 4 (Ok search)) |> view |> Query.hasNot [ id "av-desk-banner" ]
                        , \_ -> [ Api.sameAsked search { empty | q = " crop ", kinds = Threads }, Api.sameAsked { search | place = "questions" } { empty | q = "crop", kinds = Docs }, Api.sameAsked search { empty | q = "crop" }, Api.sameAsked { search | place = "skills" } { empty | q = "crop", kinds = Skills }, Api.sameAsked { search | place = "skills" } { empty | q = "crop", kinds = Docs } ] |> Expect.equal [ True, True, False, True, False ]

                        -- It is the agent's search, not the reader's: left, it is not among the recent
                        -- searches, and the Desk opens again with the reader's own last search.
                        , \_ ->
                            shown
                                |> arrive "q=walrus&in=threads&agent_search=4"
                                |> step (GotBanner 4 (Ok { search | q = "walrus" }))
                                |> (\m -> Desk.leave ctx m |> Tuple.first)
                                |> (\m -> ( m.recent, m.address.q, m.address.agentSearch ))
                                |> Expect.equal ( [], "crop", Nothing )
                        , \_ ->
                            Desk.init
                                |> arrive "q=walrus&in=threads&agent_search=4"
                                |> (\m -> Desk.leave ctx m |> Tuple.first)
                                |> arrive ""
                                |> (\m -> ( m.recent, m.address.q, m.asked ))
                                |> Expect.equal ( [], "", Nothing )

                        -- Made the reader's own (the words changed), it is kept as any search.
                        , \_ ->
                            Desk.init
                                |> arrive "q=walrus&in=threads&agent_search=4"
                                |> step (Typed "walrus tusk")
                                |> (\m -> Desk.leave ctx m |> Tuple.first)
                                |> (\m -> ( m.recent, m.address.q ))
                                |> Expect.equal ( [ "walrus tusk" ], "walrus tusk" )

                        -- The words changed: it is no longer that search.
                        , \_ -> bannered |> step (Typed "crop box") |> (\m -> ( m.address.agentSearch, Desk.bannerThread m )) |> Expect.equal ( Nothing, Nothing )
                        ]
                        ()
            ]
        , describe "on the page"
            [ test "the Desk is over the page, which stays as it was: the thread, its messages, the words in its composer" <|
                \_ ->
                    let
                        desked =
                            onThread |> go (Route.Search "")
                    in
                    Expect.all
                        [ \_ -> desked.desk.on |> Expect.equal True
                        , \_ -> ( desked.selected, desked.draft, desked.current ) |> Expect.equal ( onThread.selected, onThread.draft, onThread.current )
                        , \_ -> desked |> Page.view |> Query.fromHtml |> Query.has [ id "av-desk", class "is-covered" ]
                        , \_ -> onThread |> Page.view |> Query.fromHtml |> Expect.all [ Query.hasNot [ id "av-desk" ], Query.hasNot [ class "is-covered" ] ]

                        -- Under the Desk the thread is not being looked at.
                        , \_ -> ( onThread.visible, desked.visible, desked.pageSeen ) |> Expect.equal ( True, False, True )
                        , \_ -> desked |> go (Route.Thread 7) |> (\m -> ( m.desk.on, m.visible, ( m.selected, m.draft, m.current ) )) |> Expect.equal ( False, True, ( onThread.selected, onThread.draft, onThread.current ) )
                        ]
                        ()
            , test "Escape: back where it was opened from; opened cold, the chat" <|
                \_ ->
                    Expect.all
                        [ \_ -> onThread |> go (Route.Search "") |> pageOut (Page.DeskMsg Escape) |> Expect.equal Page.GoBack
                        , \_ -> onThread |> go (Route.Search "") |> go (Route.Search "q=crop") |> pageOut (Page.DeskMsg Escape) |> Expect.equal Page.GoBack
                        , \_ -> Page.init Config.defaults (Route.Search "q=crop") |> Tuple.first |> pageOut (Page.DeskMsg Escape) |> Expect.equal (Page.Go "/workspace")
                        , \_ ->
                            Page.init Config.defaults (Route.Search "q=crop&in=threads&agent_search=4")
                                |> Tuple.first
                                |> pageStep (Page.DeskMsg (GotBanner 4 (Ok { id = 4, threadId = 9, q = "crop", place = "threads", found = 1, by = "The deployer", atMs = 0 })))
                                |> pageOut (Page.DeskMsg Escape)
                                |> Expect.equal (Page.Go "/workspace/t/9")
                        ]
                        ()
            , test "the Desk's address replaces its entry: typing adds nothing to go back through" <|
                \_ ->
                    onThread
                        |> go (Route.Search "")
                        |> pageStep (Page.DeskMsg (Typed "crop"))
                        |> (\m -> pageOut (Page.DeskMsg (Settled m.desk.typed)) m)
                        |> Expect.equal (Page.Replace "/workspace/search?q=crop")
            , test "the keys: `/` and Cmd or Ctrl-K go to the Desk; on it they bring the cursor back to the box" <|
                \_ ->
                    let
                        key name =
                            Page.Incoming (E.object [ ( "type", E.string "key" ), ( "payload", E.string name ) ])
                    in
                    Expect.all
                        [ \_ -> pageOut (key "search") onThread |> Expect.equal (Page.Go "/workspace/search")
                        , \_ -> onThread |> go (Route.Search "") |> pageOut (key "search") |> Expect.equal Page.NoOut
                        , \_ -> pageOut (key "next") onThread |> Expect.equal Page.NoOut
                        ]
                        ()
            , test "Enter on a thread: the thread for real, with the strip: the words, where the message is among its matches, the next result" <|
                \_ ->
                    let
                        desked =
                            onThread
                                |> go (Route.Search "")
                                |> pageStep (Page.DeskMsg (Typed "crop"))
                                |> (\m -> pageStep (Page.DeskMsg (Settled m.desk.typed)) m)
                                |> pageStep (Page.DeskMsg (Got 1 (Ok three)))

                        entered =
                            desked |> pageStep (Page.DeskMsg (Key Enter)) |> go (Route.Thread 7)

                        known =
                            entered |> pageStep (Page.GotFindMatches 7 (Ok { ids = [ 71, 72 ], words = [ "crop" ] }))

                        strip =
                            Page.view >> Query.fromHtml >> Query.find [ id "av-find" ]
                    in
                    Expect.all
                        [ \_ -> desked |> pageOut (Page.DeskMsg (Key Enter)) |> Expect.equal (Page.Go "/workspace/t/7?found=q%3Dcrop%26thread%3D7%26m%3D71")
                        , \_ -> entered.finding |> Maybe.map (\f -> ( f.thread, f.message, f.q )) |> Expect.equal (Just ( 7, Just 71, "crop" ))
                        , \_ -> known |> strip |> Query.has [ text "crop", text "1 of 2", text " in this thread", text "Result 1 of 3", text "next result" ]
                        , \_ -> known |> strip |> Query.find [ id "av-find-back" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/search?q=crop&thread=7&m=71") ]
                        , \_ -> known |> Page.view |> Query.fromHtml |> Query.find [ id "av-m-71" ] |> Query.has [ class "is-found" ]
                        , \_ -> known |> pageStep (Page.FindStep 1) |> .finding |> Maybe.andThen .message |> Expect.equal (Just 72)
                        , \_ -> known |> pageStep (Page.FindStep 1) |> Page.view |> Query.fromHtml |> Query.find [ id "av-m-72" ] |> Query.has [ class "is-found" ]
                        , \_ -> known |> pageStep (Page.FindStep 1) |> pageStep (Page.FindStep 1) |> strip |> Query.has [ text "2 of 2" ]

                        -- The next result is a doc: its page, and the strip is the thread's alone.
                        , \_ -> known |> pageOut Page.FindNext |> Expect.equal (Page.Go "/workspace/docs/pictures?found=q%3Dcrop%26doc%3Dpictures")
                        , \_ -> known |> pageOut (Page.Incoming (E.object [ ( "type", E.string "key" ), ( "payload", E.string "next" ) ])) |> Expect.equal (Page.Go "/workspace/docs/pictures?found=q%3Dcrop%26doc%3Dpictures")
                        , \_ -> known |> pageStep Page.FindClose |> Page.view |> Query.fromHtml |> Query.hasNot [ id "av-find" ]

                        -- The strip is the address's (`?found=`): a step says which match, closing takes it out,
                        -- and a page that begins on such an address (a reload) has the strip again.
                        , \_ -> known |> pageOut (Page.FindStep 1) |> Expect.equal (Page.Replace "/workspace/t/7?found=q%3Dcrop%26thread%3D7%26m%3D72")
                        , \_ -> known |> pageOut Page.FindClose |> Expect.equal (Page.Replace "/workspace/t/7")
                        , \_ -> onThread |> pageOut Page.FindClose |> Expect.equal Page.NoOut
                        , \_ ->
                            onThread
                                |> Page.strip (Just "q=crop&thread=7&m=72")
                                |> Tuple.first
                                |> pageStep (Page.GotFindMatches 7 (Ok { ids = [ 71, 72 ], words = [ "crop" ] }))
                                |> pageStep (Page.GotFindResults "q=crop&thread=7&m=72" (Ok three))
                                |> Expect.all
                                    [ strip >> Query.has [ text "crop", text "2 of 2", text "Result 1 of 3", text "next result" ]
                                    , strip >> Query.find [ id "av-find-back" ] >> Query.has [ attribute (Html.Attributes.href "/workspace/search?q=crop&thread=7&m=72") ]
                                    , Page.view >> Query.fromHtml >> Query.find [ id "av-m-72" ] >> Query.has [ class "is-found" ]
                                    , pageOut Page.FindNext >> Expect.equal (Page.Go "/workspace/docs/pictures?found=q%3Dcrop%26doc%3Dpictures")
                                    ]
                        , \_ -> known |> Page.strip (Just "q=other&thread=7&m=71") |> Tuple.first |> .finding |> Maybe.map .q |> Expect.equal (Just "crop")

                        -- No message in the address, or one that is not a
                        -- match: the nearest that is, ringed, counted, and
                        -- in the address.
                        , \_ ->
                            [ "q=crop&thread=7", "q=crop&thread=7&m=abc", "q=crop&thread=7&m=9999" ]
                                |> List.map
                                    (\back ->
                                        onThread
                                            |> Page.strip (Just back)
                                            |> Tuple.first
                                            |> Page.update (Page.GotFindMatches 7 (Ok { ids = [ 71, 72 ], words = [ "crop" ] }))
                                            |> (\( m, _, told ) -> ( m.finding |> Maybe.andThen .message, told ))
                                    )
                                |> Expect.equal
                                    [ ( Just 71, Page.Replace "/workspace/t/7?found=q%3Dcrop%26thread%3D7%26m%3D71" )
                                    , ( Just 71, Page.Replace "/workspace/t/7?found=q%3Dcrop%26thread%3D7%26m%3D71" )
                                    , ( Just 72, Page.Replace "/workspace/t/7?found=q%3Dcrop%26thread%3D7%26m%3D72" )
                                    ]
                        , \_ ->
                            onThread
                                |> Page.strip (Just "q=crop&thread=7")
                                |> Tuple.first
                                |> pageStep (Page.GotFindMatches 7 (Ok { ids = [ 71, 72 ], words = [ "crop" ] }))
                                |> pageStep (Page.GotFindResults "q=crop&thread=7" (Ok three))
                                |> Expect.all
                                    [ strip >> Query.has [ text "1 of 2", text "Result 1 of 3" ]
                                    , Page.view >> Query.fromHtml >> Query.find [ id "av-m-71" ] >> Query.has [ class "is-found" ]
                                    ]

                        -- The address is read again as typed; the strip
                        -- says the words as the search read them, and a
                        -- doc is marked with the words found in it.
                        , \_ ->
                            onThread
                                |> go (Route.Docs (Route.DocPage "pictures"))
                                |> Page.strip (Just "q=in%3Adocs+crop&doc=pictures")
                                |> Tuple.first
                                |> pageStep (Page.GotFindResults "q=in%3Adocs+crop&doc=pictures" (Ok (answer [ DocHit { slug = "pictures", title = "Pictures", at = 1, matchedIn = [ "body" ], questions = [], snippets = [ { heading = Nothing, parts = [ "it is ", "Cropped", " to a ", "crop" ] } ] } ])))
                                |> .docFinding
                                |> Maybe.map (\f -> ( f.q, f.words ))
                                |> Expect.equal (Just ( "crop", [ "cropped", "crop" ] ))
                        , \_ -> onThread |> Page.strip Nothing |> Tuple.first |> .finding |> Expect.equal Nothing
                        , \_ -> [ Route.withFound "q=crop&thread=7" "/w/x/t/7", Route.withFound "" "/w/x/t/7", Route.withFound "q=a" "/w/x/docs?view=v" ] |> Expect.equal [ "/w/x/t/7?found=q%3Dcrop%26thread%3D7", "/w/x/t/7", "/w/x/docs?view=v&found=q%3Da" ]

                        -- Another thread, or the list: no strip.
                        , \_ -> known |> go (Route.Thread 9) |> .finding |> Expect.equal Nothing
                        , \_ -> known |> go Route.Inbox |> .finding |> Expect.equal Nothing

                        -- Back on the Desk and back again: it is still the thread's.
                        , \_ -> known |> go (Route.Search "q=crop&thread=7&m=71") |> go (Route.Thread 7) |> .finding |> Maybe.map .thread |> Expect.equal (Just 7)
                        ]
                        ()
            , test "a thread opened at a message found is not read: its unread are counted under the pane" <|
                \_ ->
                    let
                        unread =
                            thread 7 "thread-7" |> (\t -> { t | unread = 3 })

                        land carried =
                            Page.init Config.defaults (Route.Thread 7)
                                |> Tuple.first
                                |> pageStep (Page.GotListing 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ unread ], more = Nothing, people = [] }))
                                |> Page.strip carried
                                |> Tuple.first
                                |> pageStep (Page.GotThread 0 (Ok (opened unread [ message 71 7 "the crop box", message 72 7 "crop again" ])))
                                |> (\m -> { below = m.below, atBottom = m.atBottom, row = List.map .unread m.threads })
                    in
                    Expect.all
                        [ \_ -> land (Just "q=crop&thread=7&m=71") |> Expect.equal { below = 3, atBottom = False, row = [ 3 ] }
                        , \_ -> land (Just "q=crop&thread=7") |> Expect.equal { below = 3, atBottom = False, row = [ 3 ] }

                        -- Opened as a thread opens: at its newest, read.
                        , \_ -> land Nothing |> Expect.equal { below = 0, atBottom = True, row = [ 0 ] }
                        ]
                        ()
            , test "a thread about the words: they are its first; what the new thread's box already holds is kept, after them" <|
                \_ ->
                    let
                        none m =
                            m
                                |> go (Route.Search "")
                                |> pageStep (Page.DeskMsg (Typed "favicon"))
                                |> (\d -> pageStep (Page.DeskMsg (Settled d.desk.typed)) d)
                                |> pageStep (Page.DeskMsg (Got 1 (Ok (answer []))))
                                |> pageStep (Page.DeskMsg Start)
                    in
                    Expect.all
                        [ -- the new thread's box takes them; the thread's own words stay with the thread
                          \_ -> none onThread |> go Route.Inbox |> (\m -> ( m.draft, m.composing )) |> Expect.equal ( "favicon", True )
                        , \_ -> none onThread |> go Route.Inbox |> go (Route.Thread 7) |> .draft |> Expect.equal "half a thought"
                        , \_ ->
                            onThread
                                |> pageStep Page.NewThread
                                |> go Route.Inbox
                                |> pageStep (Page.DraftChanged (Just Composer.New) "already begun")
                                |> go (Route.Thread 7)
                                |> none
                                |> go Route.Inbox
                                |> .draft
                                |> Expect.equal "favicon\n\nalready begun"
                        ]
                        ()
            , test "where the two boxes were: a way to the Desk, set to that kind" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            Page.init Config.defaults Route.Inbox
                                |> Tuple.first
                                |> Page.view
                                |> Query.fromHtml
                                |> Query.find [ id "av-threads-search" ]
                                |> Query.has [ attribute (Html.Attributes.href "/workspace/search?in=threads") ]
                        , \_ ->
                            Page.init Config.defaults (Route.Docs Route.DocList)
                                |> Tuple.first
                                |> Page.view
                                |> Query.fromHtml
                                |> Expect.all
                                    [ Query.find [ id "av-docs-search" ] >> Query.has [ attribute (Html.Attributes.href "/workspace/search?in=docs"), attribute (Html.Attributes.attribute "aria-label" "Search docs") ]
                                    , Query.hasNot [ id "av-docs-q" ]
                                    ]

                        -- Neither looks like something to type in: a magnifier, the key in its tip, no words.
                        , \_ ->
                            Page.init Config.defaults Route.Inbox
                                |> Tuple.first
                                |> Page.view
                                |> Query.fromHtml
                                |> Query.find [ id "av-threads-search" ]
                                |> Expect.all
                                    [ Query.has [ class "av-icon-btn", attribute (Html.Attributes.attribute "data-tip" "Search threads and messages ( / )") ]
                                    , Query.hasNot [ text "Search threads and messages" ]
                                    , Query.hasNot [ tag "input" ]
                                    ]

                        -- Docs filtered by a tag: the Desk is opened within it.
                        , \_ -> DocsPane.searchQuery [ "runbook", "ops" ] |> Expect.equal "in=docs&tag=runbook%2Cops"
                        , \_ -> DocsPane.searchQuery [ "status:todo" ] |> Expect.equal "in=docs&tag=status%3Atodo"
                        ]
                        ()
            ]
        , describe "found in review"
            [ test "new words with the same thread selected: its message is the row's for the new words, and Enter opens that one" <|
                \_ ->
                    let
                        -- "crop" answered, thread 7 selected at 72 (stepped to).
                        at72 =
                            shown |> step (Tapped (Thread 7) (Just 72) False)

                        typed =
                            at72 |> step (Typed "crop box") |> (\m -> step (Settled m.typed) m)

                        got =
                            typed |> step (Got 2 (Ok (answer [ threadHit 7 [ 75 ], threadHit 9 [ 91 ] ])))
                    in
                    Expect.all
                        [ \_ -> picked at72 |> Expect.equal ( Just (Thread 7), Just 72 )
                        , \_ -> picked got |> Expect.equal ( Just (Thread 7), Just 75 )
                        , \_ -> got.address |> Address.toQuery |> Expect.equal "q=crop%20box&thread=7&m=75"
                        , \_ -> out (Key Enter) got |> Expect.equal (OpenThread 7 (Just 75))

                        -- The same words again (a filter, the search asked again): the message stays.
                        , \_ -> at72 |> step (SetState "open") |> step (Got 2 (Ok three)) |> picked |> Expect.equal ( Just (Thread 7), Just 72 )
                        , \_ -> at72 |> step Again |> step (Got 2 (Ok three)) |> picked |> Expect.equal ( Just (Thread 7), Just 72 )

                        -- Typed on and taken back while the answer came: the rows are the words' again, and so is the message.
                        , \_ ->
                            at72
                                |> step (Typed "crop box")
                                |> (\m -> step (Settled m.typed) m)
                                |> step (Typed "crop boxes")
                                |> step (Got 2 (Ok (answer [ threadHit 7 [ 75 ] ])))
                                |> step (Typed "crop box")
                                |> (\m -> step (Settled m.typed) m)
                                |> (\m -> ( picked m, m.asked ))
                                |> Expect.equal ( ( Just (Thread 7), Just 75 ), Nothing )

                        -- The thread's matches arrive: a message that is not one of them gives way to one that is.
                        , \_ ->
                            got
                                |> step (GotMatches 7 (Address.searchKey got.address) (Ok { ids = [ 60, 75, 80 ], words = [ "crop", "box" ] }))
                                |> picked
                                |> Expect.equal ( Just (Thread 7), Just 75 )
                        , \_ ->
                            Desk.init
                                |> arrive "q=crop&thread=7&m=500"
                                |> step (Got 1 (Ok three))
                                |> (\m -> step (GotMatches 7 (Address.searchKey m.address) (Ok { ids = [ 60, 72, 80 ], words = [ "crop" ] })) m)
                                |> picked
                                |> Expect.equal ( Just (Thread 7), Just 72 )
                        ]
                        ()
            , test "left and right: the caret's until a step; then the matches' until something else is pressed" <|
                \_ ->
                    let
                        matched =
                            shown |> step (GotMatches 7 (Address.searchKey shown.address) (Ok { ids = [ 60, 71, 72, 80 ], words = [ "crop" ] }))
                    in
                    Expect.all
                        [ \_ -> matched.stepping |> Expect.equal False
                        , \_ -> matched |> step (Key Right) |> .stepping |> Expect.equal True
                        , \_ -> matched |> step (Key Right) |> step (Key Down) |> .stepping |> Expect.equal False
                        , \_ -> matched |> step (Key Right) |> step (Typed "crops") |> .stepping |> Expect.equal False
                        , \_ -> matched |> step (Key Right) |> step Boxed |> .stepping |> Expect.equal False
                        ]
                        ()
            , test "down on the last row reads more and goes on into them; a reload on a row past the first results keeps it" <|
                \_ ->
                    let
                        first =
                            asked |> step (Got 1 (Ok { three | count = 5, next = Just 3 })) |> step (Key Down) |> step (Key Down)

                        key =
                            Address.searchKey first.address

                        page =
                            { hits = [ threadHit 11 [ 111 ], threadHit 12 [ 121 ] ], matched = "all", count = 5, docs = 1, threads = 4, skills = 0, read = three.read, next = Nothing }

                        reloaded =
                            Desk.init |> arrive "q=crop&thread=12&m=121" |> step (Got 1 (Ok { three | count = 5, next = Just 3 }))
                    in
                    Expect.all
                        [ \_ -> picked first |> Expect.equal ( Just (Thread 9), Just 91 )
                        , \_ -> first |> step (Key Down) |> (\m -> ( m.moreAsked, m.waiting, picked m )) |> Expect.equal ( True, [ Down ], ( Just (Thread 9), Just 91 ) )
                        , \_ -> first |> step (Key Down) |> step (GotMore key 3 (Ok page)) |> (\m -> ( m.waiting, picked m )) |> Expect.equal ( [], ( Just (Thread 11), Just 111 ) )

                        -- With no more to read, down on the last row stays.
                        , \_ -> shown |> step (Key Down) |> step (Key Down) |> step (Key Down) |> (\m -> ( m.moreAsked, picked m )) |> Expect.equal ( False, ( Just (Thread 9), Just 91 ) )

                        -- The address's result is not among the first rows: kept, the next rows asked for, found there.
                        , \_ -> ( reloaded.moreAsked, picked reloaded ) |> Expect.equal ( True, ( Just (Thread 12), Just 121 ) )
                        , \_ -> reloaded |> step (GotMore key 3 (Ok page)) |> (\m -> ( picked m, m.seeking )) |> Expect.equal ( ( Just (Thread 12), Just 121 ), 0 )

                        -- Not in the rest either: the first row.
                        , \_ ->
                            Desk.init
                                |> arrive "q=crop&thread=44&m=1"
                                |> step (Got 1 (Ok { three | count = 5, next = Just 3 }))
                                |> step (GotMore key 3 (Ok page))
                                |> picked
                                |> Expect.equal ( Just (Thread 7), Just 71 )
                        ]
                        ()
            , test "too many searches is said as that; a refusal in the server's words; a paste over 200 characters is cut and said" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            shown
                                |> step (Typed "crop b")
                                |> (\m -> step (Settled m.typed) m)
                                |> step (Got 2 (Err (Http.ApiError { code = "search_limited", message = "240 searches a minute: wait a moment and search again." })))
                                |> view
                                |> Expect.all
                                    [ Query.find [ id "av-desk-limited" ] >> Query.has [ text "Wait a moment" ]
                                    , Query.hasNot [ id "av-desk-failed" ]
                                    , Query.findAll [ class "av-desk-hit" ] >> Query.count (Expect.equal 3)
                                    ]
                        , \_ ->
                            shown
                                |> step (Typed "crop b")
                                |> (\m -> step (Settled m.typed) m)
                                |> step (Got 2 (Err (Http.ApiError { code = "validation_failed", message = "A search is 200 characters at most." })))
                                |> view
                                |> Query.find [ id "av-desk-refused" ]
                                |> Query.has [ text "A search is 200 characters at most." ]
                        , \_ ->
                            Desk.init
                                |> arrive ""
                                |> step (Typed (String.repeat 250 "a"))
                                |> Expect.all
                                    [ .address >> .q >> String.length >> Expect.equal 200
                                    , view >> Query.find [ id "av-desk-cut" ] >> Query.has [ text "200 characters at most" ]
                                    ]
                        , \_ -> shown |> view |> Query.hasNot [ id "av-desk-cut" ]
                        ]
                        ()
            , test "what the words say of the kinds presses the chip; a tag is docs alone, a chip one tap takes off" <|
                \_ ->
                    let
                        pressed model kind =
                            view model |> Query.find [ id ("av-desk-in-" ++ kind) ] |> Query.has [ attribute (Html.Attributes.attribute "aria-pressed" "true") ]

                        tagged =
                            Desk.init |> arrive "q=crop&in=docs&tag=runbook"
                    in
                    Expect.all
                        [ \_ -> Address.typed "crop in:docs" |> Expect.equal { kinds = Just Docs, tags = [] }
                        , \_ -> Address.typed "IN:Threads crop tag:status:todo" |> Expect.equal { kinds = Just Threads, tags = [ "status:todo" ] }
                        , \_ -> Address.typed "crop \"in:docs tag:x\" in:cards tag:Not_one" |> Expect.equal { kinds = Nothing, tags = [] }
                        , \_ -> Address.kindsOf { empty | q = "crop in:docs", kinds = Threads } |> Expect.equal Docs
                        , \_ -> Address.kindsOf { empty | q = "crop", kinds = Threads } |> Expect.equal Threads
                        , \_ -> Address.kindsOf { empty | q = "crop tag:ops" } |> Expect.equal Docs
                        , \_ -> Address.kindsOf { empty | q = "crop", tags = [ "ops" ], kinds = All } |> Expect.equal Docs
                        , \_ -> pressed (shown |> step (Typed "crop in:docs")) "docs"
                        , \_ -> pressed shown "all"

                        -- A chip pressed is the filter: what the words said of it goes.
                        , \_ -> shown |> step (Typed "crop in:docs") |> step (SetKinds Threads) |> (\m -> ( m.address.q, m.address.kinds )) |> Expect.equal ( "crop", Threads )

                        -- The tag from the Docs page: in the address, asked, a chip.
                        , \_ -> tagged.address |> (\a -> ( a.tags, Address.toQuery a )) |> Expect.equal ( [ "runbook" ], "q=crop&in=docs&tag=runbook" )
                        , \_ -> Api.searchUrl "/api" tagged.address |> String.contains "&tag=runbook" |> Expect.equal True
                        , \_ -> view tagged |> Query.find [ id "av-desk-tag-runbook" ] |> Query.has [ text "runbook" ]
                        , \_ -> view tagged |> Query.hasNot [ id "av-desk-from" ]
                        , \_ -> tagged |> step (Untag "runbook") |> (\m -> ( m.address.tags, Maybe.map .seq m.asked )) |> Expect.equal ( [], Just 2 )

                        -- Every tag of the Docs page's filter is carried, each a chip of its own.
                        , \_ -> Address.fromQuery "q=crop&tag=runbook%2Cstatus%3Atodo,runbook" |> (\a -> ( a.tags, Address.toQuery a )) |> Expect.equal ( [ "runbook", "status:todo" ], "q=crop&tag=runbook%2Cstatus%3Atodo" )
                        , \_ -> Address.typed "tag:a crop tag:b tag:a" |> .tags |> Expect.equal [ "a", "b" ]
                        , \_ ->
                            Desk.arrive ctx "q=crop&in=docs&tag=runbook,ops" Desk.init
                                |> (\( m, _, _ ) -> m)
                                |> Expect.all
                                    [ view >> Query.findAll [ class "av-desk-tag" ] >> Query.count (Expect.equal 2)
                                    , step (Untag "runbook") >> .address >> .tags >> Expect.equal [ "ops" ]
                                    ]

                        -- A tag the workspace does not have is said.
                        , \_ ->
                            shown
                                |> step (Typed "crop tag:nosuchtag")
                                |> (\m -> step (Settled m.typed) m)
                                |> (\m -> step (Got m.seq (Ok { three | hits = [], count = 0, read = { q = "crop", near = Nothing, maybe = Nothing, from = Nothing, noTags = [ "nosuchtag" ], skillsOut = Nothing } })) m)
                                |> view
                                |> Query.find [ id "av-desk-notag" ]
                                |> Query.has [ text "No tag here is called “nosuchtag”." ]
                        , \_ -> tagged |> step (SetKinds All) |> .address |> .tags |> Expect.equal []
                        , \_ -> Address.sameSearch tagged.address { empty | q = "crop", kinds = Docs } |> Expect.equal False
                        , \_ -> Address.fromQuery "q=x&tag=Not_one" |> .tags |> Expect.equal []

                        -- From Docs with a tag while the last search is kept: the same words, within the tag.
                        , \_ ->
                            Desk.arrive ctx "in=docs&tag=runbook" (Desk.leave ctx shown |> Tuple.first)
                                |> (\( m, _, o ) -> ( m.address.tags, m.address.kinds, o ))
                                |> Expect.equal ( [ "runbook" ], Docs, Replace "q=crop&in=docs&tag=runbook" )
                        ]
                        ()
            , test "the same words under another filter are the same words; other words are not" <|
                \_ ->
                    Expect.all
                        [ \_ -> Address.sameWords (Address.searchKey { empty | q = "crop" }) (Address.searchKey { empty | q = "crop ", kinds = Docs, state = Address.Open, from = Just "mara", tags = [ "ops" ] }) |> Expect.equal True
                        , \_ -> Address.sameWords (Address.searchKey { empty | q = "crop" }) (Address.searchKey { empty | q = "crop box" }) |> Expect.equal False
                        , \_ -> Address.sameWords (Address.searchKey { empty | q = "crop" }) (Address.searchKey { empty | q = "crop", exact = True }) |> Expect.equal False
                        , \_ -> Address.sameWords "" (Address.searchKey { empty | q = "crop" }) |> Expect.equal False
                        ]
                        ()
            , test "recent searches: the last eight, each once, the newest first; one removed, all cleared; read back as kept" <|
                \_ ->
                    let
                        searched words model =
                            model |> step (Typed words) |> (\m -> step (Settled m.typed) m) |> (\m -> step (Got m.seq (Ok three)) m) |> (\m -> Desk.leave ctx m |> Tuple.first) |> arrive ""

                        many =
                            List.foldl searched (Desk.init |> arrive "") [ "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "two" ]

                        start model =
                            model |> step Clear |> view
                    in
                    Expect.all
                        [ \_ -> many.recent |> Expect.equal [ "two", "nine", "eight", "seven", "six", "five", "four", "three" ]
                        , \_ -> many |> step (Forget "nine") |> .recent |> Expect.equal [ "two", "eight", "seven", "six", "five", "four", "three" ]
                        , \_ -> many |> step ForgetAll |> .recent |> Expect.equal []
                        , \_ -> start many |> Query.findAll [ class "av-desk-recent" ] |> Query.count (Expect.equal 8)
                        , \_ -> start many |> Query.find [ id "av-desk-recent-x-1" ] |> Event.simulate Event.click |> Event.expect (Forget "nine")
                        , \_ -> start many |> Query.find [ id "av-desk-recent-clear" ] |> Event.simulate Event.click |> Event.expect ForgetAll
                        , \_ -> start (many |> step ForgetAll) |> Query.hasNot [ id "av-desk-recent-clear" ]
                        , \_ -> Desk.recents (Just "[\"crop\",\" \",\"invite link\"]") Desk.init |> .recent |> Expect.equal [ "crop", "invite link" ]
                        , \_ -> Desk.recents (Just "not a list") many |> .recent |> Expect.equal []
                        , \_ -> Desk.recents Nothing many |> .recent |> Expect.equal []

                        -- On a phone, the browser's Back from the pane: the results, the row just read
                        -- still selected (not the one selected before it), and the address says so.
                        , \_ ->
                            shown
                                |> step (Tapped (Thread 9) Nothing True)
                                |> Desk.arrive ctx shown.wrote
                                |> (\( m, _, o ) -> ( ( m.address.pick, m.address.reading ), o ))
                                |> Expect.equal ( ( Just (Thread 9), False ), Replace "q=crop&thread=9&m=91" )

                        -- A key that is not the Desk's (Home, a letter) ends the stepping: right is the caret's again.
                        , \_ -> shown |> step (Key Right) |> (\m -> ( m.stepping, (step Unstep m).stepping )) |> Expect.equal ( True, False )

                        -- Kept for the person, not the browser: another person's are under another key.
                        , \_ -> Desk.recentsKey { slug = "harbor-7j3d", readerId = "6f1c" } |> Expect.equal "av-searches-harbor-7j3d-6f1c-0"

                        -- From the empty box: Down goes into them, Up back to the box, Enter searches the one the arrows are on.
                        , \_ -> [ Select.among 3 1 Nothing, Select.among 3 1 (Just 0), Select.among 3 1 (Just 2), Select.among 3 -1 (Just 1), Select.among 3 -1 (Just 0), Select.among 3 -1 Nothing, Select.among 0 1 Nothing ] |> Expect.equal [ Just 0, Just 1, Just 2, Just 0, Nothing, Nothing, Nothing ]
                        , \_ -> many |> step Clear |> step (Key Down) |> step (Key Down) |> (\m -> ( m.recentAt, view m |> Query.find [ class "av-desk-recent", class "is-sel" ] |> Query.has [ text "nine" ] )) |> Tuple.first |> Expect.equal (Just 1)
                        , \_ -> many |> step Clear |> step (Key Down) |> step (Key Down) |> view |> Query.find [ class "av-desk-recent", class "is-sel" ] |> Query.has [ text "nine" ]
                        , \_ -> many |> step Clear |> step (Key Down) |> step (Key Down) |> step (Key Enter) |> (\m -> ( m.address.q, m.recentAt, m.asked /= Nothing )) |> Expect.equal ( "nine", Nothing, True )
                        , \_ -> many |> step Clear |> step (Key Down) |> step (Key Up) |> .recentAt |> Expect.equal Nothing
                        , \_ -> many |> step Clear |> step (Key Enter) |> .address |> .q |> Expect.equal ""
                        ]
                        ()
            , test "the pane pages: near its top the page before is read and goes in above, near its end the one after" <|
                \_ ->
                    let
                        long =
                            thread 7 "thread-7" |> (\t -> { t | lastMessageId = 90 })

                        page =
                            opened long [ message 40 7 "forty", message 41 7 "the crop box" ]

                        paned =
                            shown |> step (GotThread ( Thread 7, Just 71 ) (Ok { page | more = True, messages = [ message 70 7 "seventy", message 71 7 "the crop box" ] }))

                        ids model =
                            case model.pane of
                                Just (Desk.ThreadPane p) ->
                                    List.map .id p.messages

                                _ ->
                                    []

                        top =
                            paned |> step (PaneAt { top = 10, height = 4000, view = 600 })

                        end =
                            paned |> step (PaneAt { top = 3300, height = 4000, view = 600 })
                    in
                    Expect.all
                        [ \_ -> ids paned |> Expect.equal [ 70, 71 ]
                        , \_ -> top.paneMore |> Expect.equal (Just ( True, 70 ))

                        -- Asked once: a second scroll while it is on its way asks nothing.
                        , \_ -> top |> step (PaneAt { top = 3300, height = 4000, view = 600 }) |> .paneMore |> Expect.equal (Just ( True, 70 ))
                        , \_ -> top |> step (GotPage True 7 70 (Ok { page | more = False })) |> (\m -> ( ids m, m.paneMore )) |> Expect.equal ( [ 40, 41, 70, 71 ], Nothing )
                        , \_ -> end.paneMore |> Expect.equal (Just ( False, 71 ))
                        , \_ -> end |> step (GotPage False 7 71 (Ok { page | messages = [ message 71 7 "again", message 80 7 "eighty" ] })) |> ids |> Expect.equal [ 70, 71, 80 ]

                        -- An answer for another thread, or another edge, is dropped.
                        , \_ -> end |> step (GotPage False 9 71 (Ok page)) |> ids |> Expect.equal [ 70, 71 ]
                        , \_ -> end |> step (GotPage True 7 70 (Ok page)) |> ids |> Expect.equal [ 70, 71 ]

                        -- The middle of the pane asks nothing; nor the end of a thread whose last message is here.
                        , \_ -> paned |> step (PaneAt { top = 1500, height = 4000, view = 600 }) |> .paneMore |> Expect.equal Nothing

                        -- An answer that arrives after Escape does not write the address:
                        -- the Desk is not brought back.
                        , \_ ->
                            let
                                typing =
                                    asked

                                left =
                                    Desk.leave ctx typing |> Tuple.first
                            in
                            ( out (Got left.seq (Ok three)) left, out (Got typing.seq (Ok three)) typing /= Desk.None )
                                |> Expect.equal ( Desk.None, True )

                        -- What the pane shows and was brought to is not brought again (the
                        -- asking keeps its number): the thread's matches arriving, or a
                        -- page more, never take a reader who scrolled away back to the
                        -- message. Another message is another asking.
                        , \_ ->
                            paned
                                |> step (GotMatches 7 (Address.searchKey paned.address) (Ok { ids = [ 70, 71 ], words = [ "crop" ] }))
                                |> (\m -> ( m.finds == paned.finds, m.address.message ))
                                |> Expect.equal ( True, Just 71 )
                        , \_ ->
                            paned
                                |> step (GotMatches 7 (Address.searchKey paned.address) (Ok { ids = [ 70, 71 ], words = [ "crop" ] }))
                                |> step (StepMatch -1)
                                |> (\m -> ( m.finds > paned.finds, m.address.message ))
                                |> Expect.equal ( True, Just 70 )
                        , \_ ->
                            shown
                                |> step (GotThread ( Thread 7, Just 71 ) (Ok (opened (thread 7 "thread-7") [ message 1 7 "the crop box" ])))
                                |> step (PaneAt { top = 0, height = 400, view = 600 })
                                |> .paneMore
                                |> Expect.equal Nothing
                        ]
                        ()
            ]
        ]
