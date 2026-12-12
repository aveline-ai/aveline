module TraceTest exposing (suite)

{-| Aveline's traceability (decision 12): wherever the page shows who
wrote or answered something, a person and an agent never look alike. A
person's message wears their role (OWNER or MEMBER) and never AGENT; an
agent's wears AGENT and its name (a builder's "<username>'s agent", the
deployer by the workspace's name for it); a card's stamp and a form's
"Answered by" mark the person who answered; a release says who recorded
it. And the sections bar draws only the sections `Workspace.Sections`
lets it.
-}

import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (class, containing, id, text)
import Workspace.Api as W exposing (Author(..), Message)
import Workspace.Config as Config exposing (Config)
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Releases as R
import Workspace.Route as Route
import Workspace.Sections as Sections


thread : W.Thread
thread =
    { id = 7, title = "Bigger levels", lastMessageMs = 0, lastMessageId = 3, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


message : Int -> Author -> String -> Message
message n author body =
    { id = n, threadId = 7, kind = "text", author = author, body = body, replies = [], card = Nothing, images = [], at = 1000 * n, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing }


ann : Author
ann =
    Person { id = "ann", name = "Ann", role = Just "owner" }


card : String -> Message
card state =
    let
        m =
            message 2 (Agent W.deployer) "Ship it?"
    in
    { m | kind = "approval", card = Just { title = "Ship v12", ref = "deploy-v12", state = state, answeredBy = Just "Ann", answeredAt = Just 5000, withdrawnAt = Nothing, deploy = False, liveIn = Nothing } }


opened : Config -> List Message -> Query.Single Msg
opened =
    openedAs "member"


openedAs : String -> Config -> List Message -> Query.Single Msg
openedAs role config messages =
    let
        ( model, _ ) =
            Page.init config (Route.Thread 7)

        ( landed, _, _ ) =
            Page.update
                (GotThread (Ok { role = role, me = "bo", thread = thread, shortcuts = [], messages = messages, more = False, people = [], reactionKinds = [], docEvents = [] }))
                model
    in
    Page.view landed |> Query.fromHtml


releases : Config -> String -> Query.Single Msg
releases config json =
    let
        ( model, _ ) =
            Page.init config (Route.Release "v12")

        page =
            D.decodeString R.pageDecoder json
    in
    case page of
        Ok p ->
            Page.update (GotReleases (Ok p)) model
                |> (\( m, _, _ ) -> m)
                |> Page.view
                |> Query.fromHtml

        Err _ ->
            -- an undecodable answer: the page as it was, and the test fails
            Page.view model |> Query.fromHtml


releaseJson : String -> String
releaseJson by =
    """{"ok":true,"live":{"version":"v12","sha":"abc","shipped_at_ms":1000,"build_sha":null},"releases":[{"id":1,"version":"v12","sha":"abcdef1234567","body":"Bigger levels.","threads":[],"shipped_at_ms":1000,"live":true"""
        ++ by
        ++ "}],\"more\":null}"


suite : Test
suite =
    describe "who did it, said plainly"
        [ test "a person's group head: their name and role, never AGENT" <|
            \_ ->
                opened Config.defaults [ message 1 ann "Make it bigger" ]
                    |> Query.find [ class "av-group-head" ]
                    |> Expect.all
                        [ Query.has [ text "Ann", text "OWNER" ]
                        , Query.hasNot [ class "av-chip-agent" ]
                        ]
        , test "the deployer's group head: the workspace's name for it, and AGENT" <|
            \_ ->
                opened { defaultsNamed | deployerName = "the shipper" } [ message 1 (Agent W.deployer) "On it." ]
                    |> Query.find [ class "av-group-head" ]
                    |> Expect.all
                        [ Query.find [ class "av-agent-name" ] >> Query.has [ text "The shipper" ]
                        , Query.has [ class "av-chip-agent" ]
                        ]
        , test "a builder's group head: its owner's username's agent, and AGENT" <|
            \_ ->
                opened Config.defaults [ message 1 (Agent { id = Just 3, name = "bo's agent" }) "Done." ]
                    |> Query.find [ class "av-group-head" ]
                    |> Query.has [ text "bo's agent", class "av-chip-agent" ]
        , test "an approved card's stamp names the person who approved, marked a person" <|
            \_ ->
                opened Config.defaults [ card "approved" ]
                    |> Query.find [ class "av-stamp" ]
                    |> Query.has [ text "Approved by Ann", class "av-chip-person" ]
        , test "a held card's stamp too" <|
            \_ ->
                opened Config.defaults [ card "declined" ]
                    |> Query.find [ class "av-stamp" ]
                    |> Query.has [ text "Held by Ann", class "av-chip-person" ]
        , test "a pending card has no stamp yet" <|
            \_ ->
                opened Config.defaults [ card "pending" ]
                    |> Query.findAll [ class "av-stamp" ]
                    |> Query.count (Expect.equal 0)
        , test "a release says who recorded it: the deployer, an agent, when the server does not say" <|
            \_ ->
                releases Config.defaults (releaseJson "")
                    |> Query.find [ id "av-rel-by" ]
                    |> Query.has [ text "Recorded by the deployer", class "av-chip-agent" ]
        , test "a release the server says the deployer recorded: its name, AGENT" <|
            \_ ->
                releases Config.defaults (releaseJson ",\"by\":{\"kind\":\"deployer\",\"name\":\"Agent\"}")
                    |> Query.find [ id "av-rel-by" ]
                    |> Query.has [ text "Recorded by the deployer", class "av-chip-agent" ]
        , test "a release recorded by a person says so" <|
            \_ ->
                releases Config.defaults (releaseJson ",\"by\":{\"kind\":\"user\",\"name\":\"Ann\"}")
                    |> Query.find [ id "av-rel-by" ]
                    |> Query.has [ text "Recorded by Ann", class "av-chip-person" ]
        , describe "the sections bar"
            [ test "the chat is called Chat; no word Inbox is drawn" <|
                \_ ->
                    opened Config.defaults []
                        |> Expect.all
                            [ Query.find [ id "av-tab-inbox" ] >> Query.has [ text "Chat" ]
                            , Query.hasNot [ text "Inbox" ]
                            ]
            , test "with this build's sections: Chat and Releases, no Docs, no gear" <|
                \_ ->
                    opened { defaultsNamed | sections = Sections.shipped } []
                        |> Expect.all
                            [ Query.has [ id "av-tab-inbox" ]
                            , Query.has [ id "av-tab-releases" ]
                            , Query.findAll [ id "av-tab-docs" ] >> Query.count (Expect.equal 0)
                            , Query.findAll [ id "av-agent-open" ] >> Query.count (Expect.equal 0)
                            ]
            , test "Connect agent is an owner's gear; a member has none" <|
                \_ ->
                    Expect.all
                        [ \_ -> openedAs "owner" { defaultsNamed | sections = Sections.shipped } [] |> Query.has [ id "av-connect-open" ]
                        , \_ -> openedAs "member" { defaultsNamed | sections = Sections.shipped } [] |> Query.findAll [ id "av-connect-open" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "with every section: Docs and the gear" <|
                \_ ->
                    opened { defaultsNamed | sections = Sections.all } []
                        |> Expect.all
                            [ Query.has [ id "av-tab-docs" ]
                            , Query.has [ id "av-agent-open" ]
                            ]
            , test "nothing of Telegram or the skills is drawn" <|
                \_ ->
                    opened Config.defaults []
                        |> Expect.all
                            [ Query.findAll [ id "av-tab-skills" ] >> Query.count (Expect.equal 0)
                            , Query.hasNot [ containing [ text "Telegram" ] ]
                            ]
            ]
        ]


defaultsNamed : Config
defaultsNamed =
    Config.defaults
