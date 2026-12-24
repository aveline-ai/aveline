module AgentsTest exposing (suite)

{-| Several agents on the page: each agent's messages carry its name (a
builder's name before its AGENT chip; the deployer's chip alone, as
before), two agents never share a group, a thread a builder owns says who
is listening in the head's one line, and a handover is a quiet block of
its own with the builder's name, the ref and the words. The decoders read
the server's new fields, and an older server's answer as the deployer's.
-}

import Expect
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (class, id, text)
import Time
import Workspace.Api as W exposing (Author(..), Message)
import Workspace.Config as Config
import Workspace.Page as Page exposing (Msg(..), Row(..))
import Workspace.Route as Route


bo : W.AgentRef
bo =
    { id = Just 3, name = "Bo's agent" }


thread : Maybe W.ThreadAgent -> W.Thread
thread agent =
    { id = 7, title = "Bigger levels", lastMessageMs = 0, lastMessageId = 3, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = agent, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


message : Int -> Author -> String -> Message
message n author body =
    { id = n, threadId = 7, kind = "text", author = author, body = body, replies = [], card = Nothing, images = [], at = 1000 * n, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


handover : Message
handover =
    let
        m =
            message 5 (Agent bo) "Ready for review: the sheet is bigger."
    in
    { m | kind = "handover", handoverRef = Just "pr-12@0123456789abcdef0123456789abcdef01234567" }


opened : Maybe W.ThreadAgent -> List Message -> Page.Model
opened agent messages =
    let
        ( model, _ ) =
            Page.init Config.defaults (Route.Thread 7)

        ( landed, _, _ ) =
            Page.update
                (GotThread 0
                    (Ok
                        { role = "owner"
                        , me = "sam"
                        , thread = thread agent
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


view : Page.Model -> Query.Single Msg
view model =
    Page.view model |> Query.fromHtml


decodedAuthor : E.Value -> Result D.Error Author
decodedAuthor json =
    D.decodeValue W.messageDecoder
        (E.object
            [ ( "id", E.int 1 )
            , ( "thread_id", E.int 7 )
            , ( "kind", E.string "text" )
            , ( "author", json )
            , ( "body", E.string "x" )
            , ( "at_ms", E.int 1000 )
            ]
        )
        |> Result.map .author


suite : Test
suite =
    describe "Agents"
        [ describe "the wire"
            [ test "a builder's message names it; the deployer's, and an older server's, are the deployer" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            decodedAuthor (E.object [ ( "kind", E.string "agent" ), ( "name", E.string "Bo's agent" ), ( "agent_id", E.int 3 ) ])
                                |> Expect.equal (Ok (Agent bo))
                        , \_ ->
                            decodedAuthor (E.object [ ( "kind", E.string "agent" ), ( "name", E.string "Agent" ), ( "agent_id", E.null ) ])
                                |> Expect.equal (Ok (Agent W.deployer))
                        , \_ ->
                            decodedAuthor (E.object [ ( "kind", E.string "agent" ) ])
                                |> Expect.equal (Ok (Agent W.deployer))
                        ]
                        ()
            , test "a thread says which builder owns it, and nothing for the deployer's" <|
                \_ ->
                    let
                        decode agent =
                            D.decodeValue W.threadDecoder
                                (E.object
                                    ([ ( "id", E.int 7 ), ( "title", E.string "T" ), ( "last_message_ms", E.int 0 ), ( "last_message_id", E.int 0 ) ]
                                        ++ agent
                                    )
                                )
                                |> Result.map .agent
                    in
                    Expect.all
                        [ \_ ->
                            decode [ ( "agent", E.object [ ( "id", E.int 3 ), ( "name", E.string "Bo's agent" ) ] ) ]
                                |> Expect.equal (Ok (Just { id = 3, name = "Bo's agent", online = False }))
                        , \_ -> decode [ ( "agent", E.null ) ] |> Expect.equal (Ok Nothing)
                        , \_ -> decode [] |> Expect.equal (Ok Nothing)
                        ]
                        ()
            , test "a handover's ref is read" <|
                \_ ->
                    D.decodeValue W.messageDecoder
                        (E.object
                            [ ( "id", E.int 5 )
                            , ( "thread_id", E.int 7 )
                            , ( "kind", E.string "handover" )
                            , ( "author", E.object [ ( "kind", E.string "agent" ), ( "name", E.string "Bo's agent" ), ( "agent_id", E.int 3 ) ] )
                            , ( "body", E.string "Ready" )
                            , ( "at_ms", E.int 1000 )
                            , ( "handover_ref", E.string "pr-12@abc" )
                            ]
                        )
                        |> Result.map .handoverRef
                        |> Expect.equal (Ok (Just "pr-12@abc"))
            ]
        , describe "the head"
            [ test "a builder's thread says who is listening, in the line under the title" <|
                \_ ->
                    let
                        head =
                            opened (Just { id = 3, name = "Bo's agent", online = False }) [] |> view |> Query.find [ class "av-head-status" ]
                    in
                    Expect.all
                        [ \q -> q |> Query.has [ class "has-agent" ]
                        , \q -> q |> Query.find [ id "av-head-agent" ] |> Query.has [ text "Listening: Bo's agent" ]
                        ]
                        head
            , test "the status says which agent set it in a builder's thread, and nothing more in the deployer's" <|
                \_ ->
                    let
                        withStatus agent setBy =
                            let
                                m =
                                    opened agent []
                            in
                            Page.update
                                (GotThread 0
                                    (Ok
                                        { role = "owner"
                                        , me = "sam"
                                        , thread = thread agent |> (\t -> { t | status = Just { state = "building", text = "the sheet", expiresAt = 9999999999999, agent = setBy } })
                                        , shortcuts = []
                                        , messages = []
                                        , more = False
                                        , people = []
                                        , reactionKinds = []
                                        , docEvents = []
                                        , searchEvents = []
                                        , record = Nothing
                                        }
                                    )
                                )
                                m
                                |> (\( next, _, _ ) -> next)
                                |> view
                                |> Query.find [ class "av-head-status" ]
                                |> Query.find [ class "av-status-words" ]

                        bosThread =
                            Just { id = 3, name = "Bo's agent", online = False }
                    in
                    Expect.all
                        [ \_ -> withStatus bosThread bosThread |> Query.has [ text "Bo's agent: Working" ]
                        , \_ -> withStatus bosThread Nothing |> Query.has [ text "The deployer: Working" ]
                        , \_ -> withStatus Nothing Nothing |> Query.hasNot [ text "Agent:" ]
                        ]
                        ()
            , test "the deployer's thread draws the line as it always did" <|
                \_ ->
                    opened Nothing []
                        |> view
                        |> Query.findAll [ id "av-head-agent" ]
                        |> Query.count (Expect.equal 0)
            ]
        , describe "the thread"
            [ test "a builder's name goes before its AGENT chip; the deployer is named too (Aveline: the workspace's name for it)" <|
                \_ ->
                    let
                        page =
                            opened (Just { id = 3, name = "Bo's agent", online = False })
                                [ message 1 (Agent bo) "On it.", message 2 (Agent W.deployer) "Reviewing." ]
                                |> view
                    in
                    Expect.all
                        [ \q -> q |> Query.findAll [ class "av-chip-agent" ] |> Query.count (Expect.equal 2)
                        , \q -> q |> Query.findAll [ class "av-agent-name" ] |> Query.count (Expect.equal 2)
                        , \q -> q |> Query.findAll [ class "av-agent-name" ] |> Query.first |> Query.has [ text "Bo's agent" ]
                        , \q -> q |> Query.findAll [ class "av-agent-name" ] |> Query.index 1 |> Query.has [ text "The deployer" ]
                        ]
                        page
            , test "two agents close together are two groups" <|
                \_ ->
                    Page.rows Time.utc 100000 "sam" [ message 1 (Agent bo) "a", message 2 (Agent W.deployer) "b", message 3 (Agent bo) "c" ]
                        |> List.filterMap
                            (\r ->
                                case r of
                                    Group g ->
                                        Just (List.length g.messages)

                                    _ ->
                                        Nothing
                            )
                        |> Expect.equal [ 1, 1, 1 ]
            , test "a handover is a row of its own: who, the ref, the words" <|
                \_ ->
                    let
                        block =
                            opened (Just { id = 3, name = "Bo's agent", online = False }) [ message 1 (Agent bo) "On it.", handover ]
                                |> view
                                |> Query.find [ id "av-handover-5" ]
                    in
                    Expect.all
                        [ \q -> q |> Query.find [ class "av-handover-head" ] |> Query.has [ text "Bo's agent", text " handed this to the deploying agent" ]
                        , \q -> q |> Query.find [ class "av-handover-ref" ] |> Query.has [ text "pr-12@0123456789abcdef0123456789abcdef01234567" ]
                        , \q -> q |> Query.find [ class "av-handover-body" ] |> Query.has [ text "Ready for review: the sheet is bigger." ]
                        , \q -> q |> Query.findAll [ class "av-chip-agent" ] |> Query.count (Expect.equal 0)
                        ]
                        block
            , test "a handover is no group and no card" <|
                \_ ->
                    Page.rows Time.utc 100000 "sam" [ handover ]
                        |> List.map
                            (\r ->
                                case r of
                                    Handover _ ->
                                        "handover"

                                    _ ->
                                        "other"
                            )
                        |> Expect.equal [ "other", "handover" ]
            ]
        ]
