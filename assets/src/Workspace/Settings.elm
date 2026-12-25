module Workspace.Settings exposing (Model, Msg(..), Out(..), Panel(..), forgetShown, init, logoChanged, lost, panels, refreshAgents, update, view, visiblePanels)

{-| A workspace's settings (`<base>/settings`, reached from the account
menu): one column of titled panels, in the order of `panels`, the one list
a later part adds to (Connections, a danger zone) without touching the
layout. Each panel says whether every member sees it or an owner alone.

  - **Workspace** (owners): its logo (`Workspace.Logo`): upload, remove,
    who set it and when.
  - **Agents**: the deployer's key (`Workspace.DeployerKey`), an owner's
    (a member reads who manages it); then "My agent" (`Workspace.AgentPanel`):
    the reader's own builder (an owner adds theirs, a member asks and
    reveals theirs once approved), where their new threads go, and for an
    owner the requests and everyone's builders.
  - **Members and invites** (owners): the invite link (`Workspace.Invites`);
    the members themselves are the Team section's.
  - **Connections**: the databases its saved queries read
    (`Workspace.Connections`): an owner's to add, test, rotate and delete;
    a member reads the names and hosts.
  - **Account**: the reader's username, Log out everywhere, and Revoke my
    agent keys (logging out never revokes them).

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Time
import Workspace.AgentPanel as AgentPanel
import Workspace.Config exposing (Config)
import Workspace.Connections as Conns
import Workspace.DeployerKey as DeployerKey
import Workspace.Http as Api
import Workspace.Invites as Invites
import Workspace.Logo as Logo


type Panel
    = Workspace
    | Agents
    | Invites
    | Connections
    | Account


