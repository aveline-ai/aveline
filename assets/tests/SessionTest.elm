module SessionTest exposing (suite)

import Expect
import Json.Decode as D
import Scheme
import Session exposing (Role(..))
import Test exposing (Test, describe, test)


flags : String
flags =
    """{"csrf":"t","scheme":"dark","me":{"signed_in":true,"username":"arie","workspaces":[{"id":"1","slug":"acme","name":"Acme","role":"owner"}]}}"""


suite : Test
suite =
    describe "Session: who is reading, from the shell"
        [ test "reads the shell's me" <|
            \_ ->
                case D.decodeString Session.decoder flags of
                    Ok session ->
                        Expect.all
                            [ \s -> Session.username s |> Expect.equal (Just "arie")
                            , \s -> Session.isAccount s |> Expect.equal True
                            , \s -> Session.workspaces s |> List.map .role |> Expect.equal [ Owner ]
                            , \s -> s.scheme |> Expect.equal Scheme.Dark
                            ]
                            session

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "no me yet: neither a stranger nor an account" <|
            \_ ->
                case D.decodeString Session.decoder """{"csrf":"t","scheme":"light","me":null}""" of
                    Ok session ->
                        ( Session.isAccount session, Session.isGuest session ) |> Expect.equal ( False, False )

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "an unknown role is refused, not guessed" <|
            \_ ->
                D.decodeString Session.placeDecoder """{"id":"1","slug":"a","name":"A","role":"admin"}"""
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        , test "a new workspace joins the list in name order" <|
            \_ ->
                case D.decodeString Session.decoder flags of
                    Ok session ->
                        session
                            |> Session.addPlace { id = "2", slug = "zed", name = "Zed", role = Member }
                            |> Session.addPlace { id = "3", slug = "beta", name = "beta", role = Owner }
                            |> Session.workspaces
                            |> List.map .slug
                            |> Expect.equal [ "acme", "beta", "zed" ]

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "the scheme round-trips" <|
            \_ ->
                List.map (Scheme.toString >> Scheme.fromString) [ Scheme.Light, Scheme.Dark, Scheme.Device ]
                    |> Expect.equal [ Just Scheme.Light, Just Scheme.Dark, Just Scheme.Device ]
        ]
