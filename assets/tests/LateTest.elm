module LateTest exposing (suite)

{-| An answer that comes after the reader went on to another workspace
(docs/client.md, "From one workspace to another"): whatever the section
asked for, the next page is as it was; a write that failed there is said.
-}

import Expect
import Test exposing (Test, describe, test)
import Workspace.AgentPanel as AgentPanel
import Workspace.Bell as Bell
import Workspace.Config as Config exposing (Config)
import Workspace.DeployerKey as DeployerKey
import Workspace.DocsPane as Docs
import Workspace.Http as Api
import Workspace.Invites as Invites
import Workspace.Logo as Logo
import Workspace.Page as Page exposing (Msg(..), Out(..))
import Workspace.QueriesPane as Q
import Workspace.Route as Route exposing (DocsAt(..), Route)
import Workspace.Settings as Settings
import Workspace.Skills as Skills
import Workspace.Team as Team
import Workspace.Views as V


at : Int -> String -> Config
at visit slug =
    let
        d =
            Config.defaults
    in
    { d | visit = visit, slug = slug }


before : Config
before =
    at 1 "acorn"


now : Config
now =
    at 2 "birch"


gone : Result Api.Error a
gone =
    Err Api.NetworkError


{-| What each section asks for as it opens: where, and its answer.
-}
reads : List ( String, Route, Msg )
reads =
    [ ( "Chat: the threads", Route.Inbox, GotListing 0 (Ok { role = "owner", me = "u", shortcuts = [], records = [], threads = [], more = Just "1", people = [] }) )
    , ( "Chat: the threads, failed", Route.Inbox, GotListing 0 gone )
    , ( "Chat: the # picker's docs", Route.Inbox, GotRefLinks (Ok [ ( "doc", "a", "A" ) ]) )
    , ( "Releases", Route.Releases, GotReleases (Ok { live = { version = Just "1", sha = Nothing, shippedAt = Nothing, buildSha = Nothing, matches = True, unrecorded = False }, releases = [], more = Nothing }) )
    , ( "Docs: the list", Route.Docs DocList, DocsMsg (Docs.GotList 0 False (Ok { docs = [], more = Nothing, answers = [], pins = Nothing, tally = Nothing, view = Nothing })) )
    , ( "Docs: a doc", Route.Docs (DocPage "a"), DocsMsg (Docs.GotDoc ( "a", Nothing ) gone) )
    , ( "Docs: the tags", Route.Docs DocList, DocsMsg (Docs.GotTags (Ok [])) )
    , ( "Docs: the views", Route.Docs DocList, DocsMsg (Docs.ViewsMsg (V.GotViews (Ok { views = [], total = Just 3, pins = { at = 0, found = [] } }))) )
    , ( "Queries", Route.Docs QueryList, DocsMsg (Docs.QueriesMsg (Q.GotList (Ok { items = [], off = Nothing, warnings = [] }))) )
    , ( "Team", Route.Team, TeamMsg (Team.GotMembers (Ok [])) )
    , ( "Skills", Route.Skills, SkillsMsg (Skills.GotList (Ok { skills = [], lastSync = Nothing, pending = Nothing })) )
    , ( "Settings: the deployer's key", Route.Settings, SettingsMsg (Settings.DeployerMsg (DeployerKey.Got (Ok { key = "k", revoked = False }))) )
    , ( "Settings: the keys revoked", Route.Settings, SettingsMsg (Settings.GotRevoked (Ok 2)) )
    ]


open : Config -> Route -> Page.Model
open config route =
    Page.init config route |> Tuple.first


received : Config -> Msg -> Page.Model -> Page.Model
received config msg model =
    Page.receive (Config.from config) msg model |> (\( next, _, _ ) -> next)


