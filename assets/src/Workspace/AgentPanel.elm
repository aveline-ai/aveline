port module Workspace.AgentPanel exposing
    ( Confirm(..)
    , Model
    , Msg(..)
    , Panel
    , init
    , panelDecoder
    , refresh
    , update
    , view
    )

{-| "My agent": the reader's own builder agent (docs/workspace.md, "My
agent"), a view in the Workspace's pane at `<pageBase>/agent` (no overlay).

It shows whether the reader has an agent, its name, whether it is online
or when it was last seen, and how many threads it owns; the main agent's
too. The reader chooses where the threads they start go: `auto` (their
agent while it is online, else the main agent), `mine` or `main`.

An owner adds their own agent here (a confirm step first); a member asks,
and once an owner approves, reveals theirs. Either way the token is shown
once, in this view alone, with a copy button and the three setup lines:
it is never fetched again, and leaving the view loses it (it says so). An
owner also answers members' requests and may remove anyone's agent. The
server decides every one of these; the view only asks.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Json.Decode as D exposing (Decoder)
import Json.Encode as Encode
import Workspace.Config exposing (Config)
import Workspace.Http as Api
import Workspace.Telegram as Telegram
import Workspace.Time


{-| JS to the clipboard: the token, at the reader's tap only.
-}
port workspaceCopy : String -> Cmd msg


type alias Named =
    { id : String, name : String }


type alias Mine =
    { id : Int, name : String, online : Bool, lastSeen : Maybe Int, threads : Int }


type alias Request =
    { id : Int, state : String, user : Maybe Named, at : Int, decidedBy : Maybe Named }


type alias Listed =
    { id : Int, name : String, person : Maybe Named, online : Bool, lastSeen : Maybe Int, threads : Int }


type alias Panel =
    { me : { id : String, role : String, agent : Maybe Mine, route : String, request : Maybe Request }
    , deployer : { name : String, online : Bool, lastSeen : Maybe Int }
    , requests : List Request
    , agents : List Listed
    }


type Load
    = Loading
    | Failed
    | Ready Panel


type Confirm
    = ConfirmAdd
    | ConfirmAsk
    | ConfirmRemoveMine
    | ConfirmRemove Int


type alias Model =
    { config : Config
    , load : Load
    , confirm : Maybe Confirm
    , token : Maybe { name : String, token : String }
    , copied : Bool
    , busy : Bool
    , error : Maybe String
    , telegram : Maybe Telegram.Model
    }


type Msg
    = Got (Result Api.Error Panel)
    | Retry
    | Ask Confirm
    | Cancel
    | Go Confirm
    | Minted (Result Api.Error { name : String, token : String })
    | Done (Result Api.Error ())
    | Reveal
    | Decide Int Bool
    | CancelApproval Int
    | SetRoute String
    | Copy
    | Dismiss
    | TelegramMsg Telegram.Msg


{-| The view opened: its first read.
-}
init : Config -> ( Model, Cmd Msg )
init config =
    ( { config = config, load = Loading, confirm = Nothing, token = Nothing, copied = False, busy = False, error = Nothing, telegram = Nothing }
    , fetch config
    )


{-| Read the panel again (the lobby said agents changed), keeping a token
on screen.
-}
refresh : Model -> ( Model, Cmd Msg )
refresh model =
    ( model, fetch model.config )


fetch : Config -> Cmd Msg
fetch config =
    Api.get config (config.apiBase ++ "/agents") panelDecoder Got


named : Decoder Named
named =
    D.map2 Named (D.field "id" D.string) (D.field "name" D.string)


requestDecoder : Decoder Request
requestDecoder =
    D.map5 Request
        (D.field "id" D.int)
        (D.field "state" D.string)
        (D.field "user" (D.nullable named))
        (D.field "at_ms" D.int)
        (D.field "decided_by" (D.nullable named))


panelDecoder : Decoder Panel
panelDecoder =
    D.map4 Panel
        (D.field "me"
            (D.map5 (\i r a ro q -> { id = i, role = r, agent = a, route = ro, request = q })
                (D.field "id" D.string)
                (D.field "role" D.string)
                (D.field "agent"
                    (D.nullable
                        (D.map5 Mine
                            (D.field "id" D.int)
                            (D.field "name" D.string)
                            (D.field "online" D.bool)
                            (D.field "last_seen_ms" (D.nullable D.int))
                            (D.field "threads" D.int)
                        )
                    )
                )
                (D.field "route" D.string)
                (D.field "request" (D.nullable requestDecoder))
            )
        )
        (D.field "deployer"
            (D.map3 (\n o l -> { name = n, online = o, lastSeen = l })
                (D.field "name" D.string)
                (D.field "online" D.bool)
                (D.field "last_seen_ms" (D.nullable D.int))
            )
        )
        (D.field "requests" (D.list requestDecoder))
        (D.field "agents"
            (D.list
                (D.map6 Listed
                    (D.field "id" D.int)
                    (D.field "name" D.string)
                    (D.field "person" (D.nullable named))
                    (D.field "online" D.bool)
                    (D.field "last_seen_ms" (D.nullable D.int))
                    (D.field "threads" D.int)
                )
            )
        )


tokenDecoder : Decoder { name : String, token : String }
tokenDecoder =
    D.map2 (\n t -> { name = n, token = t })
        (D.at [ "agent", "name" ] D.string)
        (D.field "token" D.string)


post : Config -> String -> Encode.Value -> (Result Api.Error () -> Msg) -> Cmd Msg
post config path body toMsg =
    Api.post config (config.apiBase ++ path) body (D.succeed ()) toMsg


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Got (Ok panel) ->
            -- An owner's Telegram card, read once the panel says who reads.
            case ( panel.me.role, model.telegram ) of
                ( "owner", Nothing ) ->
                    let
                        ( tg, cmd ) =
                            Telegram.init model.config
                    in
                    ( { model | load = Ready panel, telegram = Just tg }, Cmd.map TelegramMsg cmd )

                _ ->
                    ( { model | load = Ready panel }, Cmd.none )

        Got (Err _) ->
            ( { model | load = Failed }, Cmd.none )

        Retry ->
            ( { model | load = Loading }, fetch model.config )

        Ask c ->
            ( { model | confirm = Just c, error = Nothing }, Cmd.none )

        Cancel ->
            ( { model | confirm = Nothing }, Cmd.none )

        Go c ->
            let
                busy =
                    { model | confirm = Nothing, busy = True, error = Nothing }
            in
            case c of
                ConfirmAdd ->
                    ( busy, Api.post model.config (model.config.apiBase ++ "/agents/mine") (Encode.object []) tokenDecoder Minted )

                ConfirmAsk ->
                    ( busy, post model.config "/agents/requests" (Encode.object []) Done )

                ConfirmRemoveMine ->
                    ( busy, post model.config "/agents/mine/revoke" (Encode.object []) Done )

                ConfirmRemove agentId ->
                    ( busy, post model.config ("/agents/" ++ String.fromInt agentId ++ "/revoke") (Encode.object []) Done )

        Reveal ->
            ( { model | busy = True, error = Nothing }
            , Api.post model.config (model.config.apiBase ++ "/agents/reveal") (Encode.object []) tokenDecoder Minted
            )

        Minted (Ok shown) ->
            ( { model | busy = False, token = Just shown, copied = False }, fetch model.config )

        Minted (Err e) ->
            ( { model | busy = False, error = Just (Api.errorMessage e) }, fetch model.config )

        Done (Ok ()) ->
            ( { model | busy = False }, fetch model.config )

        Done (Err e) ->
            ( { model | busy = False, error = Just (Api.errorMessage e) }, fetch model.config )

        Decide requestId approve ->
            ( { model | busy = True, error = Nothing }
            , post model.config
                ("/agents/requests/"
                    ++ String.fromInt requestId
                    ++ (if approve then
                            "/approve"

                        else
                            "/decline"
                       )
                )
                (Encode.object [])
                Done
            )

        CancelApproval requestId ->
            ( { model | busy = True, error = Nothing }
            , post model.config ("/agents/requests/" ++ String.fromInt requestId ++ "/cancel") (Encode.object []) Done
            )

        SetRoute route ->
            ( { model
                | load =
                    case model.load of
                        Ready p ->
                            let
                                me =
                                    p.me
                            in
                            Ready { p | me = { me | route = route } }

                        other ->
                            other
              }
            , post model.config "/agents/route" (Encode.object [ ( "route", Encode.string route ) ]) Done
            )

        Copy ->
            case model.token of
                Just t ->
                    ( { model | copied = True }, workspaceCopy t.token )

                Nothing ->
                    ( model, Cmd.none )

        Dismiss ->
            ( { model | token = Nothing, copied = False }, Cmd.none )

        TelegramMsg m ->
            case model.telegram of
                Just tg ->
                    let
                        ( next, cmd ) =
                            Telegram.update m tg
                    in
                    ( { model | telegram = Just next }, Cmd.map TelegramMsg cmd )

                Nothing ->
                    ( model, Cmd.none )



-- VIEW


view : { now : Int } -> Model -> List (Html Msg)
view { now } model =
    [ Html.section [ class "av-agent-panel", id "av-agent-panel", A.attribute "aria-labelledby" "av-agent-h" ]
        (Html.h2 [ class "av-agent-h", id "av-agent-h" ] [ Html.text "My agent" ]
            :: (case model.load of
                    Loading ->
                        [ Html.div [ class "av-skel" ] [], Html.div [ class "av-skel is-short" ] [] ]

                    Failed ->
                        [ Html.p [ class "av-agent-quiet" ] [ Html.text "Couldn't load your agent." ]
                        , Html.button [ A.type_ "button", class "av-link-btn", E.onClick Retry ] [ Html.text "Retry" ]
                        ]

                    Ready p ->
                        ready now model p
               )
        )
    ]


seen : Int -> Bool -> Maybe Int -> String
seen now online last =
    if online then
        "Online"

    else
        case last of
            Just ms ->
                "Offline · last seen " ++ Workspace.Time.ago now ms

            Nothing ->
                "Offline · never seen"


button : String -> String -> Msg -> Bool -> Html Msg
button key label msg primary =
    Html.button
        [ A.type_ "button"
        , class "av-agent-btn"
        , classList [ ( "is-primary", primary ) ]
        , id ("av-agent-" ++ key)
        , E.onClick msg
        ]
        [ Html.text label ]


ready : Int -> Model -> Panel -> List (Html Msg)
ready now model p =
    let
        owner =
            p.me.role == "owner"
    in
    [ case model.token of
        Just t ->
            tokenView model t

        Nothing ->
            Html.text ""
    , case model.error of
        Just e ->
            Html.p [ class "av-agent-error", A.attribute "role" "alert" ] [ Html.text e ]

        Nothing ->
            Html.text ""
    , Html.div [ class "av-agent-card" ]
        (case p.me.agent of
            Just a ->
                [ Html.p [ class "av-agent-row" ]
                    [ Html.span [ class "av-agent-dot", classList [ ( "is-on", a.online ) ], A.attribute "aria-hidden" "true" ] []
                    , Html.span [ class "av-agent-name", id "av-agent-name" ] [ Html.text a.name ]
                    ]
                , Html.p [ class "av-agent-quiet", id "av-agent-online" ]
                    [ Html.text
                        (seen now a.online a.lastSeen
                            ++ " · owns "
                            ++ String.fromInt a.threads
                            ++ (if a.threads == 1 then
                                    " thread"

                                else
                                    " threads"
                               )
                        )
                    ]
                , routeView p.me.route
                , confirmOr model ConfirmRemoveMine "Remove your agent? Its token stops at once; its threads go to the main agent." (button "remove" "Remove my Claude" (Ask ConfirmRemoveMine) False)
                ]

            Nothing ->
                [ Html.p [ class "av-agent-quiet" ]
                    [ Html.text "Connect your own Claude: the threads you start are worked on your machine, and only the main agent ships." ]
                , if owner then
                    confirmOr model ConfirmAdd "Add an agent that works for you? Every owner is told. Its token is shown once, here." (button "add" "Add my Claude" (Ask ConfirmAdd) True)

                  else
                    case p.me.request of
                        Just r ->
                            if r.state == "approved" then
                                Html.div []
                                    [ Html.p [ class "av-agent-quiet" ]
                                        [ Html.text
                                            ("Approved"
                                                ++ (case r.decidedBy of
                                                        Just by ->
                                                            " by " ++ by.name

                                                        Nothing ->
                                                            ""
                                                   )
                                                ++ ". Your token is made when you show it, and shown once. The approval lasts a day."
                                            )
                                        ]
                                    , button "reveal" "Show my token" Reveal True
                                    ]

                            else
                                Html.p [ class "av-agent-quiet", id "av-agent-asked" ] [ Html.text "Asked: waiting for an owner." ]

                        Nothing ->
                            confirmOr model ConfirmAsk "Ask an owner for your own agent? Every owner is told." (button "ask" "Add my Claude" (Ask ConfirmAsk) True)
                ]
        )
    , Html.p [ class "av-agent-quiet av-agent-main", id "av-agent-main" ]
        [ Html.text ("Main agent: " ++ seen now p.deployer.online p.deployer.lastSeen) ]
    , if owner && p.requests /= [] then
        Html.div [ class "av-agent-list", id "av-agent-requests" ]
            (Html.h3 [ class "av-agent-sub" ] [ Html.text "Requests" ]
                :: List.map requestRow p.requests
            )

      else
        Html.text ""
    , if owner && List.any (\a -> Just a.id /= Maybe.map .id p.me.agent) p.agents then
        Html.div [ class "av-agent-list", id "av-agent-agents" ]
            (Html.h3 [ class "av-agent-sub" ] [ Html.text "Everyone's agents" ]
                :: (p.agents
                        |> List.filter (\a -> Just a.id /= Maybe.map .id p.me.agent)
                        |> List.map (agentRow now model)
                   )
            )

      else
        Html.text ""
    , case ( owner, model.telegram ) of
        ( True, Just tg ) ->
            Html.map TelegramMsg (Telegram.view tg)

        _ ->
            Html.text ""
    ]


confirmOr : Model -> Confirm -> String -> Html Msg -> Html Msg
confirmOr model c question idle =
    if model.confirm == Just c then
        Html.div [ class "av-agent-confirm", A.attribute "role" "group" ]
            [ Html.p [ class "av-agent-quiet" ] [ Html.text question ]
            , Html.div [ class "av-agent-actions" ]
                [ button "confirm" "Yes" (Go c) True
                , button "cancel" "Cancel" Cancel False
                ]
            ]

    else
        Html.div [ class "av-agent-actions" ]
            [ if model.busy then
                Html.span [ class "av-agent-quiet" ] [ Html.text "One moment..." ]

              else
                idle
            ]


routeView : String -> Html Msg
routeView current =
    let
        choice key label =
            Html.button
                [ A.type_ "button"
                , class "av-route"
                , classList [ ( "is-on", current == key ) ]
                , id ("av-route-" ++ key)
                , A.attribute "aria-pressed"
                    (if current == key then
                        "true"

                     else
                        "false"
                    )
                , E.onClick (SetRoute key)
                ]
                [ Html.text label ]
    in
    Html.div [ class "av-routes", A.attribute "role" "group", A.attribute "aria-label" "Where your new threads go" ]
        [ Html.p [ class "av-agent-sub" ] [ Html.text "Your new threads go to" ]
        , Html.div [ class "av-route-row" ]
            [ choice "auto" "Mine when online"
            , choice "mine" "Always mine"
            , choice "main" "The main agent"
            ]
        ]


{-| A request: waiting (Approve, Decline), or approved and not yet shown
by its member (Cancel: an approval lasts a day).
-}
requestRow : Request -> Html Msg
requestRow r =
    let
        who =
            Maybe.withDefault "Someone" (Maybe.map .name r.user)
    in
    if r.state == "approved" then
        Html.div [ class "av-agent-item" ]
            [ Html.span [ class "av-agent-who" ] [ Html.text (who ++ ": approved, not yet shown") ]
            , Html.span [ class "av-agent-actions" ]
                [ Html.button [ A.type_ "button", class "av-agent-btn", id ("av-req-cancel-" ++ String.fromInt r.id), E.onClick (CancelApproval r.id) ] [ Html.text "Cancel" ] ]
            ]

    else
        Html.div [ class "av-agent-item" ]
            [ Html.span [ class "av-agent-who" ] [ Html.text (who ++ " asks for an agent") ]
            , Html.span [ class "av-agent-actions" ]
                [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id ("av-req-approve-" ++ String.fromInt r.id), E.onClick (Decide r.id True) ] [ Html.text "Approve" ]
                , Html.button [ A.type_ "button", class "av-agent-btn", id ("av-req-decline-" ++ String.fromInt r.id), E.onClick (Decide r.id False) ] [ Html.text "Decline" ]
                ]
            ]


