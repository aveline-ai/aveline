module RouteTest exposing (suite)

import Expect
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url
import Workspace.Route as W
import Workspace.Sections as Sections


route : String -> Route
route =
    routeWith Sections.shipped


routeWith : List Sections.Section -> String -> Route
routeWith sections path =
    case Url.fromString ("http://localhost" ++ path) of
        Just url ->
            Route.fromUrlWith sections url

        Nothing ->
            NotFound


suite : Test
suite =
    describe "Route: every address the server answers"
        [ test "home" <| \_ -> route "/" |> Expect.equal Home
        , test "a new workspace" <| \_ -> route "/new" |> Expect.equal NewWorkspace
        , test "a workspace: its Inbox" <| \_ -> route "/w/acme" |> Expect.equal (Workspace "acme" W.Inbox)
        , test "a thread" <| \_ -> route "/w/acme/t/12" |> Expect.equal (Workspace "acme" (W.Thread 12))
        , test "the releases, and one picked" <|
            \_ ->
                [ route "/w/acme/releases", route "/w/acme/releases?v=v12" ]
                    |> Expect.equal [ Workspace "acme" W.Releases, Workspace "acme" (W.Release "v12") ]
        , test "an address under a workspace that names nothing is unknown" <|
            \_ -> [ route "/w/acme/nope", route "/w/acme/t/x", route "/w/acme/skills/a/b", route "/w/acme/knowledge" ] |> Expect.equal [ NotFound, NotFound, NotFound, NotFound ]
        , test "the skills, and one picked; a name that is no skill's name is unknown" <|
            \_ ->
                [ route "/w/acme/skills", route "/w/acme/skills/db-migrations", route "/w/acme/skills/Not_A_Name", route "/w/acme/skills/-x" ]
                    |> Expect.equal [ Workspace "acme" W.Skills, Workspace "acme" (W.Skill "db-migrations"), NotFound, NotFound ]
        , test "not shown, Skills has no address" <|
            \_ -> [ routeWith [ Sections.Chat ] "/w/acme/skills", routeWith [ Sections.Chat ] "/w/acme/skills/x" ] |> Expect.equal [ NotFound, NotFound ]
        , test "the settings have their address, whatever is shipped" <| \_ -> [ route "/w/acme/settings", route "/w/acme/connect" ] |> Expect.equal [ Workspace "acme" W.Settings, NotFound ]
        , test "this build shows Docs, Queries, Team and My agent's address (the settings)" <|
            \_ ->
                [ route "/w/acme/docs", route "/w/acme/docs/queries", route "/w/acme/agent", route "/w/acme/team", route "/w/acme/team/0b6c-9f" ]
                    |> Expect.equal [ Workspace "acme" (W.Docs W.DocList), Workspace "acme" (W.Docs W.QueryList), Workspace "acme" W.MyAgent, Workspace "acme" W.Team, Workspace "acme" (W.TeamMember "0b6c-9f") ]
        , test "an invite link is its own page" <|
            \_ -> route "/invite/inv_abc" |> Expect.equal (Invite "inv_abc")
        , test "shown, they are the page's; Queries only with Docs" <|
            \_ ->
                [ routeWith Sections.all "/w/acme/docs"
                , routeWith Sections.all "/w/acme/docs/queries"
                , routeWith Sections.all "/w/acme/agent"
                , routeWith [ Sections.Chat, Sections.Docs ] "/w/acme/docs/queries"
                , routeWith [ Sections.Chat, Sections.Queries ] "/w/acme/docs/queries"
                ]
                    |> Expect.equal
                        [ Workspace "acme" (W.Docs W.DocList)
                        , Workspace "acme" (W.Docs W.QueryList)
                        , Workspace "acme" W.MyAgent
                        , NotFound
                        , NotFound
                        ]
        , test "the mailed link's page" <| \_ -> route "/login/abc_123" |> Expect.equal (Login "abc_123")
        , test "a bare /login is unknown" <| \_ -> route "/login" |> Expect.equal NotFound
        , test "a bare /w is unknown" <| \_ -> route "/w" |> Expect.equal NotFound
        , test "anything else is unknown" <| \_ -> route "/somewhere/else" |> Expect.equal NotFound
        , describe "the tab's title"
            [ test "inside a workspace: its name, then the section, for every address" <|
                \_ ->
                    let
                        rows =
                            [ ( W.Inbox, "Oskol · Chat" )
                            , ( W.Thread 12, "Oskol · Chat" )
                            , ( W.Releases, "Oskol · Releases" )
                            , ( W.Release "v12", "Oskol · Releases" )
                            , ( W.Docs W.DocList, "Oskol · Docs" )
                            , ( W.Docs W.DocTags, "Oskol · Docs" )
                            , ( W.Docs W.DocNew, "Oskol · Docs" )
                            , ( W.Docs (W.DocPage "runbook"), "Oskol · Docs" )
                            , ( W.Docs (W.DocVersion "runbook" 3), "Oskol · Docs" )
                            , ( W.Docs (W.DocHistory "runbook"), "Oskol · Docs" )
                            , ( W.Docs (W.DocEdit "runbook"), "Oskol · Docs" )
                            , ( W.Docs (W.DocView "open" Nothing), "Oskol · Docs" )
                            , ( W.Docs W.ViewNew, "Oskol · Docs" )
                            , ( W.Docs (W.ViewEdit "open"), "Oskol · Docs" )
                            , ( W.Docs W.QueryList, "Oskol · Queries" )
                            , ( W.Docs W.QueryNew, "Oskol · Queries" )
                            , ( W.Docs (W.QueryPage "signups"), "Oskol · Queries" )
                            , ( W.Docs (W.QueryEdit "signups"), "Oskol · Queries" )
                            , ( W.Docs (W.QueryHistory "signups"), "Oskol · Queries" )
                            , ( W.Team, "Oskol · Team" )
                            , ( W.TeamMember "0b6c-9f", "Oskol · Team" )
                            , ( W.Skills, "Oskol · Skills" )
                            , ( W.Skill "db-migrations", "Oskol · Skills" )
                            , ( W.Settings, "Oskol · Settings" )
                            , ( W.MyAgent, "Oskol · Settings" )
                            ]
                    in
                    rows
                        |> List.map (\( at, _ ) -> Route.title (Just "Oskol") (Workspace "oskol" at))
                        |> Expect.equal (List.map Tuple.second rows)
            , test "every section's own address says its label" <|
                \_ ->
                    Sections.entries
                        |> List.map (\e -> Route.title (Just "Oskol") (Workspace "oskol" e.route))
                        |> Expect.equal [ "Oskol · Chat", "Oskol · Releases", "Oskol · Docs", "Oskol · Queries", "Oskol · Team", "Oskol · Skills", "Oskol · Search" ]
            , test "it reads only the name and the section: a thread opened, a message landed and a thread renamed change neither" <|
                \_ ->
                    [ W.Inbox, W.Thread 1, W.Thread 2 ]
                        |> List.map (\at -> Route.title (Just "Oskol") (Workspace "oskol" at))
                        |> Expect.equal (List.repeat 3 "Oskol · Chat")
            , test "the name's first letter is in upper case, the rest as written (the rows of title_test.exs)" <|
                \_ ->
                    let
                        rows =
                            [ ( "oskol", "Oskol" )
                            , ( "aveline", "Aveline" )
                            , ( "iOS club", "IOS club" )
                            , ( "Oskol", "Oskol" )
                            , ( "OSKOL", "OSKOL" )
                            , ( "o", "O" )
                            , ( "", "" )
                            , ( "9 lives", "9 lives" )
                            , ( "🚀 rockets", "🚀 rockets" )
                            , ( "-dash", "-dash" )
                            , ( " space", " space" )
                            , ( "(paren)", "(paren)" )
                            , ( "élan", "Élan" )
                            , ( "élan", "Élan" )
                            , ( "ñu", "Ñu" )
                            , ( "жук", "Жук" )
                            , ( "ωmega", "Ωmega" )
                            , ( "ǆ", "Ǆ" )
                            , ( "ıstanbul", "Istanbul" )
                            , ( "𐐨x", "𐐀x" )
                            , ( "ßeta", "ßeta" )
                            , ( "ŉ", "ŉ" )
                            , ( "ﬁsh", "ﬁsh" )
                            , ( "日本", "日本" )
                            ]
                    in
                    rows
                        |> List.map (\( name, _ ) -> Route.title (Just name) (Workspace "w" W.Inbox))
                        |> Expect.equal (List.map (\( _, said ) -> said ++ " · Chat") rows)
            , test "the name, never the slug, and no product name" <|
                \_ -> Route.title (Just "Oskol Mining") (Workspace "oskol" W.Inbox) |> Expect.equal "Oskol Mining · Chat"
            , test "while the name is not known: Aveline" <|
                \_ ->
                    [ W.Inbox, W.Thread 1, W.Releases, W.Docs W.DocList, W.Docs W.QueryList, W.Team, W.Skills, W.Settings, W.MyAgent ]
                        |> List.map (\at -> Route.title Nothing (Workspace "oskol" at))
                        |> List.filter ((/=) "Aveline")
                        |> Expect.equal []
            , test "a very long name is not cut (the browser does that)" <|
                \_ ->
                    Route.title (Just (String.repeat 200 "N")) (Workspace "n" W.Releases)
                        |> Expect.equal (String.repeat 200 "N" ++ " · Releases")
            , test "a name is said as it is written" <|
                \_ -> Route.title (Just "A · B <b>") (Workspace "ab" W.Team) |> Expect.equal "A · B <b> · Team"
            , test "outside a workspace the titles are as they were, whatever name is given" <|
                \_ ->
                    [ Nothing, Just "Oskol" ]
                        |> List.map (\name -> List.map (Route.title name) [ Home, NewWorkspace, Login "x", Invite "inv_abc", NotFound ])
                        |> Expect.equal (List.repeat 2 [ "Aveline", "New workspace · Aveline", "Log in · Aveline", "Join · Aveline", "Not found · Aveline" ])
            ]
        ]
