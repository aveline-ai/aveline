module Page.Invite exposing (Info, Model, Msg(..), Out(..), infoDecoder, init, invitedLine, update, view)

{-| An invite link's page (`/invite/<token>`). The server serves it only
for a valid link (anything else is the unknown page), with the
workspace's name and the reader's role there in `<meta name="invite">`;
a page reached inside the app asks `GET /papi/invites/<token>` for the
same. The page never joins on its own: a person presses Join.

  - Signed in, not a member: Join (`POST /papi/invites/<token>/accept`),
    then into the workspace.
  - Already a member: says so, with Open (the same door, which keeps
    their role and answers where the workspace is).
  - Signed out: the sign-in, with the link held (`invite` on the start,
    and no `next`). The answer's `next` is `/invite/continue`: the same
    page for the invite the session now carries, by no token (`GET
    /papi/invites/continue`, Join `POST /papi/invites/continue/accept`);
    a 404 there (the invite stopped, or this browser carries none) is the
    unknown page.

The token is never kept past this page: not in the sign-in's `next`, a
draft or storage.

-}

import Api
import Html exposing (Html)
import Html.Attributes as A exposing (class, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Session exposing (Place, Session)
import Ui.SignIn as SignIn


{-| What the link says: the workspace's name, and the reader's role there
(Nothing: not in it).
-}
type alias Info =
    { name : String, role : Maybe String }


infoDecoder : D.Decoder Info
infoDecoder =
    D.map2 Info
        (D.at [ "workspace", "name" ] D.string)
        (D.oneOf [ D.field "role" (D.nullable D.string), D.succeed Nothing ])


type Load
    = Loading
    | Ready Info
    | Gone


type alias Model =
    { token : String
    , info : Load
    , signIn : SignIn.Model
    , joining : Bool
    , error : Maybe String
    }


type Msg
    = GotInfo (Result Api.Error Info)
    | PressedJoin
    | Joined (Result Api.Error Place)
    | SignInMsg SignIn.Msg


type Out
    = NoOut
    | NotFound
    | Entered Place
    | SignedIn Session.User String
    | Renamed Session.User
    | Go String


init : Session -> String -> Maybe Info -> ( Model, Cmd Msg )
init session token known =
    let
        ( signIn, focus ) =
            SignIn.init { next = "/", email = "" }
    in
    ( { token = token
      , info = Maybe.map Ready known |> Maybe.withDefault Loading
      , signIn = SignIn.withInvite token signIn
      , joining = False
      , error = Nothing
      }
    , Cmd.batch
        [ case known of
            Just _ ->
                Cmd.none

            Nothing ->
                Api.get session ("/papi/invites/" ++ token) (D.field "invite" infoDecoder) GotInfo
        , if Session.isGuest session then
            Cmd.map SignInMsg focus

          else
            Cmd.none
        ]
    )


update : Session -> Msg -> Model -> ( Model, Cmd Msg, Out )
update session msg model =
    case msg of
        GotInfo (Ok info) ->
            ( { model | info = Ready info }, Cmd.none, NoOut )

        GotInfo (Err _) ->
            ( { model | info = Gone }, Cmd.none, NotFound )

        PressedJoin ->
            ( { model | joining = True, error = Nothing }
            , Api.post session ("/papi/invites/" ++ model.token ++ "/accept") (Enc.object []) (D.field "workspace" Session.placeDecoder) Joined
            , NoOut
            )

        Joined (Ok place) ->
            ( { model | joining = False }, Cmd.none, Entered place )

        Joined (Err e) ->
            if Api.errorCode e == "not_found" then
                ( { model | joining = False, info = Gone }, Cmd.none, NotFound )

            else
                ( { model | joining = False, error = Just (Api.errorMessage e) }, Cmd.none, NoOut )

        SignInMsg sub ->
            let
                ( signIn, cmd, out ) =
                    SignIn.update session sub model.signIn
            in
            case out of
                SignIn.Continue next ->
                    if next == "/invite/" ++ model.token then
                        -- Signed in here: the page itself is next (Join).
                        ( { model | signIn = SignIn.init { next = "/", email = "" } |> Tuple.first |> SignIn.withInvite model.token }, Cmd.none, NoOut )

                    else
                        ( { model | signIn = signIn }, Cmd.map SignInMsg cmd, Go next )

                _ ->
                    ( { model | signIn = signIn }
                    , Cmd.map SignInMsg cmd
                    , case out of
                        SignIn.NoOut ->
                            NoOut

                        SignIn.SignedIn user csrf ->
                            SignedIn user csrf

                        SignIn.Renamed user ->
                            Renamed user

                        SignIn.Continue next ->
                            Go next
                    )


view : Session -> Model -> Html Msg
view session model =
    case ( model.info, session.me ) of
        ( Ready info, Just me ) ->
            Html.section [ id "invite", class "av-section av-narrow" ]
                (Html.h1 [ class "av-h1", id "invite-title" ] [ Html.text ("Join " ++ info.name) ]
                    :: (if me.signedIn && not (SignIn.won model.signIn) then
                            signedInView info model

                        else
                            [ Html.p [ class "av-lede", id "invite-lede" ] [ Html.text (invitedLine session.signup info) ]
                            , Html.div [ class "av-sheet" ] [ Html.map SignInMsg (SignIn.view session model.signIn) ]
                            ]
                       )
                )

        _ ->
            Html.section [ id "invite", class "av-section av-narrow" ] []


{-| A signed-out holder of the link: they have been invited, to which
workspace (its name is all the link tells anyone: docs/identity.md,
"Invites"), and signing in is how they join. On a closed instance the
link lets in only people who already have an account here.
-}
invitedLine : Session.Signup -> Info -> String
invitedLine signup info =
    if SignIn.mayJoin signup True then
        "You've been invited to " ++ info.name ++ ". Sign in with your email to join it."

    else
        "You've been invited to " ++ info.name ++ ". Sign in with your account's email to join it."


signedInView : Info -> Model -> List (Html Msg)
signedInView info model =
    case info.role of
        Just role ->
            [ Html.p [ class "av-lede", id "invite-already" ]
                [ Html.text
                    ("You're already "
                        ++ (if role == "owner" then
                                "an owner"

                            else
                                "a member"
                           )
                        ++ " of "
                        ++ info.name
                        ++ "."
                    )
                ]
            , Html.button [ A.type_ "button", class "fm-btn", id "invite-open", A.disabled model.joining, E.onClick PressedJoin ] [ Html.text ("Open " ++ info.name) ]
            , errorLine model
            ]

        Nothing ->
            [ Html.p [ class "av-lede" ] [ Html.text "You'll join as a member: you can talk with its people and its agents, and read its docs." ]
            , Html.button [ A.type_ "button", class "fm-btn", id "invite-join", A.disabled model.joining, E.onClick PressedJoin ]
                [ Html.text
                    (if model.joining then
                        "Joining..."

                     else
                        "Join " ++ info.name
                    )
                ]
            , errorLine model
            ]


errorLine : Model -> Html msg
errorLine model =
    Html.p [ class "av-doc-error-line", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" model.error) ]