suite : Test
suite =
    describe "An answer to the workspace before this one"
        [ describe "read: this page's own is taken, the other's is dropped" <|
            List.map
                (\( name, route, msg ) ->
                    test name <|
                        \_ ->
                            Expect.all
                                [ \page -> received now msg page |> Expect.notEqual page
                                , \page -> received before msg page |> (\next -> { next | said = Nothing }) |> Expect.equal page
                                ]
                                (open now route)
                )
                reads
        , test "the same workspace left and come back to is another page" <|
            \_ ->
                let
                    page =
                        open (at 3 "acorn") (Route.Docs DocList)
                in
                page |> received before (DocsMsg (Docs.GotTags (Ok []))) |> Expect.equal page
        , test "a new token leaves a page the one it was" <|
            \_ -> Page.withConfig (at 9 "birch") (open now Route.Inbox) |> .config |> .visit |> Expect.equal 2
        , describe "a write that failed there is said here, once, and nothing else of it is taken" <|
            List.map
                (\( name, msg, said ) ->
                    test name <|
                        \_ ->
                            let
                                page =
                                    open now (Route.Docs DocList)
                            in
                            Page.receive (Config.from before) msg page
                                |> (\( next, _, out ) -> ( next.said, { next | said = Nothing } == page, out == NoOut ))
                                |> Expect.equal ( Just ("In acorn, " ++ said ++ ". Lost the connection. Try again."), True, True )
                )
                [ ( "a message", Sent "r1" gone, "a message was not sent" )
                , ( "a thread's pin", PinSaid True gone, "a pin was not put on" )
                , ( "a doc", DocsMsg (Docs.Saved "a" gone), "a doc was not saved" )
                , ( "a doc's pin", DocsMsg (Docs.PinSaid Docs.ADoc "a" False gone), "a pin was not taken off" )
                , ( "a card on a board", DocsMsg (Docs.ViewsMsg (V.Moved "a" gone)), "a card was not moved" )
                , ( "a view", DocsMsg (Docs.ViewsMsg (V.Saved 1 gone)), "a view was not saved" )
                , ( "a query", DocsMsg (Docs.QueriesMsg (Q.Saved "a" gone)), "a query was not saved" )
                , ( "a member", TeamMsg (Team.Done gone), "a member was not changed" )
                , ( "a sync", SkillsMsg (Skills.Asked gone), "the sync was not asked for" )
                , ( "a key", SettingsMsg (Settings.DeployerMsg (DeployerKey.Got gone)), "a new deployer's key was not made" )
                ]
        , describe "a key or a link made there and never shown is said, not itself" <|
            List.map
                (\( what, msg ) ->
                    test what <|
                        \_ ->
                            received before (SettingsMsg msg) (open now Route.Inbox)
                                |> .said
                                |> Expect.equal (Just ("In acorn, " ++ what ++ " was made but not shown: make another."))
                )
                [ ( "a new deployer's key", Settings.DeployerMsg (DeployerKey.Got (Ok { key = "secret", revoked = True })) )
                , ( "a new key for your agent", Settings.MineMsg (AgentPanel.Minted (Ok { name = "Bo's", token = "secret" })) )
                , ( "a new invite link", Settings.InvitesMsg (Invites.Created (Ok { invite = Nothing, link = "secret" })) )
                ]
        , test "what the list of workspaces is to know of it: left, or a new logo" <|
            \_ ->
                [ TeamMsg (Team.LeftIt (Ok ())), TeamMsg (Team.LeftIt gone), SettingsMsg (Settings.LogoMsg (Logo.Changed (Ok { logo = Just 3, change = Nothing }))), TeamMsg (Team.Done (Ok ())) ]
                    |> List.map Page.behind
                    |> Expect.equal [ Gone, NoOut, LogoChanged (Just 3), NoOut ]
        , test "one that was done there says nothing, and takes nobody out of here" <|
            \_ ->
                let
                    page =
                        open now Route.Team
                in
                Page.receive (Config.from before) (TeamMsg (Team.LeftIt (Ok ()))) page
                    |> (\( next, _, out ) -> ( next == page, out == NoOut ))
                    |> Expect.equal ( True, True )
        , test "the bell's" <|
            \_ ->
                let
                    bell =
                        Bell.init now 0 |> Tuple.first

                    count =
                        Bell.GotCount 1 (Ok { unread = 4, items = [], more = False, unreadable = [] })
                in
                Expect.equal ( 4, 0 )
                    ( Bell.receive (Config.from now) count bell |> Tuple.first |> Bell.unread
                    , Bell.receive (Config.from before) count bell |> Tuple.first |> Bell.unread
                    )
        ]