agentRow : Int -> Model -> Listed -> Html Msg
agentRow now model a =
    Html.div [ class "av-agent-item" ]
        [ Html.span [ class "av-agent-who" ]
            [ Html.text a.name
            , Html.span [ class "av-agent-quiet" ] [ Html.text (" · " ++ seen now a.online a.lastSeen) ]
            ]
        , if model.confirm == Just (ConfirmRemove a.id) then
            Html.span [ class "av-agent-actions" ]
                [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id ("av-agent-revoke-yes-" ++ String.fromInt a.id), E.onClick (Go (ConfirmRemove a.id)) ] [ Html.text "Remove" ]
                , Html.button [ A.type_ "button", class "av-agent-btn", E.onClick Cancel ] [ Html.text "Cancel" ]
                ]

          else
            Html.button [ A.type_ "button", class "av-agent-btn", id ("av-agent-revoke-" ++ String.fromInt a.id), E.onClick (Ask (ConfirmRemove a.id)) ] [ Html.text "Remove" ]
        ]


tokenView : Model -> { name : String, token : String } -> Html Msg
tokenView model t =
    let
        s =
            model.config.agentSetup
    in
    Html.div [ class "av-agent-token", id "av-agent-reveal-box", A.attribute "role" "region", A.attribute "aria-label" "Your agent's token" ]
        [ Html.p [ class "av-agent-warn" ]
            [ Html.text ("The token for " ++ t.name ++ ", shown once. Copy it now: leaving this page loses it, and it is never shown again.") ]
        , Html.div [ class "av-agent-token-row" ]
            [ Html.input [ A.readonly True, class "av-agent-token-input", id "av-agent-token", A.value t.token, A.attribute "aria-label" "Token" ] []
            , Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "av-agent-copy", E.onClick Copy ]
                [ Html.text
                    (if model.copied then
                        "Copied"

                     else
                        "Copy"
                    )
                ]
            ]
        , Html.ol [ class "av-agent-steps" ]
            [ Html.li [] [ Html.text ("Put it in " ++ s.envFile ++ " (mode 600) as " ++ s.tokenName ++ "=…") ]
            , Html.li [] [ Html.code [] [ Html.text (s.command ++ " whoami") ] ]
            , Html.li [] [ Html.code [] [ Html.text (s.command ++ " wait") ] ]
            ]
        , Html.button [ A.type_ "button", class "av-link-btn", id "av-agent-done", E.onClick Dismiss ] [ Html.text "Done: forget it" ]
        ]
