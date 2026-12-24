module MyAgentTest exposing (suite)

{-| "My agent" on the page: its address, the head's "Listening" line with
online or offline, the move control (only for the thread's starter or an
owner, only where the starter has an agent, nothing for anyone else), a
move's quiet line, and the panel: an owner's add, a member's ask and
reveal, the token shown once and gone when the reader leaves the view.
-}

import Expect
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Time
import Url
import Workspace.AgentPanel as AgentPanel
import Workspace.Api as W exposing (Author(..), Message)
import Workspace.Config as Config
import Workspace.DeployerKey as DeployerKey
import Workspace.Http as Api
import Workspace.Page as Page exposing (Msg(..), Row(..))
import Workspace.Route as Route
import Workspace.Settings as Settings


{-| A message to "My agent", which lives in the settings.
-}
mine : AgentPanel.Msg -> Msg
mine m =
    SettingsMsg (Settings.MineMsg m)


bo : W.ThreadAgent
bo =
    { id = 3, name = "Bo's agent", online = False }


thread : Maybe W.ThreadAgent -> Maybe W.ThreadAgent -> W.Thread
thread agent starter =
    { id = 7, title = "Louder", lastMessageMs = 0, lastMessageId = 3, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = agent, startedBy = Just "bo", starterAgent = starter, messages = 0, releases = 0, participants = [], pinned = False }


opened : String -> String -> W.Thread -> List Message -> Page.Model
opened role me t messages =
    let
        ( model, _ ) =
            Page.init Config.defaults (Route.Thread 7)

        ( landed, _, _ ) =
            Page.update
                (GotThread 0
                    (Ok
                        { role = role
                        , me = me
                        , thread = t
                        , shortcuts = []
                        , messages = messages
                        , more = False
                        , people = []
                        , reactionKinds = []
                        , docEvents = []
                        , searchEvents = []
                        , record = Nothing
                        }
                    )
                )
                model
    in
    landed


head : Page.Model -> Query.Single Msg
head model =
    Page.view model |> Query.fromHtml |> Query.find [ class "av-head-status" ]


panelJson : String -> String
panelJson me =
    """{"ok":true,"me":""" ++ me ++ ""","deployer":{"name":"Agent","online":true,"last_seen_ms":1},"requests":[],"agents":[]}"""


panel : String -> Page.Model
panel me =
    let
        ( model, _ ) =
            Page.init Config.defaults Route.MyAgent
    in
    case Api.parseBody AgentPanel.panelDecoder (panelJson me) of
        Ok p ->
            Page.update (mine (AgentPanel.Got (Ok p))) model |> (\( m, _, _ ) -> m)

        Err _ ->
            model


view : Page.Model -> Query.Single Msg
view model =
    Page.view model |> Query.fromHtml


