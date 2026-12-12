module Workspace.Settings exposing (Model, Msg, Out(..), Panel(..), init, panels, update, view)

{-| A workspace's settings (`<base>/settings`, reached from the account
menu): one column of titled panels, in the order of `panels`, the one list
a later part adds to (Members and invites, Connections, a danger zone)
without touching the layout.

  - **Agents**: the deployer's key (`Workspace.DeployerKey`), an owner's;
    a member reads who manages it. Later it gains "My agent" (a builder's
    key).
  - **Connections**: the databases its saved queries read
    (`Workspace.Connections`): an owner's to add, test, rotate and delete;
    a member reads the names and hosts.
  - **Account**: the reader's username, and Log out everywhere.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, id)
import Html.Events as E
import Workspace.Config exposing (Config)
import Workspace.Connections as Conns
import Workspace.DeployerKey as DeployerKey


type Panel
    = Agents
    | Connections
    | Account


{-| The panels, in order: each its key (its section's id, `settings-<key>`)
and its title.
-}
panels : List { panel : Panel, key : String, title : String }
panels =
    [ { panel = Agents, key = "agents", title = "Agents" }
    , { panel = Connections, key = "connections", title = "Connections" }
    , { panel = Account, key = "account", title = "Account" }
    ]


type alias Model =
    { deployer : DeployerKey.Model
    , connections : Conns.Model
    }


type Msg
    = DeployerMsg DeployerKey.Msg
    | ConnectionsMsg Conns.Msg
    | PressedLogOutEverywhere


{-| What the page is asked to do for the settings: nothing, or sign this
account out of every browser (the shell's to do).
-}
type Out
    = NoOut
    | LogOutEverywhere


init : Config -> ( Model, Cmd Msg )
init config =
    let
        ( conns, cmd ) =
            Conns.init config
    in
    ( { deployer = DeployerKey.init config, connections = conns }, Cmd.map ConnectionsMsg cmd )


update : Msg -> Model -> ( Model, Cmd Msg, Out )
update msg model =
    case msg of
        DeployerMsg m ->
            let
                ( next, cmd ) =
                    DeployerKey.update m model.deployer
            in
            ( { model | deployer = next }, Cmd.map DeployerMsg cmd, NoOut )

        ConnectionsMsg m ->
            let
                ( next, cmd ) =
                    Conns.update m model.connections
            in
            ( { model | connections = next }, Cmd.map ConnectionsMsg cmd, NoOut )

        PressedLogOutEverywhere ->
            ( model, Cmd.none, LogOutEverywhere )


view : { owner : Bool, slug : String, username : String } -> Model -> List (Html Msg)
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
                panels
        )
    ]


panelView : { owner : Bool, slug : String, username : String } -> Model -> Panel -> List (Html Msg)
panelView who model panel =
    case panel of
        Agents ->
            DeployerKey.view { owner = who.owner, slug = who.slug } model.deployer |> List.map (Html.map DeployerMsg)

        Connections ->
            Conns.view { owner = who.owner } model.connections |> List.map (Html.map ConnectionsMsg)

        Account ->
            [ Html.p [ class "av-agent-quiet" ]
                [ Html.text "Signed in as "
                , Html.strong [ id "settings-username" ] [ Html.text who.username ]
                ]
            , Html.button [ A.type_ "button", class "av-agent-btn", id "settings-logout-everywhere", E.onClick PressedLogOutEverywhere ]
                [ Html.text "Log out everywhere" ]
            ]
