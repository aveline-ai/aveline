module SessionTest exposing (suite)

import Expect
import Json.Decode as D
import Session exposing (Role(..))
import Test exposing (Test, describe, test)


flags : String
flags =
    """{"csrf":"t","me":{"signed_in":true,"username":"arie","workspaces":[{"id":"1","slug":"acme","name":"Acme","role":"owner"}]}}"""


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
                            ]
                            session

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "no me yet: neither a stranger nor an account" <|
            \_ ->
                case D.decodeString Session.decoder """{"csrf":"t","me":null}""" of
                    Ok session ->
                        ( Session.isAccount session, Session.isGuest session ) |> Expect.equal ( False, False )

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "the instance's sign-up mode, from the shell's me; none (or one unknown) is worded as closed" <|
            \_ ->
                [ """{"csrf":"t","me":{"signed_in":false,"username":null,"workspaces":[],"signup":"open"}}"""
                , """{"csrf":"t","me":{"signed_in":false,"username":null,"workspaces":[],"signup":"invite"}}"""
                , """{"csrf":"t","me":{"signed_in":false,"username":null,"workspaces":[],"signup":"closed"}}"""
                , """{"csrf":"t","me":{"signed_in":false,"username":null,"workspaces":[],"signup":"later"}}"""
                , """{"csrf":"t","me":{"signed_in":false,"username":null,"workspaces":[]}}"""
                , """{"csrf":"t","me":null}"""
                ]
                    |> List.map (D.decodeString Session.decoder >> Result.map .signup)
                    |> Expect.equal
                        [ Ok Session.SignupOpen
                        , Ok Session.SignupInvite
                        , Ok Session.SignupClosed
                        , Ok Session.SignupClosed
                        , Ok Session.SignupClosed
                        , Ok Session.SignupClosed
                        ]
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
                            |> Session.addPlace { id = "2", slug = "zed", name = "Zed", role = Member, logo = Nothing, default = False }
                            |> Session.addPlace { id = "3", slug = "beta", name = "beta", role = Owner, logo = Nothing, default = False }
                            |> Session.workspaces
                            |> List.map .slug
                            |> Expect.equal [ "acme", "beta", "zed" ]

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "a workspace's logo and the default ride on each place; an older shell names neither" <|
            \_ ->
                [ """{"id":"1","slug":"a","name":"A","role":"owner","logo":41,"default":true}"""
                , """{"id":"1","slug":"a","name":"A","role":"owner","logo":null,"default":false}"""
                , """{"id":"1","slug":"a","name":"A","role":"owner"}"""
                ]
                    |> List.map (D.decodeString Session.placeDecoder >> Result.map (\p -> ( p.logo, p.default, Session.logoUrl p )))
                    |> Expect.equal
                        [ Ok ( Just 41, True, Just "/papi/workspaces/a/logo/41" )
                        , Ok ( Nothing, False, Nothing )
                        , Ok ( Nothing, False, Nothing )
                        ]
        , test "a logo set or removed moves only that workspace's; the server's places replace the list" <|
            \_ ->
                case D.decodeString Session.decoder flags of
                    Ok session ->
                        let
                            two =
                                Session.addPlace { id = "2", slug = "zed", name = "Zed", role = Member, logo = Just 3, default = False } session
                        in
                        Expect.all
                            [ \s -> Session.withLogo "acme" (Just 9) s |> Session.workspaces |> List.map .logo |> Expect.equal [ Just 9, Just 3 ]
                            , \s -> Session.withLogo "zed" Nothing s |> Session.workspaces |> List.map .logo |> Expect.equal [ Nothing, Nothing ]
                            , \s -> Session.withLogo "nope" (Just 9) s |> Session.workspaces |> List.map .logo |> Expect.equal [ Nothing, Just 3 ]
                            , \s ->
                                Session.withPlaces [ { id = "2", slug = "zed", name = "Zed", role = Member, logo = Just 3, default = True } ] s
                                    |> Session.workspaces
                                    |> List.map (\p -> ( p.slug, p.default ))
                                    |> Expect.equal [ ( "zed", True ) ]
                            ]
                            two

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "the reader's photo rides on the shell's me; a change is theirs alone, and an older shell names none" <|
            \_ ->
                let
                    read =
                        D.decodeString Session.decoder

                    with =
                        """{"csrf":"t","me":{"signed_in":true,"id":"u-1","username":"arie","photo":7,"workspaces":[]}}"""
                in
                Expect.all
                    [ \_ -> read with |> Result.map Session.photoUrl |> Expect.equal (Ok (Just "/papi/me/photo/7"))
                    , \_ -> read with |> Result.map (Session.withPhoto "u-1" (Just 9) >> Session.photoUrl) |> Expect.equal (Ok (Just "/papi/me/photo/9"))
                    , \_ -> read with |> Result.map (Session.withPhoto "u-1" Nothing >> Session.photoUrl) |> Expect.equal (Ok Nothing)
                    , \_ -> read with |> Result.map (Session.withPhoto "u-2" Nothing >> Session.photoUrl) |> Expect.equal (Ok (Just "/papi/me/photo/7"))
                    , \_ -> read flags |> Result.map Session.photoUrl |> Expect.equal (Ok Nothing)
                    ]
                    ()
        ]
