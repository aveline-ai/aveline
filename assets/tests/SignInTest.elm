module SignInTest exposing (suite)

{-| The signed-out words, per the instance's sign-up mode (docs/identity.md,
"Sign-up mode"; docs/client.md, "Signing in"): the home page, the sign-in
and an invite link's page in `open`, `invite` and `closed`, read off the
views. And the rule they keep: nothing a signed-out person reads depends
on whether the address has an account, so the page after a submit is the
same for an account's address and a stranger's (the server's half is
test/aveline\_web/signup\_mode\_api\_test.exs).
-}

import Expect
import Page.Home as Home
import Page.Invite as Invite
import Session exposing (Signup(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (id, text)
import Ui.SignIn as SignIn


signedOut : Signup -> Session.Session
signedOut signup =
    { csrf = "c", me = Just { signedIn = False, username = Nothing, workspaces = [], id = Nothing, photo = Nothing }, signup = signup }


{-| A sign-in, an address typed and sent, and the start answered (it
always answers `{"ok":true}`, whoever the address is).
-}
submitted : Signup -> Bool -> String -> SignIn.Model
submitted signup invited email =
    let
        step msg model =
            let
                ( next, _, _ ) =
                    SignIn.update (signedOut signup) msg model
            in
            next

        fresh =
            SignIn.init { next = "/", email = "" } |> Tuple.first
    in
    (if invited then
        SignIn.withInvite "inv_x" fresh

     else
        fresh
    )
        |> step (SignIn.EmailChanged email)
        |> step SignIn.SubmittedEmail
        |> step (SignIn.GotStart (Ok ()))


home : Signup -> Query.Single Home.Msg
home signup =
    Home.init (signedOut signup) Nothing
        |> Tuple.first
        |> Home.view (signedOut signup)
        |> Query.fromHtml


invitePage : Signup -> Query.Single Invite.Msg
invitePage signup =
    Invite.init (signedOut signup) "inv_x" (Just { name = "Acme", role = Nothing })
        |> Tuple.first
        |> Invite.view (signedOut signup)
        |> Query.fromHtml


modes : List Signup
modes =
    [ SignupOpen, SignupInvite, SignupClosed ]


suite : Test
suite =
    describe "Signing in, worded by the instance's sign-up mode"
        [ describe "the home page, signed out"
            [ test "open: as ever, new or returning is the same" <|
                \_ ->
                    home SignupOpen
                        |> Expect.all
                            [ Query.find [ id "home-lede" ] >> Query.has [ text "Aveline: where a project's people and its agents work together." ]
                            , Query.find [ id "signin-same" ] >> Query.has [ text "New or returning, it's the same: we email you a link and a code. No password." ]
                            ]
            , test "invite: private, and new people come by an owner's invite link" <|
                \_ ->
                    home SignupInvite
                        |> Expect.all
                            [ Query.find [ id "home-lede" ] >> Query.has [ text "This Aveline is private: people join by an owner's invite link." ]
                            , Query.find [ id "signin-same" ] >> Query.has [ text "Sign in with your email: we send a link and a code, no password." ]
                            , Query.hasNot [ text "New or returning" ]
                            ]
            , test "closed: private, and the operator makes the accounts" <|
                \_ ->
                    home SignupClosed
                        |> Expect.all
                            [ Query.find [ id "home-lede" ] >> Query.has [ text "This Aveline is private: its operator makes the accounts." ]
                            , Query.find [ id "signin-same" ] >> Query.has [ text "Sign in with your email: we send a link and a code, no password." ]
                            , Query.hasNot [ text "New or returning" ]
                            ]
            ]
        , describe "an invite link's page, signed out"
            [ test "open and invite: invited to the workspace, by name; signing in joins it; new or returning is the same" <|
                \_ ->
                    Expect.all
                        (List.map
                            (\signup ->
                                \_ ->
                                    invitePage signup
                                        |> Expect.all
                                            [ Query.find [ id "invite-title" ] >> Query.has [ text "Join Acme" ]
                                            , Query.find [ id "invite-lede" ] >> Query.has [ text "You've been invited to Acme. Sign in with your email to join it." ]
                                            , Query.find [ id "signin-same" ] >> Query.has [ text "New or returning, it's the same: we email you a link and a code. No password." ]
                                            ]
                            )
                            [ SignupOpen, SignupInvite ]
                        )
                        ()
            , test "closed: the link lets in only an account this instance already has" <|
                \_ ->
                    invitePage SignupClosed
                        |> Expect.all
                            [ Query.find [ id "invite-lede" ] >> Query.has [ text "You've been invited to Acme. Sign in with your account's email to join it." ]
                            , Query.find [ id "signin-same" ] >> Query.has [ text "Sign in with your email: we send a link and a code, no password." ]
                            , Query.hasNot [ text "New or returning" ]
                            ]
            ]
        , describe "check your email"
            [ test "where a stranger gets a mail too, it says the mail went" <|
                \_ ->
                    Expect.all
                        (List.map
                            (\( signup, invited ) ->
                                \_ ->
                                    submitted signup invited "her@example.com"
                                        |> SignIn.view (signedOut signup)
                                        |> Query.fromHtml
                                        |> Query.find [ id "signin-sent" ]
                                        |> Query.has [ text "We sent a link and a code to ", text "her@example.com" ]
                            )
                            [ ( SignupOpen, False ), ( SignupOpen, True ), ( SignupInvite, True ) ]
                        )
                        ()
            , test "where a stranger gets none, it says a mail goes if the address has an account, for everyone alike" <|
                \_ ->
                    Expect.all
                        (List.map
                            (\( signup, invited ) ->
                                \_ ->
                                    submitted signup invited "her@example.com"
                                        |> SignIn.view (signedOut signup)
                                        |> Query.fromHtml
                                        |> Query.find [ id "signin-sent" ]
                                        |> Query.has [ text "If ", text "her@example.com", text " has an account here, a link and a code are on their way." ]
                            )
                            [ ( SignupInvite, False ), ( SignupClosed, False ), ( SignupClosed, True ) ]
                        )
                        ()
            , test "in every mode, with or without an invite, the page after a submit is the same for an account's address and a stranger's" <|
                \_ ->
                    Expect.all
                        (List.concatMap
                            (\signup ->
                                List.map
                                    (\invited ->
                                        \_ ->
                                            let
                                                account =
                                                    submitted signup invited "her@example.com"

                                                stranger =
                                                    submitted signup invited "nobody@example.com"
                                            in
                                            -- The client has nothing to tell them apart by: the
                                            -- answer is the same bytes, so the state is the same
                                            -- but for the address the person typed.
                                            { stranger | email = account.email } |> Expect.equal account
                                    )
                                    [ False, True ]
                            )
                            modes
                        )
                        ()
            , test "the words take only the mode and whether an invite is held: never the address" <|
                \_ ->
                    -- `note` and `sentLine` have no address to read: their
                    -- type is the proof; this pins that the resend only adds
                    -- "again".
                    SignIn.sentLine SignupClosed False { resent = True }
                        |> Expect.equal { before = "If ", after = " has an account here, a link and a code are on their way again." }
            ]
        , test "who the words treat as able to join: open, or invite with a link held" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        modes
                            |> List.map (\s -> SignIn.mayJoin s False)
                            |> Expect.equal [ True, False, False ]
                    , \_ ->
                        modes
                            |> List.map (\s -> SignIn.mayJoin s True)
                            |> Expect.equal [ True, True, False ]
                    ]
                    ()
        ]
