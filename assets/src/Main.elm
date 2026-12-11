port module Main exposing (main)

{-| The whole client: one `Browser.application` that owns every URL. The
shell's flags say who is reading (`Session`), and `/papi/me` is asked on
every boot as well, which brings the account's email and the session's
current CSRF token.

Pages: home (`Page.Home`), a new workspace (`Page.NewWorkspace`), a
workspace (`Page.Workspace`), the page a mailed link opens (`Page.Login`)
and the unknown page. The bar (`Ui.Shell`) holds the workspace menu, the
sun and moon and the account menu, whose Log in opens the one sign-in
(`Ui.SignIn`) in a dialog (`Ui.Dialog`).

-}

import Api
import Api.Auth as Auth
import Browser
import Browser.Events
import Browser.Navigation as Nav
import Html exposing (Html)
import Html.Attributes exposing (class, id)
import Json.Decode as D
import Page.Home as Home
import Page.Login as Login
import Page.NewWorkspace as NewWorkspace
import Page.Workspace as Workspace
import Route exposing (Route)
import Scheme exposing (Scheme)
import Session exposing (Session)
import Ui.Dialog as Dialog
import Ui.Focus as Focus
import Ui.Shell as Shell
import Ui.SignIn as SignIn
import Url exposing (Url)


port applyScheme : String -> Cmd msg


type alias Flags =
    { session : Session
    , login : Maybe String
    }


flagsDecoder : D.Decoder Flags
flagsDecoder =
    D.map2 Flags
        Session.decoder
        (D.oneOf [ D.field "login" (D.nullable D.string), D.succeed Nothing ])


type Page
    = HomePage Home.Model
    | NewPage NewWorkspace.Model
    | WorkspacePage Workspace.Model
    | LoginPage Login.Model
    | NotFoundPage


type alias Model =
    { key : Nav.Key
    , session : Session
    , route : Route
    , page : Page
    , menu : Maybe Shell.Menu
    , dialog : Maybe SignIn.Model
    , loginFlags : Maybe String
    }


type Msg
    = UrlRequested Browser.UrlRequest
    | UrlChanged Url
    | GotMe (Result Api.Error Auth.Me)
    | ToggledMenu Shell.Menu
    | ClosedMenus
    | PickedScheme Scheme
    | PressedLogIn
    | PressedLogOut
    | PressedLogOutEverywhere
    | GotLogout (Result Api.Error String)
    | DialogMsg SignIn.Msg
    | ClosedDialog
    | PressedEscape
    | HomeMsg Home.Msg
    | NewMsg NewWorkspace.Msg
    | WorkspaceMsg Workspace.Msg
    | LoginMsg Login.Msg
    | Focused


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , view = view
        , update = update
        , subscriptions = subscriptions
        , onUrlRequest = UrlRequested
        , onUrlChange = UrlChanged
        }


init : D.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init raw url key =
    let
        flags =
            D.decodeValue flagsDecoder raw
                |> Result.withDefault { session = { csrf = "", me = Nothing, scheme = Scheme.Light }, login = Nothing }

        route =
            Route.fromUrl url

        ( page, pageCmd ) =
            enter flags.session flags.login route
    in
    ( { key = key
      , session = flags.session
      , route = route
      , page = page
      , menu = Nothing
      , dialog = Nothing
      , loginFlags = flags.login
      }
    , Cmd.batch [ pageCmd, Auth.fetchMe flags.session GotMe ]
    )


