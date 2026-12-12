module Workspace.ConnectPanel exposing (Model, Msg, Phase(..), init, update, view)

{-| "Connect agent": an owner mints the workspace's deployer key, or
rotates it (`POST <apiBase>/agents/deployer`; the old key stops at once),
and sees it ONCE with a copy button and the three lines that configure an
agent until the `aveline` CLI learns these verbs (docs/agents.md):
`WORKSHOP_URL`, `WORKSHOP_API_PATH=/api/workspaces/<slug>` and the key.
The key lives only in this view's model: leaving it loses the key, and it
is never fetched again. A member sees one sentence (the server refuses a
member the door anyway).
-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Encode
import Workspace.AgentPanel as AgentPanel
import Workspace.Config exposing (Config)
import Workspace.Http as Api


{-| Where the minting is: nothing asked, asked to confirm, on its way,
minted (the key, its suffix, whether an older key was revoked), refused.
-}
type Phase
    = Idle
    | Confirming
    | Minting
    | Minted { key : String, revoked : Bool, copied : Bool }
    | Refused String


type alias Model =
    { config : Config
    , phase : Phase
    }


type Msg
    = Ask
    | Cancel
    | Mint
    | Got (Result Api.Error { key : String, revoked : Bool })
    | Copy
    | Forget


init : Config -> Model
init config =
    { config = config, phase = Idle }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( msg, model.phase ) of
        ( Ask, _ ) ->
            ( { model | phase = Confirming }, Cmd.none )

        ( Cancel, _ ) ->
            ( { model | phase = Idle }, Cmd.none )

        ( Mint, Minting ) ->
            ( model, Cmd.none )

        ( Mint, _ ) ->
            ( { model | phase = Minting }
            , Api.post model.config
                (model.config.apiBase ++ "/agents/deployer")
                (Encode.object [])
                (D.map2 (\key revoked -> { key = key, revoked = revoked })
                    (D.field "key" D.string)
                    (D.oneOf [ D.field "revoked" D.bool, D.succeed False ])
                )
                Got
            )

        ( Got (Ok minted), _ ) ->
            ( { model | phase = Minted { key = minted.key, revoked = minted.revoked, copied = False } }, Cmd.none )

        ( Got (Err err), _ ) ->
            ( { model | phase = Refused (Api.errorMessage err) }, Cmd.none )

        ( Copy, Minted m ) ->
            ( { model | phase = Minted { m | copied = True } }, AgentPanel.copy m.key )

        ( Copy, _ ) ->
            ( model, Cmd.none )

        ( Forget, _ ) ->
            ( { model | phase = Idle }, Cmd.none )


view : { owner : Bool, slug : String } -> Model -> List (Html Msg)
view who model =
    [ Html.section [ class "av-agent-panel", id "av-connect-panel", A.attribute "aria-labelledby" "av-connect-h" ]
        (Html.h2 [ class "av-agent-h", id "av-connect-h" ] [ Html.text "Connect agent" ]
            :: (if who.owner then
                    body who model

                else
                    [ Html.p [ class "av-agent-quiet", id "av-connect-owner-only" ]
                        [ Html.text "An owner of this workspace connects its deploying agent." ]
                    ]
               )
        )
    ]


body : { owner : Bool, slug : String } -> Model -> List (Html Msg)
body who model =
    let
        intro =
            Html.p [ class "av-agent-quiet" ]
                [ Html.text "The deployer is the agent that ships: it reads this workspace's threads, asks for approval with a card, and records releases. It works with a key of its own, shown once." ]
    in
    case model.phase of
        Minted m ->
            [ intro, keyView who model.config m ]

        _ ->
            [ intro
            , Html.div [ class "av-agent-card" ]
                (case model.phase of
                    Confirming ->
                        [ Html.p [ class "av-agent-warn" ]
                            [ Html.text "A new key replaces any key the deployer has now: an agent using the old one stops at once." ]
                        , Html.div [ class "av-agent-token-row" ]
                            [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "av-connect-confirm", E.onClick Mint ] [ Html.text "Make the key" ]
                            , Html.button [ A.type_ "button", class "av-agent-btn", id "av-connect-cancel", E.onClick Cancel ] [ Html.text "Cancel" ]
                            ]
                        ]

                    Minting ->
                        [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", A.disabled True ] [ Html.text "Making the key" ] ]

                    Refused why ->
                        [ Html.p [ class "av-agent-warn", id "av-connect-error" ] [ Html.text why ]
                        , Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "av-connect-mint", E.onClick Ask ] [ Html.text "Try again" ]
                        ]

                    _ ->
                        [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "av-connect-mint", E.onClick Ask ] [ Html.text "Make or rotate the deployer's key" ] ]
                )
            ]


keyView : { owner : Bool, slug : String } -> Config -> { key : String, revoked : Bool, copied : Bool } -> Html Msg
keyView who config m =
    Html.div [ class "av-agent-token", id "av-connect-key", A.attribute "role" "region", A.attribute "aria-label" "The deployer's key" ]
        [ Html.p [ class "av-agent-warn" ]
            [ Html.text
                ("The deployer's key, shown once. Copy it now: leaving this page loses it, and it is never shown again."
                    ++ (if m.revoked then
                            " The old key no longer works."

                        else
                            ""
                       )
                )
            ]
        , Html.div [ class "av-agent-token-row" ]
            [ Html.input [ A.readonly True, class "av-agent-token-input", id "av-agent-token", A.value m.key, A.attribute "aria-label" "Key" ] []
            , Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "av-agent-copy", E.onClick Copy ]
                [ Html.text
                    (if m.copied then
                        "Copied"

                     else
                        "Copy"
                    )
                ]
            ]
        , Html.p [ class "av-agent-quiet" ] [ Html.text "Configure the agent (the Workshop's bin/workshop, until the aveline CLI learns these verbs) with, in its env file (mode 600):" ]
        , Html.pre [ class "av-connect-lines", id "av-connect-lines" ]
            [ Html.text
                ("WORKSHOP_URL="
                    ++ config.origin
                    ++ "\nWORKSHOP_API_PATH=/api/workspaces/"
                    ++ who.slug
                    ++ "\nWORKSHOP_TOKEN="
                    ++ m.key
                )
            ]
        , Html.button [ A.type_ "button", class "av-link-btn", id "av-connect-done", E.onClick Forget ] [ Html.text "Done: forget it" ]
        ]
