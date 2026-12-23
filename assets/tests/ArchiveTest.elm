module ArchiveTest exposing (suite)

{-| The archive card and an archived thread's head (docs/client.md, "The
archive card"): what each state shows, to whom each button is drawn, the
ten minutes, the chip, the tap, the record heard live, and that a tab
still running the last release's decoders, or this one reading a later
server's card, keeps the message's words.
-}

import Expect
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Time
import Workspace.Api as W exposing (Author(..))
import Workspace.Archive as Archive exposing (Phase(..), Tap(..))
import Workspace.Config as Config
import Workspace.Http as Api
import Workspace.Page as Page exposing (Msg(..), Row(..))
import Workspace.Route as Route


asked : Int
asked =
    1000000


card : String -> W.ArchiveCard
card state =
    { id = 4
    , state = state
    , at = 9
    , askedBy = Just { id = "mara", name = "mara" }
    , askedMs = asked
    , summary = Nothing
    , questions = []
    , open = []
    , releases = []
    , answeredBy = Nothing
    , closedMs = Nothing
    , threadArchived = False
    }


ready : W.ArchiveCard
ready =
    let
        c =
            card "ready"
    in
    { c | summary = Just "Moved the bell.", questions = [ "Where is the bell?", "Why did it stick?" ], releases = [ "v25", "v26" ] }


notReady : W.ArchiveCard
notReady =
    let
        c =
            card "not_ready"
    in
    { c | open = [ "A card is pending.", "PR 12 is not live." ] }


owner : Archive.Reader
owner =
    { me = "olga", role = "owner", startedBy = Just "mia" }


maker : Archive.Reader
maker =
    { me = "mia", role = "member", startedBy = Just "mia" }


asker : Archive.Reader
asker =
    { me = "mara", role = "member", startedBy = Just "mia" }


bystander : Archive.Reader
bystander =
    { me = "bo", role = "member", startedBy = Just "mia" }


labels : Archive.Reader -> Int -> W.ArchiveCard -> List ( String, Bool )
labels reader now c =
    Archive.buttons reader (Archive.phase now c) c |> List.map (\b -> ( b.label, b.primary ))


draw : Archive.Reader -> Int -> W.ArchiveCard -> Query.Single Tap
draw reader now c =
    Archive.cardView
        { reader = reader
        , now = now
        , clock = \_ -> "9:02 pm"
        , at = 2000
        , messageId = 9
        , isNew = False
        , busy = False
        , agent = "The deployer"
        , releasePath = \v -> "/w/harbor/releases/" ++ v
        , tap = identity
        }
        c
        |> Query.fromHtml


record : W.Record
record =
    { archivedMs = Just 5000
    , archivedBy = Just { name = "mara", role = Just "owner" }
    , summary = Just "Moved the bell."
    , questions = [ "Where is the bell?" ]
    , written = Just { by = "agent", name = "Agent", atMs = Just 4000 }
    , releases = [ "v25" ]
    , messages = 14
    }


type HeadMsg
    = Edit
    | Cancel
    | Summary String
    | Questions String
    | Save


head : Archive.Reader -> Maybe Archive.Draft -> W.Record -> Query.Single HeadMsg
head reader draft r =
    Archive.headView
        { reader = reader
        , title = "Bell in the top bar"
        , day = \_ -> "today"
        , releasePath = \v -> "/w/harbor/releases/" ++ v
        , draft = draft
        , edit = Edit
        , cancel = Cancel
        , summary = Summary
        , questions = Questions
        , save = Save
        }
        r
        |> Query.fromHtml