{-| The panels, in order: each its key (its section's id, `settings-<key>`),
its title, and whether an owner alone sees it.
-}
panels : List { panel : Panel, key : String, title : String, ownersOnly : Bool }
panels =
    [ { panel = Workspace, key = "workspace", title = "Workspace", ownersOnly = True }
    , { panel = Agents, key = "agents", title = "Agents", ownersOnly = False }
    , { panel = Invites, key = "invites", title = "Members and invites", ownersOnly = True }
    , { panel = Connections, key = "connections", title = "Connections", ownersOnly = False }
    , { panel = Account, key = "account", title = "Account", ownersOnly = False }
    ]


{-| The panels a reader sees.
-}
visiblePanels : Bool -> List { panel : Panel, key : String, title : String, ownersOnly : Bool }
visiblePanels owner =
    List.filter (\p -> owner || not p.ownersOnly) panels


type alias Model =
    { config : Config
    , deployer : DeployerKey.Model
    , mine : AgentPanel.Model
    , invites : Invites.Model
    , connections : Conns.Model
    , logo : Logo.Model
    , revoke : Revoke
    }


{-| Revoke my agent keys: asked, on its way, done (how many), refused.
-}
type Revoke
    = NotAsked
    | Confirming
    | Revoking
    | RevokedKeys Int
    | RevokeFailed String


type Msg
    = DeployerMsg DeployerKey.Msg
    | MineMsg AgentPanel.Msg
    | InvitesMsg Invites.Msg
    | ConnectionsMsg Conns.Msg
    | LogoMsg Logo.Msg
    | PressedLogOutEverywhere
    | AskRevokeKeys
    | CancelRevokeKeys
    | RevokeKeys
    | GotRevoked (Result Api.Error Int)


{-| What the page is asked to do for the settings: nothing, or sign this
account out of every browser (the shell's to do).
-}
type Out
    = NoOut
    | LogOutEverywhere
      -- the workspace's logo just changed here (its version; Nothing: removed)
    | LogoChanged (Maybe Int)


init : Config -> ( Model, Cmd Msg )
init config =
    let
        ( conns, connsCmd ) =
            Conns.init config

        ( mine, mineCmd ) =
            AgentPanel.init config

        ( invites, invitesCmd ) =
            Invites.init config

        ( logo, logoCmd ) =
            Logo.init config
    in
    ( { config = config, deployer = DeployerKey.init config, mine = mine, invites = invites, connections = conns, logo = logo, revoke = NotAsked }
    , Cmd.batch
        [ Cmd.map ConnectionsMsg connsCmd
        , Cmd.map MineMsg mineCmd
        , if config.reader.role == Workspace.Config.ownerRole then
            Cmd.batch [ Cmd.map InvitesMsg invitesCmd, Cmd.map LogoMsg logoCmd ]

          else
            Cmd.none
        ]
    )


{-| The logo changed somewhere (the lobby said so): the panel reads who
and when again.
-}
logoChanged : Model -> ( Model, Cmd Msg )
logoChanged model =
    Logo.heard model.logo |> Tuple.mapBoth (\m -> { model | logo = m }) (Cmd.map LogoMsg)


{-| Every key and link shown once, dropped: the reader navigated (to
another address, or to the settings again). A key is never kept past the
view that showed it: not in the model, a draft, storage or the address.
-}
forgetShown : Model -> Model
forgetShown model =
    { model | deployer = DeployerKey.forget model.deployer, mine = AgentPanel.forget model.mine, invites = Invites.forget model.invites }


{-| Someone's agent was added, asked for, answered or removed: "My agent"
reads itself again.
-}
refreshAgents : Model -> ( Model, Cmd Msg )
refreshAgents model =
    AgentPanel.refresh model.mine |> Tuple.mapBoth (\m -> { model | mine = m }) (Cmd.map MineMsg)


update : Msg -> Model -> ( Model, Cmd Msg, Out )
update msg model =
    case msg of
        DeployerMsg m ->
            let
                ( next, cmd ) =
                    DeployerKey.update m model.deployer
            in
            ( { model | deployer = next }, Cmd.map DeployerMsg cmd, NoOut )

        MineMsg m ->
            let
                ( next, cmd ) =
                    AgentPanel.update m model.mine
            in
            ( { model | mine = next }, Cmd.map MineMsg cmd, NoOut )

        InvitesMsg m ->
            let
                ( next, cmd ) =
                    Invites.update m model.invites
            in
            ( { model | invites = next }, Cmd.map InvitesMsg cmd, NoOut )

        ConnectionsMsg m ->
            let
                ( next, cmd ) =
                    Conns.update m model.connections
            in
            ( { model | connections = next }, Cmd.map ConnectionsMsg cmd, NoOut )

        LogoMsg m ->
            let
                ( next, cmd, changed ) =
                    Logo.update m model.logo
            in
            ( { model | logo = next }
            , Cmd.map LogoMsg cmd
            , Maybe.map LogoChanged changed |> Maybe.withDefault NoOut
            )

        PressedLogOutEverywhere ->
            ( model, Cmd.none, LogOutEverywhere )

        AskRevokeKeys ->
            ( { model | revoke = Confirming }, Cmd.none, NoOut )

        CancelRevokeKeys ->
            ( { model | revoke = NotAsked }, Cmd.none, NoOut )

        RevokeKeys ->
            ( { model | revoke = Revoking }
            , Api.post model.config "/papi/me/agents/revoke" (Enc.object []) (D.field "revoked" D.int) GotRevoked
            , NoOut
            )

        GotRevoked (Ok n) ->
            let
                ( mine, cmd ) =
                    AgentPanel.refresh model.mine
            in
            ( { model | revoke = RevokedKeys n, mine = mine }, Cmd.map MineMsg cmd, NoOut )

        GotRevoked (Err e) ->
            ( { model | revoke = RevokeFailed (Api.errorMessage e) }, Cmd.none, NoOut )


view : { owner : Bool, slug : String, id : String, name : String, username : String, now : Int, zone : Time.Zone } -> Model -> List (Html Msg)
view who model =
    [ Html.div [ class "av-settings", id "av-settings" ]
        (Html.h2 [ class "av-settings-h" ] [ Html.text "Settings" ]
            :: List.map
                (\p ->
                    Html.section [ class "av-settings-panel", id ("settings-" ++ p.key), A.attribute "aria-labelledby" ("settings-" ++ p.key ++ "-h") ]
                        (Html.h3 [ class "av-settings-title", id ("settings-" ++ p.key ++ "-h") ] [ Html.text p.title ]
                            :: panelView who model p.panel
                        )
                )
                (visiblePanels who.owner)
        )
    ]


panelView : { owner : Bool, slug : String, id : String, name : String, username : String, now : Int, zone : Time.Zone } -> Model -> Panel -> List (Html Msg)
panelView who model panel =
    case panel of
        Workspace ->
            Logo.view { now = who.now, slug = who.slug, id = who.id, name = who.name } model.logo |> List.map (Html.map LogoMsg)

        Agents ->
            (Html.h4 [ class "av-agent-sub" ] [ Html.text "The deployer" ]
                :: (DeployerKey.view { owner = who.owner, slug = who.slug } model.deployer |> List.map (Html.map DeployerMsg))
            )
                ++ (AgentPanel.view { now = who.now } model.mine |> List.map (Html.map MineMsg))

        Invites ->
            Invites.view { now = who.now, zone = who.zone } model.invites |> List.map (Html.map InvitesMsg)

        Connections ->
            Conns.view { owner = who.owner } model.connections |> List.map (Html.map ConnectionsMsg)

        Account ->
            [ Html.p [ class "av-agent-quiet" ]
                [ Html.text "Signed in as "
                , Html.strong [ id "settings-username" ] [ Html.text who.username ]
                ]
            , Html.div [ class "av-agent-token-row" ]
                [ Html.button [ A.type_ "button", class "av-agent-btn", id "settings-logout-everywhere", E.onClick PressedLogOutEverywhere ]
                    [ Html.text "Log out everywhere" ]
                , Html.button [ A.type_ "button", class "av-agent-btn", id "settings-revoke-keys", A.disabled (model.revoke == Revoking), E.onClick AskRevokeKeys ]
                    [ Html.text "Revoke my agent keys" ]
                ]
            , Html.p [ class "av-agent-quiet" ]
                [ Html.text "Logging out never revokes an agent's key: an agent keeps working until its key is revoked here (every workspace), by an owner, or by rotating it." ]
            , case model.revoke of
                Confirming ->
                    Html.div [ class "av-agent-confirm" ]
                        [ Html.p [ class "av-agent-warn" ] [ Html.text "Revoke every agent key you hold, in every workspace? Those agents stop at once." ]
                        , Html.div [ class "av-agent-token-row" ]
                            [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "settings-revoke-keys-yes", E.onClick RevokeKeys ] [ Html.text "Revoke them" ]
                            , Html.button [ A.type_ "button", class "av-agent-btn", E.onClick CancelRevokeKeys ] [ Html.text "Cancel" ]
                            ]
                        ]

                RevokedKeys n ->
                    Html.p [ class "av-agent-quiet", id "settings-revoked" ]
                        [ Html.text
                            (if n == 0 then
                                "You held no agent key."

                             else if n == 1 then
                                "Revoked 1 agent key."

                             else
                                "Revoked " ++ String.fromInt n ++ " agent keys."
                            )
                        ]

                RevokeFailed e ->
                    Html.p [ class "av-doc-error-line", A.attribute "role" "alert" ] [ Html.text e ]

                _ ->
                    Html.text ""
            ]


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`Workspace.Page.receive`).
-}
lost : Msg -> Maybe String
lost msg =
    case msg of
        DeployerMsg m ->
            DeployerKey.lost m

        MineMsg m ->
            AgentPanel.lost m

        InvitesMsg m ->
            Invites.lost m

        ConnectionsMsg m ->
            Conns.lost m

        LogoMsg m ->
            Logo.lost m

        GotRevoked r ->
            Api.lost "the agents' keys were not revoked" r

        _ ->
            Nothing