suite : Test
suite =
    describe "My agent"
        [ test "its address is <base>/agent, both ways" <|
            \_ ->
                Expect.all
                    [ \_ -> Route.fromPath "/workspace" "/workspace/agent" |> Expect.equal (Just Route.MyAgent)
                    , \_ -> Route.toPath "/workspace" Route.MyAgent |> Expect.equal "/workspace/agent"
                    ]
                    ()
        , describe "the head"
            [ test "a builder's thread says who listens, and whether it is online" <|
                \_ ->
                    Expect.all
                        [ \_ -> opened "member" "kim" (thread (Just bo) (Just bo)) [] |> head |> Query.find [ id "av-head-agent" ] |> Query.has [ text "Listening: Bo's agent · offline" ]
                        , \_ -> opened "member" "kim" (thread (Just { bo | online = True }) (Just bo)) [] |> head |> Query.find [ id "av-head-agent" ] |> Query.has [ text "Listening: Bo's agent · online" ]
                        ]
                        ()
            , test "its starter may move a deployer's thread to their agent; the line says the deployer listens" <|
                \_ ->
                    let
                        h =
                            opened "member" "bo" (thread Nothing (Just bo)) [] |> head
                    in
                    Expect.all
                        [ \q -> q |> Query.find [ id "av-head-agent" ] |> Query.has [ text "Listening: the deployer" ]
                        , \q -> q |> Query.find [ id "av-move" ] |> Query.has [ attribute (Html.Attributes.attribute "data-tip" "Move to my agent") ]
                        ]
                        h
            , test "an owner may move it back to the deployer" <|
                \_ ->
                    opened "owner" "sam" (thread (Just bo) (Just bo)) []
                        |> head
                        |> Query.find [ id "av-move" ]
                        |> Query.has [ attribute (Html.Attributes.attribute "data-tip" "Move to the deployer") ]
            , test "another member gets no control; a deployer's thread with no starter's agent reads as it always did" <|
                \_ ->
                    Expect.all
                        [ \_ -> opened "member" "kim" (thread Nothing (Just bo)) [] |> head |> Query.findAll [ id "av-move" ] |> Query.count (Expect.equal 0)
                        , \_ -> opened "member" "kim" (thread Nothing (Just bo)) [] |> head |> Query.findAll [ id "av-head-agent" ] |> Query.count (Expect.equal 0)
                        , \_ -> opened "owner" "sam" (thread Nothing Nothing) [] |> head |> Query.findAll [ id "av-move" ] |> Query.count (Expect.equal 0)
                        , \_ -> opened "owner" "sam" (thread Nothing Nothing) [] |> head |> Query.findAll [ id "av-head-agent" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "a thread event (which names no starter's agent) keeps the mover's control" <|
                \_ ->
                    let
                        m =
                            opened "member" "bo" (thread Nothing (Just bo)) []

                        event =
                            E.object
                                [ ( "type", E.string "thread" )
                                , ( "payload"
                                  , E.object
                                        [ ( "id", E.int 7 )
                                        , ( "title", E.string "Louder" )
                                        , ( "last_message_ms", E.int 0 )
                                        , ( "last_message_id", E.int 3 )
                                        , ( "agent", E.object [ ( "id", E.int 3 ), ( "name", E.string "Bo's agent" ), ( "online", E.bool False ) ] )
                                        ]
                                  )
                                ]

                        after =
                            Page.update (Incoming event) m |> (\( x, _, _ ) -> x)
                    in
                    after
                        |> head
                        |> Query.find [ id "av-move" ]
                        |> Query.has [ attribute (Html.Attributes.attribute "data-tip" "Move to the deployer") ]
            , test "a move is a quiet line in the thread" <|
                \_ ->
                    let
                        m =
                            { id = 9, threadId = 7, kind = "move", author = Person { id = "sam", name = "Sam", role = Just "owner" }, body = "Moved to the main agent by Sam", replies = [], card = Nothing, images = [], at = 9000, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }
                    in
                    Page.rows Time.utc 100000 "bo" [ m ]
                        |> List.filterMap
                            (\r ->
                                case r of
                                    Quiet q ->
                                        Just q.body

                                    _ ->
                                        Nothing
                            )
                        |> Expect.equal [ "Moved to the main agent by Sam" ]
            ]
        , describe "the panel"
            [ test "an owner without an agent is offered to add one, after a confirm" <|
                \_ ->
                    let
                        p =
                            panel """{"id":"sam","role":"owner","agent":null,"route":"auto","request":null}"""

                        confirmed =
                            Page.update (mine (AgentPanel.Ask AgentPanel.ConfirmAdd)) p |> (\( m, _, _ ) -> m)
                    in
                    Expect.all
                        [ \_ -> view p |> Query.find [ id "av-agent-add" ] |> Query.has [ text "Add my agent" ]
                        , \_ -> view confirmed |> Query.find [ id "av-agent-confirm" ] |> Query.has [ text "Yes" ]
                        , \_ -> view p |> Query.find [ id "av-agent-main" ] |> Query.has [ text "The deployer: Online" ]
                        ]
                        ()
            , test "a member asks; once approved, reveals" <|
                \_ ->
                    Expect.all
                        [ \_ -> panel """{"id":"bo","role":"member","agent":null,"route":"auto","request":null}""" |> view |> Query.find [ id "av-agent-ask" ] |> Query.has [ text "Add my agent" ]
                        , \_ -> panel """{"id":"bo","role":"member","agent":null,"route":"auto","request":{"id":1,"state":"pending","user":null,"at_ms":1,"decided_by":null}}""" |> view |> Query.find [ id "av-agent-asked" ] |> Query.has [ text "Asked: waiting for an owner." ]
                        , \_ -> panel """{"id":"bo","role":"member","agent":null,"route":"auto","request":{"id":1,"state":"approved","user":null,"at_ms":1,"decided_by":{"id":"sam","name":"Sam"}}}""" |> view |> Query.find [ id "av-agent-reveal" ] |> Query.has [ text "Show my key" ]
                        ]
                        ()
            , test "an owner sees an approval not yet shown, with Cancel" <|
                \_ ->
                    let
                        json =
                            """{"ok":true,"me":{"id":"sam","role":"owner","agent":null,"route":"auto","request":null},"deployer":{"name":"Agent","online":true,"last_seen_ms":1},"requests":[{"id":4,"state":"approved","user":{"id":"bo","name":"Bo"},"at_ms":1,"decided_by":{"id":"sam","name":"Sam"}}],"agents":[]}"""

                        ( model, _ ) =
                            Page.init Config.defaults Route.MyAgent

                        p =
                            case Api.parseBody AgentPanel.panelDecoder json of
                                Ok panelData ->
                                    Page.update (mine (AgentPanel.Got (Ok panelData))) model |> (\( m, _, _ ) -> m)

                                Err _ ->
                                    model
                    in
                    Expect.all
                        [ \q -> q |> Query.find [ id "av-req-cancel-4" ] |> Query.has [ text "Cancel" ]
                        , \q -> q |> Query.findAll [ id "av-req-approve-4" ] |> Query.count (Expect.equal 0)
                        ]
                        (view p)
            , test "with an agent: its name, offline or online, its threads, the three choices" <|
                \_ ->
                    let
                        v =
                            panel """{"id":"bo","role":"member","agent":{"id":3,"name":"Bo's agent","online":false,"last_seen_ms":null,"threads":2},"route":"mine","request":null}""" |> view
                    in
                    Expect.all
                        [ \q -> q |> Query.find [ id "av-agent-name" ] |> Query.has [ text "Bo's agent" ]
                        , \q -> q |> Query.find [ id "av-agent-online" ] |> Query.has [ text "Offline · never seen · owns 2 threads" ]
                        , \q -> q |> Query.find [ id "av-route-mine" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-pressed" "true") ]
                        , \q -> q |> Query.find [ id "av-route-auto" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-pressed" "false") ]
                        ]
                        v
            , test "every key shown is dropped from the model the moment the reader navigates, even to the settings again" <|
                \_ ->
                    let
                        defaults =
                            Config.defaults

                        ( start, _ ) =
                            Page.init { defaults | reader = { name = "sam", role = Config.ownerRole } } Route.Settings

                        ready =
                            case Api.parseBody AgentPanel.panelDecoder (panelJson """{"id":"sam","role":"owner","agent":null,"route":"auto","request":null}""") of
                                Ok p ->
                                    Page.update (mine (AgentPanel.Got (Ok p))) start |> (\( m, _, _ ) -> m)

                                Err _ ->
                                    start

                        shown =
                            ready
                                |> Page.update (mine (AgentPanel.Minted (Ok { name = "Sam's agent", token = "wsa_builder" })))
                                |> (\( m, _, _ ) -> m)
                                |> Page.update (SettingsMsg (Settings.DeployerMsg (DeployerKey.Got (Ok { key = "wsa_deployer", revoked = False }))))
                                |> (\( m, _, _ ) -> m)

                        again =
                            Page.open Route.Settings shown |> Tuple.first

                        toAgent =
                            Page.open Route.MyAgent shown |> Tuple.first
                    in
                    Expect.all
                        [ \_ -> view shown |> Query.findAll [ id "av-agent-token" ] |> Query.count (Expect.equal 1)
                        , \_ -> view shown |> Query.findAll [ id "av-connect-token" ] |> Query.count (Expect.equal 1)
                        , \_ -> view again |> Query.findAll [ id "av-agent-token" ] |> Query.count (Expect.equal 0)
                        , \_ -> view again |> Query.findAll [ id "av-connect-token" ] |> Query.count (Expect.equal 0)
                        , \_ -> view toAgent |> Query.findAll [ id "av-agent-token" ] |> Query.count (Expect.equal 0)
                        , \_ -> view toAgent |> Query.findAll [ id "av-connect-token" ] |> Query.count (Expect.equal 0)
                        , \_ -> Debug.toString again |> String.contains "wsa_" |> Expect.equal False
                        ]
                        ()
            , test "the key is shown once, said so, and gone when the reader leaves the view" <|
                \_ ->
                    let
                        p =
                            panel """{"id":"sam","role":"owner","agent":null,"route":"auto","request":null}"""

                        shown =
                            Page.update (mine (AgentPanel.Minted (Ok { name = "Sam's agent", token = "wsa_secret" }))) p |> (\( m, _, _ ) -> m)

                        away =
                            Page.open Route.Inbox shown |> Tuple.first

                        back =
                            Page.open Route.MyAgent away |> Tuple.first
                    in
                    Expect.all
                        [ \_ -> view shown |> Query.find [ id "av-agent-token" ] |> Query.has [ attribute (Html.Attributes.value "wsa_secret") ]
                        , \_ -> view shown |> Query.find [ id "av-agent-reveal-box" ] |> Query.find [ class "av-agent-warn" ] |> Query.has [ text "The key for Sam's agent, shown once. Copy it now: leaving this page loses it, and it is never shown again." ]
                        , \_ -> view back |> Query.findAll [ id "av-agent-token" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            ]
        ]