thread : W.Thread
thread =
    { id = 7, title = "Bell in the top bar", lastMessageMs = 9000, lastMessageId = 9, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Just "mia", starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


message : Int -> Author -> String -> W.Message
message n author body =
    { id = n, threadId = 7, kind = "text", author = author, body = body, replies = [], card = Nothing, images = [], at = 1000 * n, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


mara : Author
mara =
    Person { id = "mara", name = "mara", role = Just "member" }


shortcuts : List W.Shortcut
shortcuts =
    [ { label = "Status?", action = "send" }, { label = "Archive?", action = "archive" }, { label = "New nit", action = "attach" } ]


step : Msg -> Page.Model -> Page.Model
step msg model =
    let
        ( next, _, _ ) =
            Page.update msg model
    in
    next


opened : String -> String -> W.Thread -> List W.Message -> Maybe W.Record -> Page.Model
opened role me t messages r =
    Page.init Config.defaults (Route.Thread 7)
        |> Tuple.first
        |> step (GotThread 0 (Ok { role = role, me = me, thread = t, shortcuts = shortcuts, messages = messages, more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = r }))


heard : String -> E.Value -> Msg
heard kind payload =
    Incoming (E.object [ ( "type", E.string kind ), ( "payload", payload ) ])


recordJson : Maybe String -> E.Value
recordJson archivedBy =
    E.object
        [ ( "thread_id", E.int 7 )
        , ( "record"
          , E.object
                [ ( "archived_ms", E.int 5000 )
                , ( "archived_by"
                  , case archivedBy of
                        Just name ->
                            E.object [ ( "name", E.string name ), ( "role", E.string "owner" ) ]

                        Nothing ->
                            E.null
                  )
                , ( "summary", E.string "Heard live." )
                , ( "questions", E.list E.string [ "Q?" ] )
                , ( "written", E.object [ ( "by", E.string "person" ), ( "name", E.string "olga" ), ( "at_ms", E.int 7000 ) ] )
                , ( "releases", E.list E.string [] )
                , ( "messages", E.int 3 )
                ]
          )
        ]


suite : Test
suite =
    describe "The archive card"
        [ describe "its states"
            [ test "checking turns stale exactly ten minutes after it was asked; a clock not yet read makes nothing stale" <|
                \_ ->
                    Expect.all
                        [ \_ -> Archive.phase (asked + Archive.staleMs - 1) (card "checking") |> Expect.equal Checking
                        , \_ -> Archive.phase (asked + Archive.staleMs) (card "checking") |> Expect.equal Stale
                        , \_ -> Archive.phase 0 (card "checking") |> Expect.equal Checking
                        , \_ -> Archive.staleMs |> Expect.equal 600000
                        ]
                        ()
            , test "every state the server knows, and one it does not" <|
                \_ ->
                    [ "checking", "ready", "not_ready", "archived", "kept", "cancelled", "withdrawn", "approved", "from-later" ]
                        |> List.map (\s -> Archive.phase asked (card s))
                        |> Expect.equal [ Checking, Ready, NotReady, Archive.Archived, Kept, Cancelled, Withdrawn, Other, Other ]
            , test "only checking, ready and not ready are live" <|
                \_ ->
                    [ "checking", "ready", "not_ready", "archived", "kept", "cancelled", "withdrawn" ]
                        |> List.filter (\s -> Archive.live (card s))
                        |> Expect.equal [ "checking", "ready", "not_ready" ]
            ]
        , describe "who is drawn which button"
            [ test "an owner and the thread's maker: every button, the wide one first" <|
                \_ ->
                    Expect.all
                        (List.concatMap
                            (\reader ->
                                [ \_ -> labels reader asked (card "checking") |> Expect.equal [ ( "Cancel", False ) ]
                                , \_ -> labels reader (asked + Archive.staleMs) (card "checking") |> Expect.equal [ ( "Archive without a summary", False ), ( "Cancel", False ) ]
                                , \_ -> labels reader asked ready |> Expect.equal [ ( "Archive", True ), ( "Not yet", False ) ]
                                , \_ -> labels reader asked notReady |> Expect.equal [ ( "Keep open", True ), ( "Archive anyway", False ) ]
                                ]
                            )
                            [ owner, maker ]
                        )
                        ()
            , test "whoever asked, a member who may not archive: only what keeps it open" <|
                \_ ->
                    Expect.all
                        [ \_ -> labels asker asked (card "checking") |> Expect.equal [ ( "Cancel", False ) ]
                        , \_ -> labels asker (asked + Archive.staleMs) (card "checking") |> Expect.equal [ ( "Cancel", False ) ]
                        , \_ -> labels asker asked ready |> Expect.equal [ ( "Not yet", False ) ]
                        , \_ -> labels asker asked notReady |> Expect.equal [ ( "Keep open", True ) ]
                        ]
                        ()
            , test "anyone else: no button in any state, and a line that says who can" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            [ card "checking", ready, notReady ]
                                |> List.concatMap (\c -> labels bystander asked c ++ labels bystander (asked + Archive.staleMs) c)
                                |> Expect.equal []
                        , \_ -> draw bystander asked ready |> Query.findAll [ tag "button" ] |> Query.count (Expect.equal 0)
                        , \_ -> draw bystander asked ready |> Query.has [ text "The thread's maker and the owners can archive it." ]
                        , \_ -> draw owner asked ready |> Query.hasNot [ class "av-acard-who" ]
                        ]
                        ()
            , test "a card the agent offered has no asker: a member who is not the maker keeps nothing open" <|
                \_ ->
                    labels asker
                        asked
                        (let
                            c =
                                ready
                         in
                         { c | askedBy = Nothing }
                        )
                        |> Expect.equal []
            , test "a closed card has no buttons for anyone" <|
                \_ ->
                    [ "archived", "kept", "cancelled", "withdrawn", "from-later" ]
                        |> List.concatMap (\s -> labels owner asked (card s))
                        |> Expect.equal []
            , test "no button says a ship card's words" <|
                \_ ->
                    [ card "checking", ready, notReady ]
                        |> List.concatMap (\c -> labels owner asked c ++ labels owner (asked + Archive.staleMs) c)
                        |> List.map Tuple.first
                        |> List.filter (\l -> List.member l [ "Ship it", "Approve" ])
                        |> Expect.equal []
            ]
        , describe "what it draws"
            [ test "checking: who asked, who answers, and Cancel" <|
                \_ ->
                    draw owner asked (card "checking")
                        |> Expect.all
                            [ Query.has [ text "ARCHIVE", text "Checking whether this thread is ready to archive", text "Asked by mara. The deployer answers here." ]
                            , Query.findAll [ class "av-acard-skel" ] >> Query.count (Expect.equal 2)
                            , Query.findAll [ tag "button" ] >> Query.count (Expect.equal 1)
                            , Query.has [ id "av-acard-4", attribute (Html.Attributes.attribute "data-msg-id" "9") ]
                            ]
            , test "no agent answered: it says so, and offers Archive without a summary" <|
                \_ ->
                    draw owner (asked + Archive.staleMs) (card "checking")
                        |> Expect.all
                            [ Query.has [ text "Asked by mara. No agent has answered for 10 minutes; this fills in when one does." ]
                            , Query.has [ text "Archive without a summary", text "Cancel" ]
                            , Query.hasNot [ class "av-acard-skel" ]
                            ]
            , test "ready: the summary, each question a chip, the releases as links; a tap says which" <|
                \_ ->
                    draw owner asked ready
                        |> Expect.all
                            [ Query.has [ text "Archive this thread?", text "Moved the bell." ]
                            , Query.findAll [ class "av-acard-chip" ] >> Query.count (Expect.equal 2)
                            , Query.findAll [ class "av-acard-ver" ] >> Query.index 1 >> Query.has [ text "v26", attribute (Html.Attributes.href "/w/harbor/releases/v26") ]
                            , Query.find [ class "av-ship" ] >> Query.has [ text "Archive" ]
                            , Query.find [ class "av-ship" ] >> Event.simulate Event.click >> Event.expect TapArchive
                            , Query.find [ class "av-hold" ] >> Event.simulate Event.click >> Event.expect TapKeep
                            ]
            , test "not ready: what is open, Keep open the wide button" <|
                \_ ->
                    draw owner asked notReady
                        |> Expect.all
                            [ Query.has [ text "Not ready to archive yet", text "A card is pending.", text "PR 12 is not live." ]
                            , Query.find [ class "av-ship" ] >> Query.has [ text "Keep open" ]
                            , Query.find [ class "av-ship" ] >> Event.simulate Event.click >> Event.expect TapKeep
                            , Query.find [ class "av-hold" ] >> Event.simulate Event.click >> Event.expect TapArchive
                            ]
            , test "archived: where the summary is, and who archived, a person" <|
                \_ ->
                    let
                        c =
                            { ready | state = "archived", answeredBy = Just { name = "mara", role = Just "owner" }, closedMs = Just 3000, threadArchived = True }
                    in
                    Expect.all
                        [ \_ ->
                            draw owner asked c
                                |> Expect.all
                                    [ Query.has [ text "The summary and the questions are at the top of this thread.", text "Archived by mara · 9:02 pm", class "av-chip-person" ]
                                    , Query.hasNot [ tag "button" ]
                                    , Query.hasNot [ class "av-acard-chip" ]
                                    ]
                        , \_ -> draw owner asked { c | summary = Nothing } |> Query.has [ text "Archived without a summary." ]
                        , \_ -> draw owner asked { c | threadArchived = False } |> Query.has [ text "This thread was opened again since. Its summary is kept." ]
                        ]
                        ()
            , test "kept open, cancelled, closed by the bar's button, withdrawn" <|
                \_ ->
                    let
                        by =
                            Just { name = "mara", role = Just "member" }
                    in
                    Expect.all
                        [ \_ -> draw owner asked { ready | state = "kept", answeredBy = by, closedMs = Just 1 } |> Query.has [ text "Kept open by mara · 9:02 pm", text "Moved the bell." ]
                        , \_ -> draw owner asked { notReady | state = "kept", answeredBy = by } |> Query.has [ text "A card is pending.", text "Kept open by mara" ]
                        , \_ ->
                            draw owner
                                asked
                                (let
                                    c =
                                        card "cancelled"
                                 in
                                 { c | answeredBy = by }
                                )
                                |> Query.has [ text "Cancelled by mara" ]
                        , \_ -> draw owner asked (card "cancelled") |> Query.has [ text "Closed: the thread was archived" ]
                        , \_ -> draw owner asked { ready | state = "withdrawn", closedMs = Just 1 } |> Query.has [ text "Withdrawn · 9:02 pm" ]
                        ]
                        ()
            , test "the title follows the state: a live card asks, a closed one says what became of it" <|
                \_ ->
                    let
                        by =
                            Just { name = "mara", role = Just "owner" }

                        titled c =
                            ( c.state, Archive.titleOf (Archive.phase asked c) c )

                        closed =
                            [ { ready | state = "archived", answeredBy = by }
                            , { ready | state = "kept", answeredBy = by }
                            , { notReady | state = "kept", answeredBy = by }
                            , { ready | state = "cancelled", answeredBy = by }
                            , { ready | state = "cancelled" }
                            , { ready | state = "withdrawn" }
                            ]
                    in
                    Expect.all
                        [ \_ ->
                            List.map titled [ card "checking", ready, notReady ]
                                |> Expect.equal
                                    [ ( "checking", "Checking whether this thread is ready to archive" )
                                    , ( "ready", "Archive this thread?" )
                                    , ( "not_ready", "Not ready to archive yet" )
                                    ]
                        , \_ ->
                            List.map (titled >> Tuple.second) closed
                                |> Expect.equal [ "Thread archived", "Kept open", "Kept open", "Archive request cancelled", "Archive request closed", "Archive card withdrawn" ]

                        -- No closed card still asks, in its title or anywhere on it.
                        , \_ ->
                            closed
                                |> List.map (\c -> draw owner asked c |> Query.hasNot [ text "Archive this thread?" ])
                                |> List.all (\e -> e == Expect.pass)
                                |> Expect.equal True
                        , \_ -> draw owner asked { ready | state = "archived", answeredBy = by, threadArchived = True } |> Query.find [ class "av-card-title" ] |> Query.has [ text "Thread archived" ]
                        ]
                        ()
            , test "a tap on its way: the buttons wait where they are" <|
                \_ ->
                    Archive.cardView { reader = owner, now = asked, clock = \_ -> "", at = 0, messageId = 9, isNew = False, busy = True, agent = "The deployer", releasePath = identity, tap = identity } ready
                        |> Query.fromHtml
                        |> Query.findAll [ tag "button", attribute (Html.Attributes.disabled True) ]
                        |> Query.count (Expect.equal 2)
            ]
        , describe "an archived thread's head"
            [ test "its title, who archived it and when, its releases, its messages, its summary and questions; Edit for whoever may archive" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            head owner Nothing record
                                |> Expect.all
                                    [ Query.find [ id "av-arch-title" ] >> Query.has [ text "Bell in the top bar" ]
                                    , Query.find [ id "av-arch-meta" ] >> Query.has [ text "Archived", text " today", text "mara", class "av-chip-person", text "v25", text " · 14 messages" ]
                                    , Query.has [ text "Moved the bell." ]
                                    , Query.findAll [ class "av-acard-chip" ] >> Query.count (Expect.equal 1)
                                    , Query.find [ id "av-arch-edit" ] >> Event.simulate Event.click >> Event.expect Edit
                                    ]
                        , \_ -> head maker Nothing record |> Query.has [ id "av-arch-edit" ]
                        , \_ -> head bystander Nothing record |> Query.hasNot [ id "av-arch-edit" ]
                        , \_ -> head asker Nothing record |> Query.hasNot [ id "av-arch-edit" ]
                        ]
                        ()
            , test "archived by the bar's button: no name, no summary, one message" <|
                \_ ->
                    head owner Nothing { record | archivedBy = Nothing, summary = Nothing, questions = [], releases = [], messages = 1 }
                        |> Expect.all
                            [ Query.find [ id "av-arch-meta" ] >> Query.has [ text " today", text " · 1 message" ]
                            , Query.hasNot [ class "av-chip-person" ]
                            , Query.hasNot [ class "av-arch-summary" ]
                            , Query.hasNot [ class "av-acard-chip" ]
                            ]
            , test "editing: the summary and the questions one a line; what is sent is trimmed, blank lines left out" <|
                \_ ->
                    let
                        draft =
                            Archive.draftOf { record | questions = [ "Where is the bell?", "Why?" ] }
                    in
                    Expect.all
                        [ \_ -> draft.questions |> Expect.equal "Where is the bell?\nWhy?"
                        , \_ -> head owner (Just draft) record |> Query.has [ id "av-arch-form", id "av-arch-save" ]
                        , \_ -> head owner (Just draft) record |> Query.hasNot [ id "av-arch-edit" ]
                        , \_ -> head owner (Just draft) record |> Query.find [ id "av-arch-form" ] |> Event.simulate Event.submit |> Event.expect Save
                        , \_ ->
                            Archive.edited { draft | summary = "  Two\n lines  ", questions = " One?\n\n  Two? \n" }
                                |> Expect.equal { summary = "Two lines", questions = [ "One?", "Two?" ] }
                        , \_ -> Archive.questionsOf "" |> Expect.equal []
                        ]
                        ()
            ]
        , describe "in the page"
            [ test "a person's Archive? is their words, then the card; the agent's card is the card alone; a tap is no row" <|
                \_ ->
                    let
                        asks =
                            message 1 mara "Archive?"

                        answers =
                            message 2 (Agent W.deployer) "Ready to archive."

                        tap =
                            message 3 mara "Archive"

                        kinds messages =
                            Page.rows Time.utc 5000 "mara" messages
                                |> List.filterMap
                                    (\row ->
                                        case row of
                                            Group g ->
                                                Just ("group:" ++ String.join "," (List.map .body g.messages))

                                            ArchiveRow m c ->
                                                Just ("card:" ++ String.fromInt m.id ++ ":" ++ c.state)

                                            _ ->
                                                Nothing
                                    )
                    in
                    Expect.all
                        [ \_ -> kinds [ { asks | archive = Just (card "checking") } ] |> Expect.equal [ "group:Archive?", "card:1:checking" ]
                        , \_ -> kinds [ asks, { answers | archive = Just ready }, { tap | archiveTap = Just 4 } ] |> Expect.equal [ "group:Archive?", "card:2:ready" ]

                        -- A state from a later server: the message's words.
                        , \_ -> kinds [ { answers | archive = Just (card "from-later") } ] |> Expect.equal [ "group:Ready to archive." ]
                        ]
                        ()
            , test "the chip is among the open thread's; not on an archived thread, not on a new one" <|
                \_ ->
                    let
                        has model =
                            Page.chips model |> Tuple.second |> List.map .label |> List.member "Archive?"
                    in
                    Expect.all
                        [ \_ -> has (opened "member" "mara" thread [] Nothing) |> Expect.equal True
                        , \_ -> has (opened "member" "mara" { thread | archived = True } [] Nothing) |> Expect.equal False
                        , \_ -> has (Page.init Config.defaults Route.Inbox |> Tuple.first) |> Expect.equal False
                        ]
                        ()
            , test "pressing it asks once; with a live card here it asks nothing (it goes to the one there)" <|
                \_ ->
                    let
                        chip =
                            { label = "Archive?", action = "archive" }

                        asks =
                            message 1 mara "Archive?"

                        said model =
                            model.current |> Maybe.map (.messages >> List.map .body) |> Maybe.withDefault []
                    in
                    Expect.all
                        [ \_ -> opened "member" "mara" thread [] Nothing |> step (PressedShortcut chip) |> .archiveAsking |> Expect.equal True

                        -- Never sent as words, and never twice.
                        , \_ -> opened "member" "mara" thread [] Nothing |> step (PressedShortcut chip) |> step (PressedShortcut chip) |> (\m -> ( m.pending, said m )) |> Expect.equal ( [], [] )
                        , \_ -> opened "member" "mara" thread [ { asks | archive = Just (card "checking") } ] Nothing |> step (PressedShortcut chip) |> .archiveAsking |> Expect.equal False
                        , \_ ->
                            opened "member" "mara" thread [] Nothing
                                |> step (PressedShortcut chip)
                                |> step (ArchiveAsked (Ok { asks | archive = Just (card "checking") }))
                                |> (\m -> ( m.archiveAsking, said m ))
                                |> Expect.equal ( False, [ "Archive?" ] )
                        ]
                        ()
            , test "a tap that archives: the card is as the server says, the thread archived here, and the reader stays in it" <|
                \_ ->
                    let
                        answers =
                            message 2 (Agent W.deployer) "Ready to archive."

                        before =
                            opened "owner" "olga" thread [ { answers | archive = Just ready } ] Nothing

                        tapped =
                            Ok
                                { message = Just { answers | archive = Just { ready | state = "archived", threadArchived = True } }
                                , answer =
                                    let
                                        t =
                                            message 3 (Person { id = "olga", name = "olga", role = Just "owner" }) "Archive"
                                    in
                                    { t | archiveTap = Just 4 }
                                }

                        ( after, _, out ) =
                            before |> step (ArchiveTap 2 ready TapArchive) |> Page.update (ArchiveTapped 2 tapped)
                    in
                    Expect.all
                        [ \_ -> before |> step (ArchiveTap 2 ready TapArchive) |> .answering |> Expect.equal (Just 2)
                        , \_ -> after.answering |> Expect.equal Nothing
                        , \_ -> after.current |> Maybe.map (.thread >> .archived) |> Expect.equal (Just True)
                        , \_ -> after.current |> Maybe.map (.messages >> List.filterMap .archive >> List.map .state) |> Expect.equal (Just [ "archived" ])
                        , \_ -> out |> Expect.equal Page.NoOut
                        , \_ -> after.selected |> Expect.equal (Just 7)
                        ]
                        ()
            , test "a tap refused (closed, or changed by the agent): said at the foot, and the buttons are back" <|
                \_ ->
                    let
                        answers =
                            message 2 (Agent W.deployer) "Ready to archive."

                        after =
                            opened "owner" "olga" thread [ { answers | archive = Just ready } ] Nothing
                                |> step (ArchiveTap 2 ready TapArchive)
                                |> step (ArchiveTapped 2 (Err (Api.ApiError { code = "changed", message = "The agent changed this card a moment ago: read it again." })))
                    in
                    ( after.answering, after.said ) |> Expect.equal ( Nothing, Just "The agent changed this card a moment ago: read it again." )
            , test "the record heard live is the head's; a read sent before it does not put the old one back" <|
                \_ ->
                    let
                        start =
                            opened "owner" "olga" { thread | archived = True } [] (Just record)

                        heardLive =
                            start |> step (heard "record" (recordJson (Just "olga")))

                        stale =
                            heardLive |> step (GotThread 0 (Ok { role = "owner", me = "olga", thread = { thread | archived = True }, shortcuts = shortcuts, messages = [], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Just record }))

                        summary model =
                            model.current |> Maybe.andThen .record |> Maybe.andThen .summary
                    in
                    Expect.all
                        [ \_ -> summary start |> Expect.equal (Just "Moved the bell.")
                        , \_ -> summary heardLive |> Expect.equal (Just "Heard live.")
                        , \_ -> summary stale |> Expect.equal (Just "Heard live.")
                        , \_ -> start |> step (heard "record" (E.object [ ( "thread_id", E.int 8 ), ( "record", E.null ) ])) |> summary |> Expect.equal (Just "Moved the bell.")
                        ]
                        ()
            , test "the head is drawn over an archived thread's messages, and not over an open thread's" <|
                \_ ->
                    let
                        page model =
                            Page.view model |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> opened "owner" "olga" { thread | archived = True } [] (Just record) |> step (Tick (Time.millisToPosix 6000)) |> page |> Query.has [ id "av-arch-head", text "Archived today · mara" ]
                        , \_ -> opened "owner" "olga" thread [] (Just { record | archivedMs = Nothing, archivedBy = Nothing }) |> page |> Query.hasNot [ id "av-arch-head" ]
                        , \_ -> opened "owner" "olga" { thread | archived = True } [] Nothing |> page |> Query.hasNot [ id "av-arch-head" ]
                        ]
                        ()
            , test "someone else saves while the draft is open: theirs is drawn under the fields, what was typed stays, and Save is made from theirs" <|
                \_ ->
                    let
                        editing =
                            opened "owner" "mia" { thread | archived = True } [] (Just record) |> step RecordEdit |> step (RecordSummary "Mine.")

                        overtaken =
                            editing |> step (heard "record" (recordJson (Just "olga")))

                        now model =
                            model.current |> Maybe.andThen .record

                        sent model =
                            model.recordEdit |> Maybe.map (\d -> Archive.saving d (now model))

                        page model =
                            Page.view model |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> editing.recordEdit |> Maybe.map .from |> Expect.equal (Just (Just 4000))
                        , \_ -> sent editing |> Maybe.map .at |> Expect.equal (Just (Just 4000))
                        , \_ -> page editing |> Query.hasNot [ id "av-arch-theirs" ]

                        -- Heard live: theirs under the fields, mine still in them.
                        , \_ -> overtaken.recordEdit |> Maybe.map .summary |> Expect.equal (Just "Mine.")
                        , \_ -> page overtaken |> Query.find [ id "av-arch-theirs" ] |> Query.has [ text "olga saved this while you were editing. Theirs is below; Save replaces it with yours.", text "Heard live.", text "Q?" ]
                        , \_ -> sent overtaken |> Expect.equal (Just { summary = "Mine.", questions = [ "Where is the bell?" ], at = Just 7000 })

                        -- Not heard, and the save refused: nothing typed is lost, no error said twice, the thread read again.
                        , \_ ->
                            editing
                                |> step RecordSave
                                |> step (RecordSaved 7 (Err (Api.ApiError { code = "record_changed", message = "Someone else saved this summary while you were editing." })))
                                |> .recordEdit
                                |> Maybe.map (\d -> ( d.summary, d.busy, d.error ))
                                |> Expect.equal (Just ( "Mine.", False, Nothing ))

                        -- While my own save is on its way, the record heard is not called someone else's.
                        , \_ -> overtaken |> step RecordSave |> page |> Query.hasNot [ id "av-arch-theirs" ]
                        , \_ -> Archive.overtaken (Archive.draftOf record) record |> Expect.equal False
                        , \_ -> Archive.overtaken (Archive.draftOf { record | written = Nothing }) record |> Expect.equal True
                        ]
                        ()
            , test "Edit opens the draft, Save sends once, the saved record is the head's" <|
                \_ ->
                    let
                        editing =
                            opened "owner" "olga" { thread | archived = True } [] (Just record) |> step RecordEdit |> step (RecordSummary "Better.") |> step (RecordQuestions "One?\nTwo?")

                        saving =
                            editing |> step RecordSave
                    in
                    Expect.all
                        [ \_ -> editing.recordEdit |> Maybe.map Archive.edited |> Expect.equal (Just { summary = "Better.", questions = [ "One?", "Two?" ] })
                        , \_ -> saving.recordEdit |> Maybe.map .busy |> Expect.equal (Just True)
                        , \_ -> saving |> step (RecordSaved 7 (Ok { record | summary = Just "Better." })) |> (\m -> ( m.recordEdit, m.current |> Maybe.andThen .record |> Maybe.andThen .summary )) |> Expect.equal ( Nothing, Just "Better." )
                        , \_ -> saving |> step (RecordSaved 7 (Err (Api.ApiError { code = "validation_failed", message = "The summary is 600 characters at most." }))) |> .recordEdit |> Maybe.map (\d -> ( d.busy, d.error )) |> Expect.equal (Just ( False, Just "The summary is 600 characters at most." ))
                        , \_ -> editing |> step RecordEditCancel |> .recordEdit |> Expect.equal Nothing
                        ]
                        ()
            ]
        , test "an archived thread with a summary or questions opens at its head, the first time; nothing else moves from where it went" <|
            \_ ->
                let
                    bare =
                        { record | summary = Nothing, questions = [] }
                in
                Expect.all
                    [ \_ -> Archive.opensAt { first = True, archived = True, record = Just record } (Just "bottom") |> Expect.equal (Just "top")
                    , \_ -> Archive.opensAt { first = True, archived = True, record = Just { bare | questions = [ "Q?" ] } } (Just "bottom") |> Expect.equal (Just "top")
                    , \_ -> Archive.opensAt { first = False, archived = True, record = Just record } (Just "bottom") |> Expect.equal (Just "bottom")
                    , \_ -> Archive.opensAt { first = True, archived = False, record = Just record } (Just "bottom") |> Expect.equal (Just "bottom")
                    , \_ -> Archive.opensAt { first = True, archived = True, record = Just bare } (Just "bottom") |> Expect.equal (Just "bottom")
                    , \_ -> Archive.opensAt { first = True, archived = True, record = Nothing } (Just "bottom") |> Expect.equal (Just "bottom")
                    , \_ -> Archive.opensAt { first = True, archived = True, record = Just record } (Just "keep") |> Expect.equal (Just "keep")
                    , \_ -> Archive.opensAt { first = True, archived = True, record = Just record } Nothing |> Expect.equal Nothing
                    ]
                    ()
        , describe "the wire"
            [ test "a message carrying a card, and the tap that answered it" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            D.decodeString W.messageDecoder (cardMessage "ready")
                                |> Result.map (.archive >> Maybe.map (\c -> ( ( c.id, c.state, c.at ), ( c.summary, c.questions, c.releases ), Maybe.map .name c.askedBy )))
                                |> Expect.equal (Ok (Just ( ( 4, "ready", 9 ), ( Just "Moved the bell.", [ "Where?" ], [ "v25" ] ), Just "mara" )))
                        , \_ -> D.decodeString W.messageDecoder tapMessage |> Result.map (\m -> ( m.archive, m.archiveTap, m.body )) |> Expect.equal (Ok ( Nothing, Just 4, "Archive" ))
                        ]
                        ()
            , test "a message from a server before the card: no card, no tap, its words" <|
                \_ ->
                    D.decodeString W.messageDecoder plainMessage
                        |> Result.map (\m -> ( m.archive, m.archiveTap, m.body ))
                        |> Expect.equal (Ok ( Nothing, Nothing, "Archive?" ))
            , test "a card this client cannot read leaves the message's words" <|
                \_ ->
                    D.decodeString W.messageDecoder (String.replace "\"state\":\"ready\"" "\"state\":7" (cardMessage "ready"))
                        |> Result.map (\m -> ( m.archive, m.body ))
                        |> Expect.equal (Ok ( Nothing, "Ready to archive." ))
            , test "a record, whole and bare" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            D.decodeValue W.recordEventDecoder (recordJson (Just "olga"))
                                |> Result.map (\e -> ( e.threadId, e.record |> Maybe.map (\r -> ( r.archivedBy |> Maybe.map .name, Maybe.map .by r.written, r.messages )) ))
                                |> Expect.equal (Ok ( 7, Just ( Just "olga", Just "person", 3 ) ))
                        , \_ ->
                            D.decodeString W.recordDecoder """{"archived_ms":5000,"archived_by":null,"summary":null,"questions":[],"written":null,"releases":[],"messages":2}"""
                                |> Result.map (\r -> ( r.archivedMs, r.archivedBy, ( r.summary, r.written ) ))
                                |> Expect.equal (Ok ( Just 5000, Nothing, ( Nothing, Nothing ) ))
                        ]
                        ()
            ]
        ]


