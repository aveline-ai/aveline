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
        , test "titles end with Aveline" <|
            \_ -> List.map Route.title [ NewWorkspace, Login "x", NotFound ] |> Expect.equal [ "New workspace · Aveline", "Log in · Aveline", "Not found · Aveline" ]
        ]
