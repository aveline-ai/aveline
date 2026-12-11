module RouteTest exposing (suite)

import Expect
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


route : String -> Route
route path =
    case Url.fromString ("http://localhost" ++ path) of
        Just url ->
            Route.fromUrl url

        Nothing ->
            NotFound


suite : Test
suite =
    describe "Route: every address the server answers"
        [ test "home" <| \_ -> route "/" |> Expect.equal Home
        , test "a new workspace" <| \_ -> route "/new" |> Expect.equal NewWorkspace
        , test "a workspace" <| \_ -> route "/w/acme" |> Expect.equal (Workspace "acme")
        , test "anything under a workspace is its page" <| \_ -> route "/w/acme/t/12" |> Expect.equal (Workspace "acme")
        , test "the mailed link's page" <| \_ -> route "/login/abc_123" |> Expect.equal (Login "abc_123")
        , test "a bare /login is unknown" <| \_ -> route "/login" |> Expect.equal NotFound
        , test "a bare /w is unknown" <| \_ -> route "/w" |> Expect.equal NotFound
        , test "anything else is unknown" <| \_ -> route "/somewhere/else" |> Expect.equal NotFound
        , test "titles end with Aveline" <|
            \_ -> List.map Route.title [ NewWorkspace, Login "x", NotFound ] |> Expect.equal [ "New workspace · Aveline", "Log in · Aveline", "Not found · Aveline" ]
        ]
