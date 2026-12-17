module TeamTest exposing (suite)

{-| Team, the invite page, "My agent"'s CLI lines and an agent's line named
for its person: what the reader sees, by role, and what changes live.
-}

import Expect
import Html
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Page.Invite as Invite
import Session
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, id, text)
import Workspace.AgentSetup as AgentSetup
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Http as Api
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route
import Workspace.Team as Team


ann : Team.Member
ann =
    { id = "u-ann", name = "ann", role = "owner", joinedAt = 0, invitedBy = Nothing, photo = Nothing, zone = Nothing }


bo : Team.Member
bo =
    { id = "u-bo", name = "bo", role = "member", joinedAt = 0, invitedBy = Just "ann", photo = Nothing, zone = Nothing }


loaded : Maybe String -> Team.Model
loaded picked =
    Team.init Config.defaults True picked
        |> Tuple.first
        |> Team.update True (Team.GotMembers (Ok [ ann, bo ]))
        |> (\( m, _, _ ) -> m)


content : { owner : Bool, me : String } -> Team.Model -> Query.Single Team.Msg
content who model =
    Team.contentView { owner = who.owner, me = who.me, now = 0, pageBase = "/w/acme", faces = \p -> { id = p.id, name = p.name, src = Nothing, online = False } } model |> Html.div [] |> Query.fromHtml


{-| The page at Team with bo picked, its members read, the reader a member.
-}
pageOnBo : Page.Model
pageOnBo =
    Page.init Config.defaults (Route.TeamMember "u-bo")
        |> Tuple.first
        |> Page.update (TeamMsg (Team.GotMembers (Ok [ ann, bo ])))
        |> (\( m, _, _ ) -> m)


roleEvent : String -> E.Value
roleEvent role =
    E.object [ ( "type", E.string "role" ), ( "payload", E.object [ ( "role", E.string role ) ] ) ]


