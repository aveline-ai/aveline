module Ui.SignIn exposing
    ( Model
    , Msg(..)
    , Out(..)
    , init
    , lede
    , mayJoin
    , note
    , sentLine
    , update
    , view
    , win
    , withInvite
    , won
    )

{-| Signing in, the one way it is done everywhere: the account menu's Log
in (in a dialog, `Main`), the home page of a signed-out reader, and an
expired link's page (`Page.Login`). Every entry embeds this, so every
entry is the same flow in the same words. New or returning is the same
flow: whether an unknown address may become an account is the
instance's SIGNUP, which the answer never reveals.

The words follow the instance's sign-up mode (`Session.Signup`, from the
shell) and whether this browser holds an invite link, never the address:
every sentence here is the same for an address with an account and one
without (`mayJoin`, `lede`, `note`, `sentLine`; tests/SignInTest.elm).
An open instance (or an invite held where invites let people in) says
"new or returning, it's the same"; a private one says it is private, and
its "check your email" line says only that a mail goes if the address has
an account here, since for a stranger none does.

    an email  ->  POST /papi/auth/start {email, next, invite?}
              ->  "Check your email", a six-digit field right there
    six digits (typed or pasted: it goes the moment the sixth lands)
              ->  POST /papi/auth/code
              ->  the win: "You're in.", the username, CONTINUE

The mail also carries a link; opening it is `Page.Login`, which shares the
win (`win`) with this. A quiet "Send again" shows once there has been time
for the mail to arrive, and "Use a different email" goes back a step.

Every step keeps its boxes still: the error's line is always laid out
(empty until there is one), the busy words take the same full-width
button, and "Send again" has its place before it shows.

-}

import Api
import Api.Auth as Auth
import Html exposing (Html)
import Html.Attributes as Attr exposing (attribute, class, classList, id, type_)
import Html.Events exposing (onClick, onInput, onSubmit)
import Process
import Session exposing (Session)
import Task
import Ui.Focus as Focus
import Ui.Username as Username


type State
    = -- the email field
      Asking
      -- the start is in flight
    | Sending
      -- the mail is out: the code field
    | Sent
      -- the code is in flight
    | Checking
      -- signed in
    | Won Auth.SignedIn