cardMessage : String -> String
cardMessage state =
    """{"id":9,"thread_id":7,"kind":"text","author":{"kind":"agent","agent_id":null,"name":"Agent"},"body":"Ready to archive.","replies":[],"card":null,"images":[],"at_ms":1000,"client_ref":null,"aside":false,"tags":[],"reactions":[],"refs":[],"handover_ref":null,"links":[],"form":null,"answers_to":null,"archive":{"id":4,"state":\""""
        ++ state
        ++ """","at":9,"asked_by":{"id":"mara","name":"mara"},"asked_ms":1000,"summary":"Moved the bell.","questions":["Where?"],"open":[],"releases":["v25"],"answered_by":null,"closed_ms":null,"thread_archived":false},"archive_tap":null}"""


tapMessage : String
tapMessage =
    """{"id":10,"thread_id":7,"kind":"text","author":{"kind":"user","id":"mara","name":"mara","role":"owner"},"body":"Archive","replies":[],"card":null,"images":[],"at_ms":2000,"archive":null,"archive_tap":4}"""


plainMessage : String
plainMessage =
    """{"id":8,"thread_id":7,"kind":"text","author":{"kind":"user","id":"mara","name":"mara","role":"owner"},"body":"Archive?","replies":[],"card":null,"images":[],"at_ms":500}"""