suite : Test
suite =
    describe "Team"
        [ test "its addresses: <base>/team and <base>/team/<user id>, both ways" <|
            \_ ->
                Expect.all
                    [ \_ -> Route.fromPath "/w/acme" "/w/acme/team" |> Expect.equal (Just Route.Team)
                    , \_ -> Route.fromPath "/w/acme" "/w/acme/team/u-bo" |> Expect.equal (Just (Route.TeamMember "u-bo"))
                    , \_ -> Route.toPath "/w/acme" (Route.TeamMember "u-bo") |> Expect.equal "/w/acme/team/u-bo"
                    ]
                    ()
        , test "the rail: each member's name, role, who invited them; the reader marked" <|
            \_ ->
                Team.railView { owner = False, me = "u-bo", now = 0, pageBase = "/w/acme", faces = \p -> { id = p.id, name = p.name, src = Nothing, online = False } } (loaded Nothing)
                    |> Html.div []
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ id "av-member-u-bo" ] >> Query.has [ text "bo", text " (you)", text "MEMBER", text "invited by ann" ]
                        , Query.find [ id "av-member-u-ann" ] >> Query.has [ text "OWNER" ]
                        , Query.find [ id "av-member-u-ann" ] >> Query.hasNot [ text " (you)" ]
                        ]
        , test "an owner's rail points to where invite links are made (Settings); a member's does not" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Team.railView { owner = True, me = "u-ann", now = 0, pageBase = "/w/acme", faces = \p -> { id = p.id, name = p.name, src = Nothing, online = False } } (loaded Nothing)
                            |> Html.div []
                            |> Query.fromHtml
                            |> Query.find [ id "av-team-invite" ]
                            |> Query.has [ attribute (Html.Attributes.href "/w/acme/settings"), text "Invite people" ]
                    , \_ ->
                        Team.railView { owner = False, me = "u-bo", now = 0, pageBase = "/w/acme", faces = \p -> { id = p.id, name = p.name, src = Nothing, online = False } } (loaded Nothing)
                            |> Html.div []
                            |> Query.fromHtml
                            |> Query.findAll [ id "av-team-invite" ]
                            |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "an owner on a member: promote and remove; on an owner: demote" <|
            \_ ->
                Expect.all
                    [ \_ -> loaded (Just "u-bo") |> content { owner = True, me = "u-ann" } |> Query.has [ id "av-member-promote", id "av-member-remove" ]
                    , \_ -> loaded (Just "u-ann") |> content { owner = True, me = "u-bo" } |> Query.has [ id "av-member-demote" ]
                    ]
                    ()
        , test "a member: no owner's controls, and Leave on their own row alone" <|
            \_ ->
                Expect.all
                    [ \_ -> loaded (Just "u-ann") |> content { owner = False, me = "u-bo" } |> Query.findAll [ id "av-member-demote" ] |> Query.count (Expect.equal 0)
                    , \_ -> loaded (Just "u-ann") |> content { owner = False, me = "u-bo" } |> Query.findAll [ id "av-member-leave" ] |> Query.count (Expect.equal 0)
                    , \_ -> loaded (Just "u-bo") |> content { owner = False, me = "u-bo" } |> Query.has [ id "av-member-leave" ]
                    , \_ -> loaded (Just "u-bo") |> content { owner = False, me = "u-bo" } |> Query.findAll [ id "av-member-promote" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "the last owner's refusal is said plainly" <|
            \_ ->
                let
                    refused =
                        Api.parseBody (D.succeed ()) """{"ok":false,"error":{"code":"last_owner","message":"x"}}"""
                in
                case refused of
                    Err e ->
                        loaded (Just "u-ann")
                            |> Team.update True (Team.Done (Err e))
                            |> (\( m, _, _ ) -> m)
                            |> content { owner = True, me = "u-ann" }
                            |> Query.find [ id "av-member-error" ]
                            |> Query.has [ text "A workspace always has an owner: make someone else an owner first." ]

                    Ok _ ->
                        Expect.fail "a refusal"
        , test "leaving is the page's to finish (home)" <|
            \_ ->
                loaded (Just "u-bo")
                    |> Team.update False (Team.LeftIt (Ok ()))
                    |> (\( _, _, out ) -> out)
                    |> Expect.equal Team.Left
        , test "the history in words" <|
            \_ ->
                [ { kind = "joined", user = "bo", by = Just "ann", fromRole = Nothing, toRole = Just "member", at = 0 }
                , { kind = "joined", user = "cy", by = Just "cy", fromRole = Nothing, toRole = Just "member", at = 0 }
                , { kind = "promoted", user = "bo", by = Just "ann", fromRole = Just "member", toRole = Just "owner", at = 0 }
                , { kind = "removed", user = "bo", by = Just "ann", fromRole = Just "member", toRole = Nothing, at = 0 }
                ]
                    |> List.map Team.eventWords
                    |> Expect.equal [ "bo joined, invited by ann", "cy joined", "ann made bo an owner", "ann removed bo" ]
        , describe "live"
            [ test "a role event makes the owner's controls appear, and go, with no reload" <|
                \_ ->
                    let
                        promoted =
                            Page.update (Incoming (roleEvent "owner")) pageOnBo

                        demoted =
                            Page.update (Incoming (roleEvent "member")) (promoted |> (\( m, _, _ ) -> m))
                    in
                    Expect.all
                        [ \_ -> Page.view pageOnBo |> Query.fromHtml |> Query.findAll [ id "av-member-promote" ] |> Query.count (Expect.equal 0)
                        , \_ -> promoted |> (\( m, _, _ ) -> Page.view m) |> Query.fromHtml |> Query.has [ id "av-member-promote" ]
                        , \_ -> promoted |> (\( _, _, out ) -> out) |> Expect.equal (Page.RoleChanged "owner")
                        , \_ -> demoted |> (\( m, _, _ ) -> Page.view m) |> Query.fromHtml |> Query.findAll [ id "av-member-promote" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "the lobby closed, then the unknown answer: the reader is gone (home), not the unknown page" <|
                \_ ->
                    let
                        notFound =
                            Api.parseBody (D.succeed ()) """{"ok":false,"error":{"code":"not_found","message":"x"}}"""

                        left =
                            Page.update (Incoming (E.object [ ( "type", E.string "left" ), ( "payload", E.object [] ) ])) pageOnBo |> (\( m, _, _ ) -> m)
                    in
                    case notFound of
                        Err e ->
                            Expect.all
                                [ \_ -> Page.update (GotListing 0 (Err e)) left |> (\( _, _, out ) -> out) |> Expect.equal Page.Gone
                                , \_ -> Page.update (GotListing 0 (Err e)) pageOnBo |> (\( _, _, out ) -> out) |> Expect.equal Page.NotFound
                                ]
                                ()

                        Ok _ ->
                            Expect.fail "a refusal"
            ]
        , describe "the invite page"
            [ test "signed in, not a member: Join" <|
                \_ ->
                    Invite.init signedIn "inv_x" (Just { name = "Acme", role = Nothing })
                        |> Tuple.first
                        |> Invite.view signedIn
                        |> Query.fromHtml
                        |> Expect.all [ Query.has [ id "invite-join", text "Join Acme" ], Query.hasNot [ id "invite-already" ] ]
            , test "already a member: said so, with a way in" <|
                \_ ->
                    Invite.init signedIn "inv_x" (Just { name = "Acme", role = Just "member" })
                        |> Tuple.first
                        |> Invite.view signedIn
                        |> Query.fromHtml
                        |> Expect.all [ Query.has [ id "invite-already", text "You're already a member of Acme." ], Query.has [ id "invite-open" ] ]
            , test "signed out: the sign-in, no Join" <|
                \_ ->
                    Invite.init signedOut "inv_x" (Just { name = "Acme", role = Nothing })
                        |> Tuple.first
                        |> Invite.view signedOut
                        |> Query.fromHtml
                        |> Expect.all [ Query.has [ id "signin-email" ], Query.hasNot [ id "invite-join" ] ]
            , test "Join answered: into the workspace" <|
                \_ ->
                    Invite.init signedIn "inv_x" (Just { name = "Acme", role = Nothing })
                        |> Tuple.first
                        |> Invite.view signedIn
                        |> Query.fromHtml
                        |> Query.find [ id "invite-join" ]
                        |> Event.simulate Event.click
                        |> Event.expect Invite.PressedJoin
            , test "the shell's meta reads" <|
                \_ ->
                    D.decodeString Invite.infoDecoder """{"workspace":{"name":"Acme"},"role":null}"""
                        |> Expect.equal (Ok { name = "Acme", role = Nothing })
            ]
        , describe "agents"
            [ test "an agent's key comes with the CLI's login line, not env lines" <|
                \_ ->
                    AgentSetup.command { defaults | origin = "https://aveline.test", slug = "acme" }
                        |> Expect.equal "aveline login --api-url https://aveline.test --workspace acme"
            , test "a builder's line names its person: bo's agent" <|
                \_ ->
                    D.decodeString W.authorDecoder """{"kind":"agent","id":null,"name":"Agent","agent_id":4,"agent_kind":"builder","for":{"id":"u-bo","name":"bo"}}"""
                        |> Expect.equal (Ok (W.Agent { id = Just 4, name = "bo's agent" }))
            , test "the deployer's line stays the deployer's" <|
                \_ ->
                    D.decodeString W.authorDecoder """{"kind":"agent","id":null,"name":"Agent","agent_id":null,"for":null}"""
                        |> Expect.equal (Ok (W.Agent { id = Nothing, name = "Agent" }))
            ]
        , test "a workspace left drops from the reader's list" <|
            \_ ->
                signedIn
                    |> Session.dropPlace "acme"
                    |> Session.workspaces
                    |> Expect.equal []
        ]


defaults : Config.Config
defaults =
    Config.defaults


signedIn : Session.Session
signedIn =
    { csrf = "c", me = Just { signedIn = True, username = Just "bo", workspaces = [ { id = "1", slug = "acme", name = "Acme", role = Session.Member, logo = Nothing, default = False } ], id = Nothing, photo = Nothing }, signup = Session.SignupOpen }


signedOut : Session.Session
signedOut =
    { csrf = "c", me = Just { signedIn = False, username = Nothing, workspaces = [], id = Nothing, photo = Nothing }, signup = Session.SignupOpen }
