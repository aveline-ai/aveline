module Workspace.DeployerKey exposing (Model, Msg(..), Phase(..), forget, init, lost, update, view)

{-| The deployer's key, the Agents panel of a workspace's settings
(`Workspace.Settings`): an owner mints it, or rotates it (`POST
<apiBase>/agents/deployer`; the old key stops at once), and sees it ONCE
with a copy button and the CLI's line that configures an agent
(`Workspace.AgentSetup`). The key lives only in this model, and only
until the reader navigates (`forget`): it is never fetched again. A member reads one sentence (the server refuses a member the door
anyway).
-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Encode
import Workspace.AgentPanel as AgentPanel
import Workspace.AgentSetup as AgentSetup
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


{-| The key shown, dropped: the reader navigated.
-}
forget : Model -> Model
forget model =
    case model.phase of
        Minted _ ->
            { model | phase = Idle }

        _ ->
            model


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
    if who.owner then
        body who model

    else
        [ Html.p [ class "av-agent-quiet", id "av-connect-owner-only" ]
            [ Html.text "An owner of this workspace manages its deployer: the agent that ships, and its key." ]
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
        ([ Html.p [ class "av-agent-warn" ]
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
            [ Html.input [ A.readonly True, class "av-agent-token-input", id "av-connect-token", A.value m.key, A.attribute "aria-label" "Key" ] []
            , Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "av-agent-copy", E.onClick Copy ]
                [ Html.text
                    (if m.copied then
                        "Copied"

                     else
                        "Copy"
                    )
                ]
            ]
         ]
            ++ AgentSetup.view config "av-connect"
            ++ [ Html.button [ A.type_ "button", class "av-link-btn", id "av-connect-done", E.onClick Forget ] [ Html.text "Done: forget it" ] ]
        )


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`Workspace.Page.receive`).
-}
lost : Msg -> Maybe ( String, Api.Error )
lost msg =
    case msg of
        Got r ->
            Api.lost "the deployer's key was not made" r

        _ ->
            Nothing
