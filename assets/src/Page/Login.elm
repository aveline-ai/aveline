module Page.Login exposing (Model, Msg, Out(..), init, update, view)

{-| `/login/<token>` -- the page a mailed sign-in link opens.

The server has already read the token and put what it found in the page's
flags (`<meta name="login">`); it has written nothing. So there are three
things to draw:

  - **confirm** -- "Log in as you@example.com", with one button. Pressing it
    POSTs the token to `/papi/auth/link`, which is the only thing that
    spends it: a GET must not sign anyone in, or a mail scanner would spend
    the link before the reader saw it. Under it, for the mail read on a
    phone while the page is on a laptop: the code in the same mail signs
    the laptop in instead.
  - **the win** -- "You're in.", the username a new account was given, and
    CONTINUE back to where the reader was (`next`, a local path).
  - **expired** -- the link is past its fifteen minutes, or has been used.
    The sign-in itself is right there, with the address filled in when the
    page knows it: one press sends a fresh mail.

-}

import Api
import Api.Auth as Auth
import Html exposing (Html)
import Html.Attributes as Attr exposing (class, classList, id)
import Html.Events exposing (onClick)
import Json.Decode as D exposing (Decoder)
import Session exposing (Session)
import Ui.SignIn as SignIn
import Ui.Username as Username


type State
    = -- a live token, for this address, waiting for the button
      Confirm String
      -- the POST is in flight
    | Signing String
      -- signed in
    | Done
      -- nothing to spend: expired, already used, or never a token at all
    | Expired


type alias Model =
    { token : String
    , state : State
    , next : String
    , signIn : SignIn.Model -- the fresh mail an expired link offers
    , error : Maybe String -- the press did not go through, and spent nothing
    , username : Maybe Username.Model -- on the win, for an account this sign-in made
    }


type Msg
    = PressedLogIn
    | GotLink (Result Api.Error Auth.SignedIn)
    | SignInMsg SignIn.Msg
    | UsernameMsg Username.Msg


{-| A sign-in went through (the account, and the fresh session's CSRF
token), or its account was renamed: the shell takes the account at its
word. `Go` is CONTINUE from the expired page's own
sign-in.
-}
type Out
    = NoOut
    | SignedIn Session.User String
    | Renamed Session.User
    | Go String


{-| What the shell page carried. Anything unreadable is an expired link,
which is the safe thing to say.
-}
flagsDecoder : Decoder { state : String, email : String, next : String }
flagsDecoder =
    D.map3 (\s e n -> { state = s, email = e, next = n })
        (D.oneOf [ D.field "state" D.string, D.succeed "expired" ])
        (D.oneOf [ D.field "email" D.string, D.succeed "" ])
        (D.oneOf [ D.field "next" D.string, D.succeed "/" ])


init : { token : String, flags : Maybe String } -> ( Model, Cmd Msg )
init config =
    let
        flags =
            config.flags
                |> Maybe.andThen (D.decodeString flagsDecoder >> Result.toMaybe)
                |> Maybe.withDefault { state = "expired", email = "", next = "/" }

        ( signIn, _ ) =
            SignIn.init { next = flags.next, email = flags.email }
    in
    ( { token = config.token
      , state =
            if flags.state == "confirm" && flags.email /= "" then
                Confirm flags.email

            else
                Expired
      , next = flags.next
      , signIn = signIn
      , error = Nothing
      , username = Nothing
      }
    , Cmd.none
    )


update : Session -> Msg -> Model -> ( Model, Cmd Msg, Out )
update session msg model =
    case msg of
        PressedLogIn ->
            case model.state of
                Confirm email ->
                    ( { model | state = Signing email, error = Nothing }
                    , Auth.withLink session model.token GotLink
                    , NoOut
                    )

                _ ->
                    ( model, Cmd.none, NoOut )

        GotLink (Ok result) ->
            ( { model | state = Done, next = result.next, username = Username.init result }
            , Cmd.none
            , SignedIn result.user result.csrf
            )

        -- Anything but the server's refusal (a lost connection, a 500) has
        -- spent nothing: say so, and the button is there to press again.
        GotLink (Err error) ->
            case ( Api.errorCode error == "validation_failed", model.state ) of
                ( False, Signing address ) ->
                    ( { model | state = Confirm address, error = Just (Api.errorMessage error) }, Cmd.none, NoOut )

                _ ->
                    ( { model | state = Expired, error = Nothing }, Cmd.none, NoOut )

        SignInMsg sub ->
            let
                ( signIn, cmd, out ) =
                    SignIn.update session sub model.signIn
            in
            ( { model | signIn = signIn }
            , Cmd.map SignInMsg cmd
            , case out of
                SignIn.SignedIn user csrf ->
                    SignedIn user csrf

                SignIn.Renamed user ->
                    Renamed user

                SignIn.Continue next ->
                    Go next

                SignIn.NoOut ->
                    NoOut
            )

        UsernameMsg sub ->
            case model.username of
                Just username ->
                    let
                        ( named, cmd, renamed ) =
                            Username.update session sub username
                    in
                    ( { model | username = Just named }
                    , Cmd.map UsernameMsg cmd
                    , Maybe.map Renamed renamed |> Maybe.withDefault NoOut
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )


view : Session -> Model -> Html Msg
view session model =
    Html.section [ id "login", class "lg" ]
        (case model.state of
            Confirm email ->
                confirm email False model.error

            Signing email ->
                confirm email True Nothing

            Done ->
                [ SignIn.win
                    { username = model.username |> Maybe.map (Username.view >> Html.map UsernameMsg) }
                    (Html.a [ Attr.href model.next, id "login-continue", class "fm-btn fm-btn-wide" ]
                        [ Html.text "Continue" ]
                    )
                ]

            Expired ->
                [ Html.p [ class "dlg-eyebrow" ] [ Html.text "LOG IN" ]
                , Html.p [ id "login-expired", class "si-note lg-expired" ]
                    [ Html.text "That link has expired. We'll send a fresh one." ]
                , Html.map SignInMsg (SignIn.view session model.signIn)
                ]
        )


confirm : String -> Bool -> Maybe String -> List (Html Msg)
confirm email busy error =
    [ Html.p [ class "dlg-eyebrow" ] [ Html.text "LOG IN" ]
    , Html.p [ class "si-title lg-as" ]
        [ Html.text "Log in as "
        , Html.span [ id "login-email", class "si-address" ] [ Html.text email ]
        ]
    , Html.button
        [ Attr.type_ "button"
        , id "login-confirm"
        , Attr.disabled busy
        , class "fm-btn fm-btn-wide"
        , onClick PressedLogIn
        ]
        [ Html.text
            (if busy then
                "Logging in…"

             else
                "Log in"
            )
        ]
    , Html.p
        [ id "login-error"
        , class "fm-error"
        , classList [ ( "is-empty", error == Nothing ) ]
        , Attr.attribute "role" "alert"
        ]
        [ Html.text (Maybe.withDefault "" error) ]
    , Html.p [ class "si-note" ]
        [ Html.text "Opened this on another device? Type the code from the mail there instead." ]
    ]