{-| The page a route draws, and what it asks for as it opens.
-}
enter : Session -> Maybe String -> Route -> ( Page, Cmd Msg )
enter session loginFlags route =
    case route of
        Route.Home ->
            Home.init session |> Tuple.mapBoth HomePage (Cmd.map HomeMsg)

        Route.NewWorkspace ->
            NewWorkspace.init session |> Tuple.mapBoth NewPage (Cmd.map NewMsg)

        Route.Workspace slug ->
            Workspace.init session slug |> Tuple.mapBoth WorkspacePage (Cmd.map WorkspaceMsg)

        Route.Login token ->
            Login.init { token = token, flags = loginFlags } |> Tuple.mapBoth LoginPage (Cmd.map LoginMsg)

        Route.NotFound ->
            ( NotFoundPage, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        UrlRequested (Browser.Internal url) ->
            ( { model | menu = Nothing }, Nav.pushUrl model.key (Url.toString url) )

        UrlRequested (Browser.External href) ->
            ( model, Nav.load href )

        UrlChanged url ->
            let
                route =
                    Route.fromUrl url

                ( page, cmd ) =
                    enter model.session Nothing route
            in
            ( { model | route = route, page = page, menu = Nothing }, cmd )

        GotMe (Ok me) ->
            ( { model | session = model.session |> Session.withUser me.user |> Session.withCsrf me.csrf }, Cmd.none )

        GotMe (Err _) ->
            ( model, Cmd.none )

        ToggledMenu menu ->
            if model.menu == Just menu then
                ( { model | menu = Nothing }, Cmd.none )

            else
                ( { model | menu = Just menu }, Focus.after (Shell.menuId menu) Focused )

        ClosedMenus ->
            ( { model | menu = Nothing }, Cmd.none )

        PickedScheme scheme ->
            ( { model | session = Session.withScheme scheme model.session }, applyScheme (Scheme.toString scheme) )

        PressedLogIn ->
            let
                ( signIn, cmd ) =
                    SignIn.init { next = currentPath model, email = "" }
            in
            ( { model | menu = Nothing, dialog = Just signIn }, Cmd.map DialogMsg cmd )

        PressedLogOut ->
            ( { model | menu = Nothing }, Auth.logout model.session GotLogout )

        PressedLogOutEverywhere ->
            ( { model | menu = Nothing }, Auth.logoutEverywhere model.session GotLogout )

        GotLogout (Ok csrf) ->
            ( { model | session = model.session |> Session.withUser Nothing |> Session.withCsrf csrf }
            , Nav.pushUrl model.key "/"
            )

        GotLogout (Err _) ->
            ( model, Cmd.none )

        DialogMsg sub ->
            case model.dialog of
                Just signIn ->
                    let
                        ( next, cmd, out ) =
                            SignIn.update model.session sub signIn

                        withDialog =
                            { model | dialog = Just next }
                    in
                    case out of
                        SignIn.Continue path ->
                            ( { model | dialog = Nothing }, Nav.pushUrl model.key path )

                        _ ->
                            ( signedIn (signInOut out) withDialog, Cmd.map DialogMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        ClosedDialog ->
            ( { model | dialog = Nothing }, Cmd.none )

        PressedEscape ->
            ( { model | dialog = Nothing, menu = Nothing }, Cmd.none )

        HomeMsg sub ->
            case model.page of
                HomePage home ->
                    let
                        ( next, cmd, out ) =
                            Home.update model.session sub home

                        withPage =
                            { model | page = HomePage next }
                    in
                    case out of
                        Home.Go path ->
                            ( withPage, Nav.pushUrl model.key path )

                        Home.SignedIn user csrf ->
                            ( signedIn (Just ( user, Just csrf )) withPage, Cmd.map HomeMsg cmd )

                        Home.Renamed user ->
                            ( signedIn (Just ( user, Nothing )) withPage, Cmd.map HomeMsg cmd )

                        Home.NoOut ->
                            ( withPage, Cmd.map HomeMsg cmd )

                _ ->
                    ( model, Cmd.none )

        NewMsg sub ->
            case model.page of
                NewPage page ->
                    let
                        ( next, cmd, out ) =
                            NewWorkspace.update model.session sub page

                        withPage =
                            { model | page = NewPage next }
                    in
                    case out of
                        NewWorkspace.Made place ->
                            ( { withPage | session = Session.addPlace place model.session }
                            , Nav.pushUrl model.key ("/w/" ++ place.slug)
                            )

                        NewWorkspace.SignedIn user csrf ->
                            ( signedIn (Just ( user, Just csrf )) withPage, Cmd.map NewMsg cmd )

                        NewWorkspace.Go path ->
                            ( withPage, Nav.pushUrl model.key path )

                        NewWorkspace.Renamed user ->
                            ( signedIn (Just ( user, Nothing )) withPage, Cmd.map NewMsg cmd )

                        NewWorkspace.NoOut ->
                            ( withPage, Cmd.map NewMsg cmd )

                _ ->
                    ( model, Cmd.none )

        WorkspaceMsg sub ->
            case model.page of
                WorkspacePage page ->
                    let
                        next =
                            Workspace.update sub page
                    in
                    ( { model | page = WorkspacePage next }, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        LoginMsg sub ->
            case model.page of
                LoginPage page ->
                    let
                        ( next, cmd, out ) =
                            Login.update model.session sub page

                        withPage =
                            { model | page = LoginPage next }
                    in
                    case out of
                        Login.Go path ->
                            ( withPage, Nav.pushUrl model.key path )

                        Login.SignedIn user csrf ->
                            ( signedIn (Just ( user, Just csrf )) withPage, Cmd.map LoginMsg cmd )

                        Login.Renamed user ->
                            ( signedIn (Just ( user, Nothing )) withPage, Cmd.map LoginMsg cmd )

                        Login.NoOut ->
                            ( withPage, Cmd.map LoginMsg cmd )

                _ ->
                    ( model, Cmd.none )

        Focused ->
            ( model, Cmd.none )


signInOut : SignIn.Out -> Maybe ( Session.User, Maybe String )
signInOut out =
    case out of
        SignIn.SignedIn user csrf ->
            Just ( user, Just csrf )

        SignIn.Renamed user ->
            Just ( user, Nothing )

        _ ->
            Nothing


{-| The account a sign-in (or a rename) just named, and the fresh
session's CSRF token when a sign-in brought one.
-}
signedIn : Maybe ( Session.User, Maybe String ) -> Model -> Model
signedIn account model =
    case account of
        Just ( user, csrf ) ->
            { model | session = model.session |> Session.withUser (Just user) |> Session.withCsrf (Maybe.withDefault "" csrf) }

        Nothing ->
            model


currentPath : Model -> String
currentPath model =
    case model.route of
        Route.Workspace slug ->
            "/w/" ++ slug

        Route.NewWorkspace ->
            "/new"

        _ ->
            "/"


subscriptions : Model -> Sub Msg
subscriptions model =
    if model.dialog /= Nothing || model.menu /= Nothing then
        Browser.Events.onKeyDown
            (D.field "key" D.string
                |> D.andThen
                    (\key ->
                        if key == "Escape" then
                            D.succeed PressedEscape

                        else
                            D.fail "not escape"
                    )
            )

    else
        Sub.none


view : Model -> Browser.Document Msg
view model =
    { title =
        case model.page of
            WorkspacePage workspace ->
                Workspace.title workspace |> Maybe.withDefault (Route.title model.route)

            _ ->
                Route.title model.route
    , body =
        [ Shell.view
            { session = model.session
            , current =
                case model.route of
                    Route.Workspace slug ->
                        Just slug

                    _ ->
                        Nothing
            , open = model.menu
            , onToggle = ToggledMenu
            , onClose = ClosedMenus
            , onPickScheme = PickedScheme
            , onLogIn = PressedLogIn
            , onLogOut = PressedLogOut
            , onLogOutEverywhere = PressedLogOutEverywhere
            }
            [ viewPage model ]
        , case model.dialog of
            Just signIn ->
                Dialog.view
                    { id = "signin-dialog", closeId = "signin-close", label = "Log in", heading = "LOG IN", onClose = ClosedDialog }
                    [ Html.map DialogMsg (SignIn.view signIn) ]

            Nothing ->
                Html.text ""
        ]
    }


viewPage : Model -> Html Msg
viewPage model =
    case model.page of
        HomePage home ->
            Html.map HomeMsg (Home.view model.session home)

        NewPage new ->
            Html.map NewMsg (NewWorkspace.view model.session new)

        WorkspacePage workspace ->
            Workspace.view workspace

        LoginPage login ->
            Html.map LoginMsg (Login.view login)

        NotFoundPage ->
            Html.p [ id "not-found", class "av-missing" ] [ Html.text "Nothing is here." ]
