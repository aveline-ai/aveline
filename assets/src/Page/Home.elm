module Page.Home exposing (Model, Msg, Out(..), init, update, view)

{-| `/`: an account's workspaces (or the invitation to make the first),
and for a stranger, signing in, right on the page. Each workspace's card
carries its logo and one quiet control: make it the reader's default (the
workspace a fresh load of `/` opens), or, on the default, stop. The
control's box is one fixed width whatever it says.
-}

import Api
import Api.Workspaces
import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, disabled, href, id, type_)
import Html.Events exposing (onClick)
import Session exposing (Place, Session)
import Ui.Logo as Logo
import Ui.SignIn as SignIn


type alias Model =
    { signIn : SignIn.Model

    -- one plain line from where the reader came (a workspace they are no
    -- longer in), shown above the page
    , notice : Maybe String

    -- the default workspace: a change on its way, or why it was refused
    , settingDefault : Bool
    , defaultError : Maybe String
    }


type Msg
    = SignInMsg SignIn.Msg
      -- make this workspace the default (Nothing: none)
    | PressedDefault (Maybe String)
    | GotDefault (Result Api.Error (List Place))


type Out
    = NoOut
    | SignedIn Session.User String
    | Renamed Session.User
    | Go String
      -- the reader's workspaces as the server says them now (a default set or cleared)
    | Places (List Place)


init : Session -> Maybe String -> ( Model, Cmd Msg )
init session notice =
    let
        ( signIn, focus ) =
            SignIn.init { next = "/", email = "" }
    in
    ( { signIn = signIn, notice = notice, settingDefault = False, defaultError = Nothing }
    , if Session.isGuest session then
        Cmd.map SignInMsg focus

      else
        Cmd.none
    )


update : Session -> Msg -> Model -> ( Model, Cmd Msg, Out )
update session msg model =
    case msg of
        SignInMsg sub ->
            let
                ( signIn, cmd, out ) =
                    SignIn.update session sub model.signIn
            in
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

        PressedDefault slug ->
            if model.settingDefault then
                ( model, Cmd.none, NoOut )

            else
                ( { model | settingDefault = True, defaultError = Nothing }, Api.Workspaces.setDefault session slug GotDefault, NoOut )

        GotDefault (Ok places) ->
            ( { model | settingDefault = False }, Cmd.none, Places places )

        GotDefault (Err e) ->
            ( { model | settingDefault = False, defaultError = Just (Api.errorMessage e) }, Cmd.none, NoOut )


view : Session -> Model -> Html Msg
view session model =
    case session.me of
        Nothing ->
            Html.section [ id "home", class "av-section" ] []

        Just me ->
            if me.signedIn && not (SignIn.won model.signIn) then
                Html.section [ id "home", class "av-section" ]
                    (noticeView model
                        ++ Html.h1 [ class "av-h1" ] [ Html.text "Your workspaces" ]
                        :: (case me.workspaces of
                                [] ->
                                    [ Html.div [ id "home-empty", class "av-blank" ]
                                        [ Html.p [ class "av-blank-title" ] [ Html.text "No workspaces yet" ]
                                        , Html.p [ class "av-blank-note" ] [ Html.text "A workspace is one project: its people, its agents, its chat and its docs." ]
                                        , Html.a [ href "/new", id "home-create", class "fm-btn" ] [ Html.text "Create your first workspace" ]
                                        ]
                                    ]

                                places ->
                                    [ Html.ul [ id "home-workspaces", class "av-places" ] (List.map (card model) places)

                                    -- always laid out, so a refusal moves nothing
                                    , Html.p [ class "av-places-error", id "home-default-error", attribute "role" "alert" ]
                                        [ Html.text (Maybe.withDefault "" model.defaultError) ]
                                    , Html.a [ href "/new", id "home-new", class "fm-btn fm-btn-quiet" ] [ Html.text "New workspace" ]
                                    ]
                           )
                    )

            else
                Html.section [ id "home", class "av-section av-narrow" ]
                    [ Html.p [ class "av-lede av-home-lede", id "home-lede" ] [ Html.text (SignIn.lede session.signup) ]
                    , Html.div [ class "av-sheet" ] [ Html.map SignInMsg (SignIn.view session model.signIn) ]
                    ]


noticeView : Model -> List (Html msg)
noticeView model =
    case model.notice of
        Just line ->
            [ Html.p [ class "av-home-notice", id "home-notice", Html.Attributes.attribute "role" "status" ] [ Html.text line ] ]

        Nothing ->
            []


card : Model -> Place -> Html Msg
card model place =
    Html.li [ class "av-place-item", classList [ ( "is-default", place.default ) ], attribute "data-slug" place.slug ]
        [ Html.a [ href ("/w/" ++ place.slug), class "av-place", attribute "data-slug" place.slug ]
            [ Logo.tile Logo.Medium place
            , Html.span [ class "av-place-words" ]
                [ Html.span [ class "av-place-name" ] [ Html.text place.name ]
                , Html.span [ class "av-place-meta" ] [ Html.text ("/w/" ++ place.slug ++ " · " ++ Session.roleLabel place.role) ]
                ]
            ]
        , Html.button
            [ type_ "button"
            , class "av-place-default"
            , classList [ ( "is-on", place.default ) ]
            , attribute "aria-pressed"
                (if place.default then
                    "true"

                 else
                    "false"
                )
            , attribute "data-tip"
                (if place.default then
                    "Aveline opens here. Press to stop."

                 else
                    "Open this workspace when you come to Aveline"
                )
            , disabled model.settingDefault
            , onClick
                (PressedDefault
                    (if place.default then
                        Nothing

                     else
                        Just place.slug
                    )
                )
            ]
            [ Html.text
                (if place.default then
                    "Default"

                 else
                    "Make default"
                )
            ]
        ]
