module Page.NewWorkspace exposing (Model, Msg, Out(..), init, update, view)

{-| `/new`: a name, and optionally the address (`/w/<slug>`; left empty,
the server makes it from the name). Whoever makes a workspace is its
owner. A stranger signs in here first, and comes back here.
-}

import Api
import Api.Workspaces as Workspaces
import Html exposing (Html)
import Html.Attributes as Attr exposing (attribute, class, classList, id, type_)
import Html.Events exposing (onInput, onSubmit)
import Session exposing (Place, Session)
import Ui.Focus as Focus
import Ui.SignIn as SignIn


type alias Model =
    { name : String
    , slug : String
    , busy : Bool
    , error : Maybe String
    , signIn : SignIn.Model
    }


type Msg
    = NameChanged String
    | SlugChanged String
    | Submitted
    | Created (Result Api.Error Place)
    | SignInMsg SignIn.Msg
    | Focused


type Out
    = NoOut
    | Made Place
    | SignedIn Session.User String
    | Renamed Session.User
    | Go String


init : Session -> ( Model, Cmd Msg )
init session =
    let
        ( signIn, focusSignIn ) =
            SignIn.init { next = "/new", email = "" }
    in
    ( { name = "", slug = "", busy = False, error = Nothing, signIn = signIn }
    , if Session.isGuest session then
        Cmd.map SignInMsg focusSignIn

      else
        Focus.after "new-name" Focused
    )


update : Session -> Msg -> Model -> ( Model, Cmd Msg, Out )
update session msg model =
    case msg of
        NameChanged name ->
            ( { model | name = name, error = Nothing }, Cmd.none, NoOut )

        SlugChanged slug ->
            ( { model | slug = slug, error = Nothing }, Cmd.none, NoOut )

        Submitted ->
            if model.busy then
                ( model, Cmd.none, NoOut )

            else
                ( { model | busy = True, error = Nothing }
                , Workspaces.create session { name = model.name, slug = String.trim model.slug } Created
                , NoOut
                )

        Created (Ok place) ->
            ( { model | busy = False }, Cmd.none, Made place )

        Created (Err error) ->
            ( { model | busy = False, error = Just (Api.errorMessage error) }, Cmd.none, NoOut )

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

        Focused ->
            ( model, Cmd.none, NoOut )


view : Session -> Model -> Html Msg
view session model =
    case session.me of
        Nothing ->
            Html.section [ id "new-workspace", class "av-section av-narrow" ] []

        Just me ->
            if me.signedIn && not (SignIn.won model.signIn) then
                Html.section [ id "new-workspace", class "av-section av-narrow" ]
                    [ Html.h1 [ class "av-h1" ] [ Html.text "New workspace" ]
                    , Html.form [ id "new-form", class "av-new-form", onSubmit Submitted ]
                        [ Html.label [ class "av-label", Attr.for "new-name" ] [ Html.text "Name" ]
                        , Html.input
                            [ id "new-name"
                            , type_ "text"
                            , class "fm-field"
                            , Attr.value model.name
                            , Attr.placeholder "Acme launch"
                            , Attr.maxlength 80
                            , attribute "autocomplete" "off"
                            , onInput NameChanged
                            , Attr.disabled model.busy
                            ]
                            []
                        , Html.label [ class "av-label", Attr.for "new-slug" ] [ Html.text "Address (optional)" ]
                        , Html.div [ class "av-slug" ]
                            [ Html.span [ class "av-slug-prefix" ] [ Html.text "/w/" ]
                            , Html.input
                                [ id "new-slug"
                                , type_ "text"
                                , class "fm-field av-slug-field"
                                , Attr.value model.slug
                                , Attr.placeholder "made from the name"
                                , Attr.maxlength 60
                                , attribute "autocapitalize" "off"
                                , attribute "spellcheck" "false"
                                , onInput SlugChanged
                                , Attr.disabled model.busy
                                ]
                                []
                            ]
                        , Html.p [ class "av-hint" ] [ Html.text "Lowercase letters, digits and dashes. It never changes." ]
                        , Html.p
                            [ id "new-error"
                            , class "fm-error"
                            , classList [ ( "is-empty", model.error == Nothing ) ]
                            , attribute "role" "alert"
                            ]
                            [ Html.text (Maybe.withDefault "" model.error) ]
                        , Html.button [ type_ "submit", id "new-create", class "fm-btn fm-btn-wide", Attr.disabled model.busy ]
                            [ Html.text
                                (if model.busy then
                                    "Creating…"

                                 else
                                    "Create workspace"
                                )
                            ]
                        ]
                    ]

            else
                Html.section [ id "new-workspace", class "av-section av-narrow" ]
                    [ Html.p [ class "av-lede" ] [ Html.text "Sign in to create a workspace." ]
                    , Html.div [ class "av-sheet" ] [ Html.map SignInMsg (SignIn.view session model.signIn) ]
                    ]
