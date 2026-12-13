module ConnectionsTest exposing (suite)

{-| A saved connection's password goes only to the address it was entered
for (docs/queries.md, "Connections"): the edit form asks for it again when
the URL dials elsewhere, as someone else, or with a weaker sslmode, and
not otherwise. The server decides; the form says so before the press.
-}

import Expect
import Test exposing (Test, describe, test)
import Workspace.Connections exposing (needsPassword)


url : String
url =
    "postgres://reader:<password>@db.example.com:5432/app?sslmode=require"


suite : Test
suite =
    describe "Workspace.Connections.needsPassword"
        [ test "the same URL does not" <|
            \_ -> needsPassword url url |> Expect.equal False
        , test "a stronger sslmode does not" <|
            \_ -> needsPassword url (String.replace "require" "verify-full" url) |> Expect.equal False
        , test "another host, port, database or user does" <|
            \_ ->
                [ String.replace "db.example.com" "evil.example.net" url
                , String.replace "5432" "6543" url
                , String.replace "/app" "/other" url
                , String.replace "reader" "admin" url
                ]
                    |> List.map (needsPassword url)
                    |> Expect.equal [ True, True, True, True ]
        , test "a weaker sslmode does" <|
            \_ ->
                [ String.replace "require" "disable" url
                , String.replace "?sslmode=require" "" url
                ]
                    |> List.map2 needsPassword [ url, String.replace "require" "verify-full" url ]
                    |> Expect.equal [ True, True ]
        ]
