module Workspace.Invites exposing (Model, Msg, forget, init, lost, update, view)

{-| The settings' "Members and invites" panel, an owner's: the workspace's
one invite link (who made it, when it stops), Create link (a new link
shown ONCE with a copy button; the old one stops), and Revoke. The link
itself is never fetched again (`GET invites` names no token).
-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Time
import Workspace.AgentPanel as AgentPanel
import Workspace.Config exposing (Config)
import Workspace.Http as Api
import Workspace.Time as WTime


type alias Invite =
    { by : String, createdAt : Int, expiresAt : Int }


{-| What the panel shows: the invite as the server says it, the new link
while it is shown, the work in flight.
-}
type Load
    = Loading
    | Loaded (Maybe Invite)
    | Failed String


type alias Model =
    { config : Config
    , invite : Load
    , link : Maybe { url : String, copied : Bool }
    , busy : Bool
    , error : Maybe String
    }


type Msg
    = Got (Result Api.Error (Maybe Invite))
    | Create
    | Created (Result Api.Error { invite : Maybe Invite, link : String })
    | Revoke
    | Revoked (Result Api.Error ())
    | Copy
    | Forget


init : Config -> ( Model, Cmd Msg )
init config =
    ( { config = config, invite = Loading, link = Nothing, busy = False, error = Nothing }
    , Api.get config (config.apiBase ++ "/invites") (D.field "invite" (D.nullable inviteDecoder)) Got
    )


inviteDecoder : D.Decoder Invite
inviteDecoder =
    D.map3 Invite
        (D.oneOf [ D.at [ "created_by", "name" ] D.string, D.succeed "an owner" ])
        (D.field "created_at_ms" D.int)
        (D.field "expires_at_ms" D.int)


{-| The link shown, dropped: the reader navigated.
-}
forget : Model -> Model
forget model =
    { model | link = Nothing }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Got (Ok invite) ->
            ( { model | invite = Loaded invite }, Cmd.none )

        Got (Err e) ->
            ( { model | invite = Failed (Api.errorMessage e) }, Cmd.none )

        Create ->
            ( { model | busy = True, error = Nothing }
            , Api.post model.config
                (model.config.apiBase ++ "/invites")
                (Enc.object [])
                (D.map2 (\i l -> { invite = i, link = l }) (D.field "invite" (D.nullable inviteDecoder)) (D.field "link" D.string))
                Created
            )

        Created (Ok made) ->
            ( { model | busy = False, invite = Loaded made.invite, link = Just { url = made.link, copied = False } }, Cmd.none )

        Created (Err e) ->
            ( { model | busy = False, error = Just (Api.errorMessage e) }, Cmd.none )

        Revoke ->
            ( { model | busy = True, error = Nothing }
            , Api.send model.config "DELETE" (model.config.apiBase ++ "/invites") Nothing (D.succeed ()) Revoked
            )

        Revoked (Ok ()) ->
            ( { model | busy = False, invite = Loaded Nothing, link = Nothing }, Cmd.none )

        Revoked (Err e) ->
            ( { model | busy = False, error = Just (Api.errorMessage e) }, Cmd.none )

        Copy ->
            case model.link of
                Just l ->
                    ( { model | link = Just { l | copied = True } }, AgentPanel.copy l.url )

                Nothing ->
                    ( model, Cmd.none )

        Forget ->
            ( { model | link = Nothing }, Cmd.none )


view : { now : Int, zone : Time.Zone } -> Model -> List (Html Msg)
view t model =
    [ Html.p [ class "av-agent-quiet" ]
        [ Html.text "Anyone with the link joins this workspace as a member: send it to them, not a channel. One link at a time: a new one stops the old." ]
    , case model.invite of
        Loading ->
            Html.div [ class "av-skel" ] []

        Failed e ->
            Html.p [ class "av-kn-refused" ] [ Html.text e ]

        Loaded Nothing ->
            Html.p [ class "av-agent-quiet", id "invite-none" ] [ Html.text "No invite link is open." ]

        Loaded (Just i) ->
            Html.p [ class "av-agent-quiet", id "invite-current" ]
                [ Html.text ("A link is open: made by " ++ i.by ++ ", " ++ WTime.ago t.now i.createdAt ++ "; it stops " ++ until t i.expiresAt ++ ".") ]
    , case model.link of
        Just l ->
            Html.div [ class "av-agent-token", id "invite-link-box" ]
                [ Html.p [ class "av-agent-warn" ] [ Html.text "The link, shown once. Copy it now: it is never shown again." ]
                , Html.div [ class "av-agent-token-row" ]
                    [ Html.input [ A.readonly True, class "av-agent-token-input", id "invite-link", A.value l.url, A.attribute "aria-label" "Invite link" ] []
                    , Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "invite-copy", E.onClick Copy ]
                        [ Html.text
                            (if l.copied then
                                "Copied"

                             else
                                "Copy"
                            )
                        ]
                    ]
                , Html.button [ A.type_ "button", class "av-link-btn", id "invite-done", E.onClick Forget ] [ Html.text "Done: forget it" ]
                ]

        Nothing ->
            Html.text ""
    , Html.div [ class "av-agent-token-row" ]
        [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "invite-create", A.disabled model.busy, E.onClick Create ]
            [ Html.text
                (case model.invite of
                    Loaded (Just _) ->
                        "Create a new link"

                    _ ->
                        "Create link"
                )
            ]
        , case model.invite of
            Loaded (Just _) ->
                Html.button [ A.type_ "button", class "av-agent-btn", id "invite-revoke", A.disabled model.busy, E.onClick Revoke ] [ Html.text "Revoke" ]

            _ ->
                Html.text ""
        ]
    , Html.p [ class "av-doc-error-line", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" model.error) ]
    ]


until : { now : Int, zone : Time.Zone } -> Int -> String
until t at =
    let
        hours =
            (at - t.now) // 3600000
    in
    if hours >= 48 then
        "in " ++ String.fromInt (hours // 24) ++ " days"

    else if hours >= 1 then
        "in " ++ String.fromInt hours ++ " h"

    else
        "within the hour"


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`Workspace.Page.receive`).
-}
lost : Msg -> Maybe ( String, Api.Error )
lost msg =
    case msg of
        Created r ->
            Api.lost "an invite link was not made" r

        Revoked r ->
            Api.lost "the invite link was not revoked" r

        _ ->
            Nothing
