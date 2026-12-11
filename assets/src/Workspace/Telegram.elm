module Workspace.Telegram exposing
    ( Load(..)
    , Model
    , Msg(..)
    , Status
    , init
    , statusDecoder
    , update
    , view
    )

{-| An owner's Telegram (docs/workspace.md, "Telegram"), a card in "My
agent" (`Workspace.AgentPanel`), drawn for an owner only.

The owner pastes their own bot's token and presses Connect; the server
asks Telegram who the bot is and answers a pairing code. The card shows
the code and says to send it to the bot in a private chat (or to open the
bot by its link, which sends it). It then checks on its own every few
seconds for a minute, and on Check; once the server finds the code, the
chat is bound and a test message goes there. From then on: a switch for
delivery (off without forgetting), a switch for the bell's excerpt, and
Remove. The token is typed into a password field and leaves the model the
moment it is sent; the server never answers it back.

Nothing moves as the card changes state within one step: the status line
under it always holds its line, buttons keep their labels while busy (they
are disabled instead), and the switches are of fixed size.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Json.Decode as D exposing (Decoder)
import Json.Encode as Encode
import Process
import Task
import Workspace.Config exposing (Config)
import Workspace.Http as Api


type alias Status =
    { available : Bool
    , state : String
    , bot : Maybe String
    , enabled : Bool
    , excerpt : Bool
    , problem : Maybe String
    , codeExpires : Maybe Int
    }


type Load
    = Loading
    | Failed
    | Ready Status


type alias Model =
    { config : Config
    , load : Load
    , input : String
    , code : Maybe String
    , busy : Bool
    , error : Maybe String
    , note : Maybe String
    , round : Int
    , tries : Int
    , confirmRemove : Bool
    }


type Msg
    = Got (Result Api.Error Status)
    | Retry
    | Input String
    | Connect
    | Coded (Result Api.Error ( Status, String ))
    | NewCode
    | Check
    | Tick Int
    | Checked Bool (Result Api.Error ( Status, Bool ))
    | SetEnabled Bool
    | SetExcerpt Bool
    | Saved (Result Api.Error Status)
    | AskRemove
    | CancelRemove
    | Remove


{-| Checks on its own after a code is shown: this many, this far apart (a
minute in all), then only on Check.
-}
autoTries : Int
autoTries =
    15


autoEveryMs : Float
autoEveryMs =
    4000


init : Config -> ( Model, Cmd Msg )
init config =
    ( { config = config
      , load = Loading
      , input = ""
      , code = Nothing
      , busy = False
      , error = Nothing
      , note = Nothing
      , round = 0
      , tries = 0
      , confirmRemove = False
      }
    , Api.get config (config.apiBase ++ "/telegram") (D.field "telegram" statusDecoder) Got
    )


statusDecoder : Decoder Status
statusDecoder =
    D.map7 Status
        (D.field "available" D.bool)
        (D.field "state" D.string)
        (D.field "bot" (D.nullable D.string))
        (D.field "enabled" D.bool)
        (D.field "excerpt" D.bool)
        (D.field "problem" (D.nullable D.string))
        (D.field "code_expires_ms" (D.nullable D.int))


coded : Decoder ( Status, String )
coded =
    D.map2 Tuple.pair (D.field "telegram" statusDecoder) (D.field "code" D.string)


found : Decoder ( Status, Bool )
found =
    D.map2 Tuple.pair (D.field "telegram" statusDecoder) (D.field "found" D.bool)


post : Model -> String -> Encode.Value -> Decoder a -> (Result Api.Error a -> Msg) -> Cmd Msg
post model path body decoder toMsg =
    Api.post model.config (model.config.apiBase ++ "/telegram" ++ path) body decoder toMsg


tick : Int -> Cmd Msg
tick round =
    Process.sleep autoEveryMs |> Task.perform (\_ -> Tick round)


status : Model -> Maybe Status
status model =
    case model.load of
        Ready s ->
            Just s

        _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Got (Ok s) ->
            ( { model | load = Ready s }, Cmd.none )

        Got (Err _) ->
            ( { model | load = Failed }, Cmd.none )

        Retry ->
            let
                ( fresh, cmd ) =
                    init model.config
            in
            ( fresh, cmd )

        Input s ->
            ( { model | input = s }, Cmd.none )

        Connect ->
            if String.trim model.input == "" || model.busy then
                ( model, Cmd.none )

            else
                ( { model | busy = True, error = Nothing, note = Nothing }
                , post model "/token" (Encode.object [ ( "token", Encode.string (String.trim model.input) ) ]) coded Coded
                )

        Coded (Ok ( s, code )) ->
            -- The token leaves the model as soon as the server has it.
            ( { model
                | load = Ready s
                , input = ""
                , code = Just code
                , busy = False
                , error = Nothing
                , note = Just "Watching for the code..."
                , round = model.round + 1
                , tries = autoTries
              }
            , tick (model.round + 1)
            )

        Coded (Err e) ->
            ( { model | busy = False, error = Just (Api.errorMessage e), note = Nothing }, Cmd.none )

        NewCode ->
            ( { model | busy = True, error = Nothing }, post model "/code" (Encode.object []) coded Coded )

        Check ->
            ( { model | busy = True, error = Nothing }, post model "/check" (Encode.object []) found (Checked False) )

        Tick r ->
            if r == model.round && model.tries > 0 && not model.busy && Maybe.map .state (status model) == Just "pairing" then
                ( { model | tries = model.tries - 1 }, post model "/check" (Encode.object []) found (Checked True) )

            else if r == model.round && model.tries > 0 && model.busy then
                ( model, tick r )

            else
                ( model, Cmd.none )

        Checked auto (Ok ( s, True )) ->
            ( { model | load = Ready s, code = Nothing, busy = busyAfter auto model, tries = 0, note = Just "Paired: a test message is on its way.", error = Nothing }
            , Cmd.none
            )

        Checked auto (Ok ( s, False )) ->
            let
                more =
                    model.tries > 0
            in
            ( { model
                | load = Ready s
                , busy = busyAfter auto model
                , note =
                    Just
                        (if more then
                            "Watching for the code..."

                         else
                            "Not seen yet. Send the code, then press Check."
                        )
              }
            , if more && auto then
                tick model.round

              else
                Cmd.none
            )

        Checked auto (Err e) ->
            ( { model | busy = busyAfter auto model, tries = 0, note = Nothing, error = Just (Api.errorMessage e) }, Cmd.none )

        SetEnabled on ->
            switch model (\s -> { s | enabled = on })

        SetExcerpt on ->
            switch model (\s -> { s | excerpt = on })

        Saved (Ok s) ->
            ( { model | load = Ready s, busy = False, confirmRemove = False }, Cmd.none )

        Saved (Err e) ->
            ( { model | busy = False, error = Just (Api.errorMessage e) }
            , Api.get model.config (model.config.apiBase ++ "/telegram") (D.field "telegram" statusDecoder) Got
            )

        AskRemove ->
            ( { model | confirmRemove = True, error = Nothing }, Cmd.none )

        CancelRemove ->
            ( { model | confirmRemove = False }, Cmd.none )

        Remove ->
            ( { model | busy = True, code = Nothing, tries = 0, note = Nothing, round = model.round + 1 }
            , post model "/remove" (Encode.object []) (D.field "telegram" statusDecoder) Saved
            )


{-| An automatic check does not hold the buttons: only the reader's own act does.
-}
busyAfter : Bool -> Model -> Bool
busyAfter auto model =
    if auto then
        model.busy

    else
        False


switch : Model -> (Status -> Status) -> ( Model, Cmd Msg )
switch model change =
    case model.load of
        Ready s ->
            let
                next =
                    change s
            in
            ( { model | load = Ready next, busy = True, error = Nothing }
            , post model
                "/settings"
                (Encode.object [ ( "enabled", Encode.bool next.enabled ), ( "excerpt", Encode.bool next.excerpt ) ])
                (D.field "telegram" statusDecoder)
                Saved
            )

        _ ->
            ( model, Cmd.none )



-- VIEW


view : Model -> Html Msg
view model =
    Html.div [ class "av-agent-card av-tg", id "av-tg", A.attribute "role" "group", A.attribute "aria-labelledby" "av-tg-h" ]
        (Html.h3 [ class "av-agent-sub", id "av-tg-h" ] [ Html.text "Telegram" ]
            :: (case model.load of
                    Loading ->
                        [ Html.div [ class "av-skel" ] [] ]

                    Failed ->
                        [ Html.p [ class "av-agent-quiet" ] [ Html.text "Couldn't load Telegram." ]
                        , Html.button [ A.type_ "button", class "av-link-btn", E.onClick Retry ] [ Html.text "Retry" ]
                        ]

                    Ready s ->
                        if not s.available then
                            [ Html.p [ class "av-agent-quiet", id "av-tg-off" ] [ Html.text "Telegram is not set up on this server." ] ]

                        else
                            ready model s ++ [ statusLine model ]
               )
        )


{-| The one line under the card: an error, else a note, else nothing, always
one line high.
-}
statusLine : Model -> Html Msg
statusLine model =
    case model.error of
        Just e ->
            Html.p [ class "av-tg-status is-error", id "av-tg-status", A.attribute "role" "alert" ] [ Html.text e ]

        Nothing ->
            Html.p [ class "av-tg-status", id "av-tg-status", A.attribute "aria-live" "polite" ]
                [ Html.text (Maybe.withDefault "" model.note) ]


btn : String -> String -> Msg -> Bool -> Model -> Html Msg
btn key label msg primary model =
    Html.button
        [ A.type_ "button"
        , class "av-agent-btn"
        , classList [ ( "is-primary", primary ) ]
        , id ("av-tg-" ++ key)
        , A.disabled model.busy
        , E.onClick msg
        ]
        [ Html.text label ]


botName : Status -> String
botName s =
    Maybe.withDefault "your bot" s.bot


ready : Model -> Status -> List (Html Msg)
ready model s =
    case s.state of
        "none" ->
            [ Html.p [ class "av-agent-quiet" ]
                [ Html.text "Get your bell on Telegram too, from a bot of your own: make one with @BotFather, then paste the token it gives you. Only you see this." ]
            , Html.form [ class "av-tg-row", E.onSubmit Connect ]
                [ Html.input
                    [ A.type_ "password"
                    , class "av-tg-input"
                    , id "av-tg-token"
                    , A.placeholder "123456789:AA..."
                    , A.attribute "aria-label" "Your bot's token"
                    , A.attribute "autocomplete" "off"
                    , A.attribute "spellcheck" "false"
                    , A.value model.input
                    , E.onInput Input
                    ]
                    []
                , Html.button
                    [ A.type_ "submit", class "av-agent-btn is-primary", id "av-tg-connect", A.disabled model.busy ]
                    [ Html.text "Connect" ]
                ]
            ]

        "pairing" ->
            [ Html.p [ class "av-agent-row" ]
                [ Html.span [ class "av-agent-dot", A.attribute "aria-hidden" "true" ] []
                , Html.span [ class "av-agent-name", id "av-tg-bot" ] [ Html.text (botName s) ]
                , Html.span [ class "av-agent-quiet" ] [ Html.text "· not paired yet" ]
                ]
            , problemLine s
            , case model.code of
                Just code ->
                    Html.div [ class "av-tg-pair" ]
                        [ Html.p [ class "av-agent-quiet" ]
                            [ Html.text ("Send this code to " ++ botName s ++ " in a private chat (it lasts 15 minutes):") ]
                        , Html.div [ class "av-tg-row" ]
                            [ Html.code [ class "av-tg-code", id "av-tg-code" ] [ Html.text code ]
                            , case s.bot of
                                Just bot ->
                                    Html.a
                                        [ class "av-agent-btn av-tg-open"
                                        , id "av-tg-open"
                                        , A.href ("https://t.me/" ++ String.dropLeft 1 bot ++ "?start=" ++ code)
                                        , A.target "_blank"
                                        , A.rel "noopener noreferrer"
                                        ]
                                        [ Html.text "Open the bot" ]

                                Nothing ->
                                    Html.text ""
                            ]
                        , Html.div [ class "av-agent-actions" ]
                            [ btn "check" "Check" Check True model
                            , btn "newcode" "New code" NewCode False model
                            , removeControl model
                            ]
                        ]

                Nothing ->
                    Html.div [ class "av-agent-actions" ]
                        [ btn "newcode" "Make a pairing code" NewCode True model
                        , removeControl model
                        ]
            ]

        _ ->
            [ Html.p [ class "av-agent-row" ]
                [ Html.span [ class "av-agent-dot", classList [ ( "is-on", s.enabled && s.problem == Nothing ) ], A.attribute "aria-hidden" "true" ] []
                , Html.span [ class "av-agent-name", id "av-tg-bot" ] [ Html.text (botName s) ]
                , Html.span [ class "av-agent-quiet", id "av-tg-state" ]
                    [ Html.text
                        (if s.enabled then
                            "· connected"

                         else
                            "· connected, off"
                        )
                    ]
                ]
            , problemLine s
            , toggle "enabled" "Send my bell here" s.enabled SetEnabled model
            , toggle "excerpt" "Include an excerpt" s.excerpt SetExcerpt model
            , Html.p [ class "av-agent-quiet" ]
                [ Html.text "Each message says who wrote and in which thread, with its link; an excerpt adds the bell's first words. Never a card's body." ]
            , Html.div [ class "av-agent-actions" ] [ removeControl model ]
            ]


problemLine : Status -> Html Msg
problemLine s =
    case s.problem of
        Just "refused" ->
            Html.p [ class "av-agent-error", id "av-tg-problem" ]
                [ Html.text "Telegram refused a message (the token revoked, or the bot blocked), so delivery turned off. Turn it on to try again." ]

        Just "unreadable" ->
            Html.p [ class "av-agent-error", id "av-tg-problem" ]
                [ Html.text "This bot's token can no longer be read here: remove it and connect it again." ]

        _ ->
            Html.text ""


toggle : String -> String -> Bool -> (Bool -> Msg) -> Model -> Html Msg
toggle key label on toMsg model =
    Html.button
        [ A.type_ "button"
        , class "av-tg-toggle"
        , id ("av-tg-" ++ key)
        , A.attribute "role" "switch"
        , A.attribute "aria-checked"
            (if on then
                "true"

             else
                "false"
            )
        , A.disabled model.busy
        , E.onClick (toMsg (not on))
        ]
        [ Html.span [ class "av-tg-track", classList [ ( "is-on", on ) ], A.attribute "aria-hidden" "true" ]
            [ Html.span [ class "av-tg-knob" ] [] ]
        , Html.span [ class "av-tg-label" ] [ Html.text label ]
        ]


removeControl : Model -> Html Msg
removeControl model =
    if model.confirmRemove then
        Html.span [ class "av-agent-actions av-tg-confirm" ]
            [ Html.span [ class "av-agent-quiet" ] [ Html.text "Forget the bot and its chat?" ]
            , btn "remove-yes" "Remove" Remove True model
            , btn "remove-no" "Cancel" CancelRemove False model
            ]

    else
        btn "remove" "Remove" AskRemove False model