type alias Model =
    { next : String -- where the browser was when it asked: a local path
    , invite : Maybe String -- the invite link this browser holds (the invite page's sign-in)
    , email : String
    , code : String
    , state : State
    , error : Maybe String
    , canResend : Bool -- time enough has passed for the mail to have come
    , resent : Bool -- a second mail went out
    , mail : Int -- which mail the resend timer is counting for
    , username : Maybe Username.Model -- on the win, for an account this sign-in made
    }


type Msg
    = EmailChanged String
    | SubmittedEmail
    | GotStart (Result Api.Error ())
    | CodeChanged String
    | SubmittedCode
    | GotCode (Result Api.Error Auth.SignedIn)
    | ResendReady Int
    | PressedResend
    | PressedDifferentEmail
    | PressedContinue
    | UsernameMsg Username.Msg
    | Focused


{-| What the entry does about it: nothing, take note of a sign-in (the
account and the fresh session's CSRF token) or of a rename on its win, or
go on from the win to where the browser was.
-}
type Out
    = NoOut
    | SignedIn Session.User String
    | Renamed Session.User
    | Continue String


codeLength : Int
codeLength =
    6


{-| How long before "Didn't get it? Send again" shows.
-}
resendAfterMs : Float
resendAfterMs =
    30000


emailId : String
emailId =
    "signin-email"


codeId : String
codeId =
    "signin-code"


init : { next : String, email : String } -> ( Model, Cmd Msg )
init config =
    ( { next = config.next
      , invite = Nothing
      , email = config.email
      , code = ""
      , state = Asking
      , error = Nothing
      , canResend = False
      , resent = False
      , mail = 0
      , username = Nothing
      }
    , Focus.after emailId Focused
    )


{-| The invite page's sign-in: the link this browser holds goes with the
start (`invite`), so an instance that lets only invited people in lets
this one.
-}
withInvite : String -> Model -> Model
withInvite token model =
    { model | invite = Just token }



-- UPDATE


update : Session -> Msg -> Model -> ( Model, Cmd Msg, Out )
update session msg model =
    case msg of
        EmailChanged email ->
            ( { model | email = email, error = Nothing }, Cmd.none, NoOut )

        SubmittedEmail ->
            if String.trim model.email == "" then
                ( { model | error = Just "Type your email address first." }, Cmd.none, NoOut )

            else if model.state == Asking then
                ( { model | state = Sending, error = Nothing }, send session model, NoOut )

            else
                ( model, Cmd.none, NoOut )

        GotStart (Ok ()) ->
            let
                mail =
                    model.mail + 1
            in
            ( { model | state = Sent, code = "", error = Nothing, canResend = False, mail = mail }
            , Cmd.batch
                [ Process.sleep resendAfterMs |> Task.perform (\_ -> ResendReady mail)
                , Focus.after codeId Focused
                ]
            , NoOut
            )

        GotStart (Err error) ->
            if model.state == Sending then
                ( { model | state = Asking, error = Just (Api.errorMessage error) }, Cmd.none, NoOut )

            else
                -- A resend that failed: the code field stays, and says so.
                ( { model | error = Just (Api.errorMessage error), canResend = True }, Cmd.none, NoOut )

        CodeChanged raw ->
            let
                code =
                    raw |> String.filter Char.isDigit |> String.left codeLength

                typed =
                    { model | code = code, error = Nothing }
            in
            -- The sixth digit is the submit: nothing else to press.
            if String.length code == codeLength && model.state == Sent then
                check session typed

            else
                ( typed, Cmd.none, NoOut )

        SubmittedCode ->
            if String.length model.code == codeLength && model.state == Sent then
                check session model

            else
                ( { model | error = Just "The code is six digits." }, Cmd.none, NoOut )

        GotCode (Ok signedIn) ->
            ( { model | state = Won signedIn, error = Nothing, username = Username.init signedIn }
            , Focus.after "signin-continue" Focused
            , SignedIn signedIn.user signedIn.csrf
            )

        GotCode (Err error) ->
            ( { model | state = Sent, code = "", error = Just (Api.errorMessage error) }
            , Focus.after codeId Focused
            , NoOut
            )

        ResendReady mail ->
            if mail == model.mail && model.state == Sent then
                ( { model | canResend = True }, Cmd.none, NoOut )

            else
                ( model, Cmd.none, NoOut )

        PressedResend ->
            if model.state == Sent && model.canResend then
                ( { model | canResend = False, resent = True, error = Nothing }, send session model, NoOut )

            else
                ( model, Cmd.none, NoOut )

        PressedDifferentEmail ->
            ( { model | state = Asking, code = "", error = Nothing, canResend = False, resent = False, mail = model.mail + 1 }
            , Focus.after emailId Focused
            , NoOut
            )

        PressedContinue ->
            case model.state of
                Won signedIn ->
                    ( model, Cmd.none, Continue signedIn.next )

                _ ->
                    ( model, Cmd.none, NoOut )

        UsernameMsg sub ->
            case model.username of
                Just username ->
                    let
                        ( named, cmd, renamed ) =
                            Username.update session sub username
                    in
                    ( { model | username = Just named }
                    , Cmd.map UsernameMsg cmd
                    , case renamed of
                        -- The entry takes the account again, so the menu
                        -- shows the new name at once.
                        Just user ->
                            Renamed user

                        Nothing ->
                            NoOut
                    )

                Nothing ->
                    ( model, Cmd.none, NoOut )

        Focused ->
            ( model, Cmd.none, NoOut )


{-| Whether this flow has signed someone in and is showing its win (the
page that embeds it keeps it on screen until Continue).
-}
won : Model -> Bool
won model =
    case model.state of
        Won _ ->
            True

        _ ->
            False


send : Session -> Model -> Cmd Msg
send session model =
    Auth.start session { email = String.trim model.email, next = model.next, invite = model.invite } GotStart


check : Session -> Model -> ( Model, Cmd Msg, Out )
check session model =
    ( { model | state = Checking, error = Nothing }
    , Auth.withCode session { email = String.trim model.email, code = model.code } GotCode
    , NoOut
    )



-- WORDS


{-| Whether a sign-in from here may make an account, as far as the words
go: the instance is open, or it lets invited people in and this browser
holds an invite link. The server decides for real
(`Aveline.SignIn.SignupMode.may_create?/2`), and answers the same either way.
-}
mayJoin : Session.Signup -> Bool -> Bool
mayJoin signup invited =
    case signup of
        Session.SignupOpen ->
            True

        Session.SignupInvite ->
            invited

        Session.SignupClosed ->
            False


{-| The home page's line over the sign-in, for a signed-out reader: what
this instance is, and for a private one, how people get in.
-}
lede : Session.Signup -> String
lede signup =
    case signup of
        Session.SignupOpen ->
            "Aveline: where a project's people and its agents work together."

        Session.SignupInvite ->
            "This Aveline is private: people join by an owner's invite link."

        Session.SignupClosed ->
            "This Aveline is private: its operator makes the accounts."


{-| The line under the email field.
-}
note : Session.Signup -> Bool -> String
note signup invited =
    if mayJoin signup invited then
        "New or returning, it's the same: we email you a link and a code. No password."

    else
        "Sign in with your email: we send a link and a code, no password."


{-| "Check your email"'s line, the address and whether this is a second
mail aside. Where a stranger gets no mail (a private instance, no invite
held), it says so for everyone alike: a mail goes if the address has an
account here.
-}
sentLine : Session.Signup -> Bool -> { resent : Bool } -> { before : String, after : String }
sentLine signup invited { resent } =
    let
        again =
            if resent then
                " again"

            else
                ""
    in
    if mayJoin signup invited then
        { before = "We sent a link and a code to ", after = again ++ "." }

    else
        { before = "If ", after = " has an account here, a link and a code are on their way" ++ again ++ "." }



-- VIEW


view : Session -> Model -> Html Msg
view session model =
    Html.div [ id "signin", class "si" ]
        (case model.state of
            Asking ->
                asking session.signup model False

            Sending ->
                asking session.signup model True

            Sent ->
                sent session.signup model False

            Checking ->
                sent session.signup model True

            Won _ ->
                [ win
                    { username = model.username |> Maybe.map (Username.view >> Html.map UsernameMsg) }
                    (Html.button
                        [ type_ "button"
                        , id "signin-continue"
                        , class "fm-btn fm-btn-wide"
                        , onClick PressedContinue
                        ]
                        [ Html.text "Continue" ]
                    )
                ]
        )


{-| Over the email field: what this door is for, in a line.
-}
headline : Html msg
headline =
    Html.p [ id "signin-headline", class "si-title" ] [ Html.text "Sign in to Aveline" ]


asking : Session.Signup -> Model -> Bool -> List (Html Msg)
asking signup model busy =
    [ headline
    , Html.form [ id "signin-form", class "si-form", onSubmit SubmittedEmail ]
        [ Html.label [ class "sr-only", Attr.for emailId ] [ Html.text "Your email" ]
        , Html.input
            [ type_ "email"
            , id emailId
            , Attr.name "email"
            , Attr.value model.email
            , Attr.placeholder "you@example.com"
            , attribute "autocomplete" "email"
            , attribute "autocapitalize" "off"
            , attribute "spellcheck" "false"
            , attribute "inputmode" "email"
            , Attr.disabled busy
            , class "fm-field"
            , onInput EmailChanged
            ]
            []
        , errorLine model.error
        , Html.button
            [ type_ "submit", id "signin-send", Attr.disabled busy, class "fm-btn fm-btn-wide" ]
            [ Html.text
                (if busy then
                    "Sending…"

                 else
                    "Email me a link"
                )
            ]
        ]
    , Html.p [ id "signin-same", class "si-note si-same" ]
        [ Html.text (note signup (model.invite /= Nothing)) ]
    ]


sent : Session.Signup -> Model -> Bool -> List (Html Msg)
sent signup model busy =
    let
        line =
            sentLine signup (model.invite /= Nothing) { resent = model.resent }
    in
    [ Html.p [ class "si-title" ] [ Html.text "Check your email" ]
    , Html.p [ id "signin-sent", class "si-note si-sent" ]
        [ Html.text line.before
        , Html.span [ class "si-address" ] [ Html.text (String.trim model.email) ]
        , Html.text line.after
        ]
    , Html.form [ class "si-form", onSubmit SubmittedCode ]
        [ Html.label [ class "sr-only", Attr.for codeId ] [ Html.text "The six-digit code" ]
        , Html.input
            [ type_ "text"
            , id codeId
            , Attr.name "code"
            , Attr.value model.code
            , Attr.placeholder "000000"
            , attribute "inputmode" "numeric"
            , attribute "autocomplete" "one-time-code"
            , attribute "pattern" "[0-9]*"
            , Attr.maxlength 12
            , Attr.disabled busy
            , class "fm-field si-code"
            , onInput CodeChanged
            ]
            []
        , if busy then
            Html.p [ id "signin-checking", class "fm-error fm-status" ] [ Html.text "Checking…" ]

          else
            errorLine model.error
        ]
    , Html.div [ class "si-links" ]
        [ Html.button
            [ type_ "button", id "signin-different", class "fm-link", onClick PressedDifferentEmail ]
            [ Html.text "Use a different email" ]
        , Html.button
            [ type_ "button"
            , id "signin-resend"
            , class "fm-link"
            , classList [ ( "is-waiting", not model.canResend ) ]
            , Attr.disabled (not model.canResend)
            , attribute "aria-hidden" (boolWord (not model.canResend))
            , onClick PressedResend
            ]
            [ Html.text "Send again" ]
        ]
    ]


{-| The line under a field: always laid out, empty until there is
something to say, so nothing under it moves when a refusal lands.
-}
errorLine : Maybe String -> Html msg
errorLine error =
    Html.p
        [ id "signin-error"
        , class "fm-error"
        , classList [ ( "is-empty", error == Nothing ) ]
        , attribute "role" "alert"
        ]
        [ Html.text (Maybe.withDefault "" error) ]


{-| The win: "You're in.", the username a new account was given, and the
way on. Shared with the page a mailed link opens (`Page.Login`).
-}
win : { username : Maybe (Html msg) } -> Html msg -> Html msg
win config continue =
    Html.div [ id "signin-win", class "si-win" ]
        [ Html.p [ class "si-win-title" ] [ Html.text "You're in." ]
        , Maybe.withDefault (Html.text "") config.username
        , continue
        ]


boolWord : Bool -> String
boolWord b =
    if b then
        "true"

    else
        "false"
