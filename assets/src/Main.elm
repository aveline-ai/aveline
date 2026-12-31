module Main exposing (main)

{-| The whole client: one `Browser.application` that owns every URL. The
shell's flags say who is reading (`Session`), and `/papi/me` is asked on
every boot as well, which brings the account's email and the session's
current CSRF token.

Pages: home (`Page.Home`), a new workspace (`Page.NewWorkspace`), a
workspace's page (`Workspace.Page`, the chat lifted from the Workshop:
docs/client.md), the page a mailed link opens (`Page.Login`) and the
unknown page. The bar (`Ui.Shell`) holds the workspace menu, the bell (the
workspace on screen's, `Workspace.Bell`) and the account menu, whose Log in opens the one sign-in (`Ui.SignIn`) in a dialog
(`Ui.Dialog`).

A workspace's page is shown only to a member of it, as the shell's flags
and `/papi/me` say (`Session.workspaces`); anyone else at its address gets
the unknown page, as does any 404 its doors answer (`Workspace.Page`'s
`NotFound`). While who is reading is not yet known the page is held. The
page keeps its model while the reader moves inside the workspace (a
thread, the releases) and starts afresh in another; leaving for a page of
no workspace closes its socket (`Workspace.Page.leave`), and the bell
follows the workspace on screen (`syncBell`).

-}

import Api
import Api.Auth as Auth
import Api.Workspaces as Workspaces
import Browser
import Browser.Events
import Browser.Navigation as Nav
import Device
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes exposing (class, id)
import Json.Decode as D
import News exposing (News)
import News.Live
import Page.Home as Home
import Page.Invite as Invite
import Page.Login as Login
import Page.NewWorkspace as NewWorkspace
import Photo
import Process
import Recents
import Route exposing (Route)
import Session exposing (Session)
import Task
import Time
import Ui.Chrome as Chrome exposing (Chrome)
import Ui.Dialog as Dialog
import Ui.Focus as Focus
import Ui.Person as Person
import Ui.Shell as Shell
import Ui.SignIn as SignIn
import Ui.Topbar as Topbar
import Url exposing (Url)
import Workspace.Bell as Bell
import Workspace.Config
import Workspace.Menu
import Workspace.Page as Chat
import Workspace.Route as WRoute
import Workspace.Sections as Sections exposing (Section)
import Zone


type alias Flags =
    { session : Session
    , login : Maybe String
    , invite : Maybe Invite.Info
    , width : Int
    , hidden : Bool
    , zone : { zone : String, at : Int }

    -- What the browser kept of the workspaces opened here, by its key
    -- (`Recents.key`: one list a person)
    , opened : Dict String Recents.Kept

    -- A few random characters made once for this load of the page
    -- (`Workspace.Config.tab`).
    , tab : String
    }


flagsDecoder : D.Decoder Flags
flagsDecoder =
    D.map8 Flags
        Session.decoder
        (D.oneOf [ D.field "login" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "invite" (D.nullable Invite.infoDecoder), D.succeed Nothing ])
        (D.oneOf [ D.field "width" D.int, D.succeed 1280 ])
        (D.oneOf [ D.field "hidden" D.bool, D.succeed False ])
        (D.oneOf [ D.map2 (\here at -> { zone = here, at = at }) (D.field "zone" D.string) (D.field "at" D.int), D.succeed { zone = "", at = 0 } ])
        (D.oneOf
            [ D.field "opened" (D.list (D.map2 (\key value -> ( key, Recents.decode value )) (D.field "key" D.string) (D.field "value" D.string)))
                |> D.map Dict.fromList
            , D.succeed Dict.empty
            ]
        )
        (D.oneOf [ D.field "tab" D.string, D.succeed "" ])


type Page
    = HomePage Home.Model
    | NewPage NewWorkspace.Model
    | WorkspacePage { slug : String, chat : Chat.Model }
    | WorkspaceHeld
    | LoginPage Login.Model
    | InvitePage Invite.Model
    | NotFoundPage


type alias Model =
    { key : Nav.Key

    -- The search the address says a thread or a doc was opened from
    -- (`?found=`, `Workspace.Route.found`): its strip is the address's.
    , found : Maybe String
    , session : Session
    , route : Route
    , page : Page
    , menu : Maybe Shell.Menu
    , dialog : Maybe SignIn.Model

    -- The reader's photo, being changed (`Photo`), and whether it was
    -- changed or heard of since the page loaded: then it is newer than any
    -- account an answer brings
    , photo : Photo.Model
    , photoKnown : Bool
    , loginFlags : Maybe String

    -- What the invite page's shell said (`<meta name="invite">`), for its
    -- first draw
    , inviteFlags : Maybe Invite.Info

    -- One plain line for the home page, once: a workspace the reader is
    -- no longer in
    , notice : Maybe String

    -- The instance's own address (`https://host`), for the deployer key's lines
    , origin : String

    -- The bell of the workspace on screen, a member's alone.
    , bell : Maybe { slug : String, bell : Bell.Model }

    -- How many addresses were gone to: a workspace's page is known by the
    -- one that began it (`Workspace.Config.visit`)
    , visits : Int

    -- The workspace frame's drawer (`Ui.Chrome`), and the window's width,
    -- which says whether a workspace draws its top bar or the phone's
    -- slim bar and drawer
    , chrome : Chrome
    , tab : String
    , width : Int

    -- What there is to read in the reader's other workspaces
    , news : News

    -- The reader's time zone, said to the server where it differs
    , zone : Zone.Model

    -- The workspaces opened on this device, by the person's key
    -- (`Recents`), and the workspace last noted as opened
    , opened : Dict String Recents.Kept
    , openedHere : Maybe ( String, String )

    -- A button for another workspace was tapped a moment ago
    , hop : Recents.Hold

    -- The reader's workspaces an answer about them all last left out
    , missed : List String
    }


type Msg
    = UrlRequested Browser.UrlRequest
    | UrlChanged Url
    | GotMe (Result Api.Error Auth.Me)
    | ToggledMenu Shell.Menu
    | ClosedMenus
    | PressedLogIn
    | PressedLogOut
    | PressedLogOutEverywhere
    | GotLogout (Result Api.Error String)
    | DialogMsg SignIn.Msg
    | ClosedDialog
    | PressedPhoto
    | PressedPhotoRemove
    | PhotoMsg Photo.Msg
    | PressedEscape
    | HomeMsg Home.Msg
    | NewMsg NewWorkspace.Msg
    | ChromeMsg Chrome.Msg
    | PickedSection Section
    | Trapped String
      -- A workspace come to, and when: the reader's key, its id, the moment
    | Opened String String Int
    | HopFree Int
    | NewsAnswered Int (List String) (Maybe (List ( String, Maybe Int )))
    | Resized Int
      -- A workspace's page and bell, and whose each message is
    | ChatMsg Workspace.Config.From Chat.Msg
    | BellMsg Workspace.Config.From Bell.Msg
    | LoginMsg Login.Msg
    | InviteMsg Invite.Msg
    | Focused
    | NewsEvent News.Event
    | ZoneSeen (Maybe { zone : String, at : Int })
    | ZoneSaid (Result Api.Error ())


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
                |> Result.withDefault { session = { csrf = "", me = Nothing, signup = Session.SignupClosed }, login = Nothing, invite = Nothing, width = 1280, hidden = False, zone = { zone = "", at = 0 }, opened = Dict.empty, tab = "" }

        ( model, cmd ) =
            go flags.login
                (Route.fromUrl url)
                { key = key
                , found = WRoute.found url
                , session = flags.session
                , route = Route.NotFound
                , page = NotFoundPage
                , menu = Nothing
                , dialog = Nothing
                , photo = Photo.init
                , photoKnown = False
                , loginFlags = flags.login
                , inviteFlags = flags.invite
                , notice = Nothing
                , origin = originOf url
                , bell = Nothing
                , visits = 0
                , chrome = Chrome.init
                , width = flags.width
                , news = News.start { hidden = flags.hidden }
                , zone = Zone.start { zone = flags.zone.zone, at = flags.zone.at, hidden = flags.hidden }
                , opened = flags.opened
                , tab = flags.tab
                , openedHere = Nothing
                , hop = Recents.rest
                , missed = []
                }
    in
    ( model, Cmd.batch [ cmd, Auth.fetchMe flags.session GotMe ] ) |> andThen syncNews |> andThen syncOpened


{-| To a route: its page, what it asks for as it opens, the old
workspace's page left if this is no workspace's, and the bell after it.
-}
go : Maybe String -> Route -> Model -> ( Model, Cmd Msg )
go loginFlags route old =
    let
        model =
            { old | visits = old.visits + 1 }

        ( page, cmd ) =
            enter model loginFlags route

        leaving =
            case ( model.page, page ) of
                ( WorkspacePage _, WorkspacePage _ ) ->
                    Cmd.none

                ( WorkspacePage _, _ ) ->
                    Chat.leave

                _ ->
                    Cmd.none

        ( belled, bellCmd ) =
            -- The shell's invite and the home's line are each drawn once.
            syncBell { model | route = route, page = page, inviteFlags = Nothing, notice = Nothing }
    in
    ( belled, Cmd.batch [ leaving, cmd, bellCmd ] )


{-| The page a route draws, and what it asks for as it opens. A
workspace's page is kept while the reader moves inside the same workspace.
-}
enter : Model -> Maybe String -> Route -> ( Page, Cmd Msg )
enter model loginFlags route =
    let
        session =
            model.session
    in
    case route of
        Route.Home ->
            Home.init session model.notice |> Tuple.mapBoth HomePage (Cmd.map HomeMsg)

        Route.NewWorkspace ->
            NewWorkspace.init session |> Tuple.mapBoth NewPage (Cmd.map NewMsg)

        Route.Workspace slug at ->
            let
                -- With the strip of the search the address carries.
                stripped ( chat, cmd ) =
                    Chat.strip model.found chat |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

                start place =
                    Chat.init (workspaceConfig model place) at |> stripped |> paged slug
            in
            case ( session.me, placeOf session slug, model.page ) of
                ( Nothing, _, _ ) ->
                    ( WorkspaceHeld, Cmd.none )

                ( Just _, Just place, WorkspacePage current ) ->
                    if current.slug == slug then
                        Chat.open at current.chat |> stripped |> paged slug

                    else
                        start place

                ( Just _, Just place, _ ) ->
                    start place

                ( Just _, Nothing, _ ) ->
                    ( NotFoundPage, Cmd.none )

        Route.Login token ->
            Login.init { token = token, flags = loginFlags } |> Tuple.mapBoth LoginPage (Cmd.map LoginMsg)

        Route.Invite token ->
            case model.page of
                InvitePage kept ->
                    if kept.token == token then
                        ( InvitePage kept, Cmd.none )

                    else
                        Invite.init session token Nothing |> Tuple.mapBoth InvitePage (Cmd.map InviteMsg)

                _ ->
                    Invite.init session token model.inviteFlags |> Tuple.mapBoth InvitePage (Cmd.map InviteMsg)

        Route.NotFound ->
            ( NotFoundPage, Cmd.none )


{-| A workspace's page with what it asks for, under its own name.
-}
paged : String -> ( Chat.Model, Cmd Chat.Msg ) -> ( Page, Cmd Msg )
paged slug ( chat, cmd ) =
    ( WorkspacePage { slug = slug, chat = chat }, Cmd.map (chatMsg chat) cmd )


chatMsg : Chat.Model -> Chat.Msg -> Msg
chatMsg chat =
    ChatMsg (Workspace.Config.from chat.config)


bellMsg : Bell.Model -> Bell.Msg -> Msg
bellMsg bell =
    BellMsg (Workspace.Config.from bell.config)


{-| Every change, then the news follows where the reader is, and this
browser's time zone is said if it is to be.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    updateApp msg model |> andThen (leftNews model) |> andThen syncNews |> andThen syncZone |> andThen syncOpened


updateApp : Msg -> Model -> ( Model, Cmd Msg )
updateApp msg model =
    case msg of
        UrlRequested (Browser.Internal url) ->
            if isHop model url then
                -- A tap on one of the phone's bar's buttons (a link to
                -- another workspace opened here): taken, unless one was a
                -- moment ago (a double tap is one switch).
                case Recents.tapped model.hop of
                    Just hop ->
                        ( { model | menu = Nothing, hop = hop }
                        , Cmd.batch
                            [ Nav.pushUrl model.key (Url.toString url)
                            , Process.sleep (toFloat Recents.holdFor) |> Task.perform (\_ -> HopFree hop.taps)
                            ]
                        )

                    Nothing ->
                        ( model, Cmd.none )

            else
                ( { model | menu = Nothing }, Nav.pushUrl model.key (Url.toString url) )

        UrlRequested (Browser.External href) ->
            ( model, Nav.load href )

        UrlChanged url ->
            let
                ( photo, dropped ) =
                    Photo.close model.photo
            in
            go Nothing
                (Route.fromUrl url)
                { model
                    | menu = Nothing
                    , found = WRoute.found url
                    , photo = photo
                    , bell = Maybe.map (\b -> { b | bell = Bell.close b.bell }) model.bell
                    , chrome = Chrome.update Chrome.Navigated model.chrome |> Tuple.first
                }
                |> Tuple.mapSecond (\cmd -> Cmd.batch [ dropped, cmd ])

        ChromeMsg sub ->
            chrome sub model

        PickedSection section ->
            -- The Chat row always lands on the fresh list (a new thread
            -- left unsent is dropped, as the Workshop's Inbox tab did).
            let
                ( closedModel, cmd ) =
                    chrome Chrome.Picked { model | menu = Nothing }
            in
            case ( section, closedModel.page ) of
                ( Sections.Chat, WorkspacePage current ) ->
                    let
                        ( next, chatCmd, _ ) =
                            Chat.update Chat.InboxTab current.chat
                    in
                    ( { closedModel | page = WorkspacePage { current | chat = next } }, Cmd.batch [ cmd, Cmd.map (chatMsg current.chat) chatCmd ] )

                _ ->
                    ( closedModel, cmd )

        Trapped target ->
            ( model, Focus.after target Focused )

        Opened key id at ->
            -- Only the workspaces the reader is still in are kept: one
            -- left, or gone, drops out here.
            let
                kept =
                    Dict.get key model.opened
                        |> Maybe.withDefault []
                        |> Recents.opened id at
                        |> Recents.known (List.map .id (Session.workspaces model.session))
            in
            ( { model | opened = Dict.insert key kept model.opened }, Device.keep key (Recents.encode kept) )

        Resized width ->
            ( { model | width = width }, Cmd.none )

        GotMe (Ok me) ->
            settle { model | session = model.session |> withAccount model me.user |> Session.withCsrf me.csrf, zone = Zone.told (Maybe.map .zone me.user) model.zone }

        ZoneSeen (Just now) ->
            ( { model | zone = Zone.looked now (ownZone model) model.zone }, Cmd.none )

        ZoneSeen Nothing ->
            ( model, Cmd.none )

        ZoneSaid _ ->
            ( model, Cmd.none )

        GotMe (Err _) ->
            -- Not answered: a workspace missed (`NewsAnswered`) is missed
            -- anew by the next answer without it, and this is asked again.
            ( { model | missed = News.reasked False model.missed }, Cmd.none )

        ToggledMenu menu ->
            if model.menu == Just menu then
                ( { model | menu = Nothing }, Cmd.none )

            else
                -- the bell's panel and a menu are never open together
                ( { model | menu = Just menu, bell = Maybe.map (\b -> { b | bell = Bell.close b.bell }) model.bell }
                , Focus.after (Shell.menuId menu) Focused
                )
                    |> (if menu == Shell.Workspaces then
                            andThen (newsStep News.MenuOpened)

                        else
                            identity
                       )

        ClosedMenus ->
            ( { model | menu = Nothing }, Cmd.none )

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
            settle { model | photoKnown = False, zone = Zone.told Nothing model.zone, session = model.session |> Session.withUser Nothing |> Session.withCsrf csrf }
                |> Tuple.mapFirst (\m -> { m | opened = Dict.empty })
                |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Device.forget, Nav.pushUrl model.key "/" ])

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
                            settle (signedIn (signInOut out) withDialog)
                                |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map DialogMsg cmd, more ])

                Nothing ->
                    ( model, Cmd.none )

        ClosedDialog ->
            ( { model | dialog = Nothing }, Cmd.none )

        PressedPhoto ->
            ( { model | menu = Nothing }, Cmd.batch [ Photo.pick, Focus.after "account-button" Focused ] )

        PressedPhotoRemove ->
            ( { model | menu = Nothing, photo = Photo.ask model.photo }, Focus.after "photo-no" Focused )

        PhotoMsg sub ->
            let
                asked =
                    case model.page of
                        WorkspacePage current ->
                            Chat.photoAsk current.chat

                        _ ->
                            { visit = 0, at = 0 }

                ( photo, cmd, out ) =
                    Photo.update { session = model.session, asked = asked } sub model.photo

                next =
                    { model | photo = photo }

                -- As the dialog opens the focus goes in, as there is a
                -- picture to frame onto it, and as it closes, back. A save
                -- that failed gives it back to the button that was held.
                focus =
                    if Photo.isOpen model.photo && not (Photo.isOpen photo) then
                        Focus.after "account-button" Focused

                    else if Photo.isFraming photo && not (Photo.isFraming model.photo) then
                        Focus.after "photo-stage" Focused

                    else if Photo.isOpen photo && not (Photo.isOpen model.photo) then
                        Focus.after "photo-no" Focused

                    else if Photo.isOpen photo && Photo.isBusy model.photo && not (Photo.isBusy photo) then
                        Focus.after "photo-yes" Focused

                    else
                        Cmd.none
            in
            ( case out of
                Photo.Changed at version ->
                    photoChanged at version next

                _ ->
                    next
            , Cmd.batch [ Cmd.map PhotoMsg cmd, focus ]
            )

        PressedEscape ->
            -- One layer at a time: a dialog or a menu first, then the drawer.
            if Photo.isOpen model.photo then
                Photo.close model.photo
                    |> Tuple.mapBoth (\photo -> { model | photo = photo }) (\cmd -> Cmd.batch [ cmd, Focus.after "account-button" Focused ])

            else if model.dialog /= Nothing || model.menu /= Nothing then
                ( { model | dialog = Nothing, menu = Nothing }, Cmd.none )

            else
                chrome Chrome.PressedEscape model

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
                            ( withPage, Nav.pushUrl model.key (arrival withPage.session path) )

                        Home.Places places ->
                            ( { withPage | session = Session.withPlaces places model.session }, Cmd.map HomeMsg cmd )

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

        ChatMsg from sub ->
            case model.page of
                WorkspacePage current ->
                    let
                        ( next, cmd, out ) =
                            Chat.receive from sub current.chat

                        withPage =
                            { model
                                | page = WorkspacePage { current | chat = next }
                                , session =
                                    if from.visit == current.chat.config.visit then
                                        model.session

                                    else
                                        behind from sub model.session
                            }
                    in
                    case out of
                        Chat.NoOut ->
                            ( samePhoto withPage, Cmd.map (chatMsg next) cmd )

                        Chat.Go path ->
                            ( withPage, Cmd.batch [ Cmd.map (chatMsg next) cmd, Nav.pushUrl model.key path ] )

                        -- The Search Desk's own address: the entry is
                        -- replaced as it is typed, so Back leaves the Desk.
                        Chat.Replace path ->
                            ( withPage, Cmd.batch [ Cmd.map (chatMsg next) cmd, Nav.replaceUrl model.key path ] )

                        Chat.GoBack ->
                            ( withPage, Cmd.batch [ Cmd.map (chatMsg next) cmd, Nav.back model.key 1 ] )

                        Chat.LogOutEverywhere ->
                            ( { withPage | menu = Nothing }, Cmd.batch [ Cmd.map (chatMsg next) cmd, Auth.logoutEverywhere model.session GotLogout ] )

                        Chat.NotFound ->
                            -- A door said 404: for this reader the workspace
                            -- is no address, and its page is the unknown page.
                            ( { model | page = NotFoundPage, route = Route.NotFound }
                            , Cmd.map (chatMsg next) (Cmd.batch [ cmd, Chat.leave ])
                            )
                                |> andThen syncBell

                        Chat.Gone ->
                            -- Removed (or they left): home, with one line.
                            ( { withPage
                                | session = Session.dropPlace current.slug model.session
                                , notice = Just "You're no longer a member of that workspace."
                              }
                            , Cmd.batch [ Cmd.map (chatMsg next) (Cmd.batch [ cmd, Chat.leave ]), Nav.pushUrl model.key "/" ]
                            )

                        Chat.LogoChanged logo ->
                            ( { withPage | session = Session.withLogo current.slug logo model.session }, Cmd.map (chatMsg next) cmd )

                        Chat.RoleChanged role ->
                            ( { withPage
                                | session =
                                    Session.withRole current.slug
                                        (if role == "owner" then
                                            Session.Owner

                                         else
                                            Session.Member
                                        )
                                        model.session
                              }
                            , Cmd.map (chatMsg next) cmd
                            )

                _ ->
                    ( { model | session = behind from sub model.session }, Cmd.none )

        BellMsg from sub ->
            case model.bell of
                Just b ->
                    let
                        ( next, cmd ) =
                            Bell.receive from sub b.bell
                    in
                    ( { model
                        | bell = Just { b | bell = next }
                        , menu =
                            if Bell.isOpen next then
                                Nothing

                            else
                                model.menu
                      }
                    , Cmd.map (bellMsg next) cmd
                    )

                Nothing ->
                    ( model, Cmd.none )

        InviteMsg sub ->
            case model.page of
                InvitePage page ->
                    let
                        ( next, cmd, out ) =
                            Invite.update model.session sub page

                        withPage =
                            { model | page = InvitePage next }
                    in
                    case out of
                        Invite.NoOut ->
                            ( withPage, Cmd.map InviteMsg cmd )

                        Invite.NotFound ->
                            ( { model | page = NotFoundPage, route = Route.NotFound }, Cmd.none )

                        Invite.Entered place ->
                            ( { withPage | session = Session.addPlace place model.session }
                            , Nav.pushUrl model.key (Route.workspaceBase place.slug)
                            )

                        Invite.Go path ->
                            ( withPage, Nav.pushUrl model.key path )

                        Invite.SignedIn user csrf ->
                            ( signedIn (Just ( user, Just csrf )) withPage, Cmd.map InviteMsg cmd )

                        Invite.Renamed user ->
                            ( signedIn (Just ( user, Nothing )) withPage, Cmd.map InviteMsg cmd )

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
                            ( withPage, Nav.pushUrl model.key (arrival withPage.session path) )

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

        NewsEvent event ->
            newsStep event model

        NewsAnswered n asked found ->
            -- An answer that leaves out a workspace it was asked about: the
            -- reader is no longer in it (left, or removed, elsewhere). Who
            -- they are is asked again, once as each such workspace is first
            -- missed, and with the answer it goes from the switcher and the
            -- bar. (Only `/papi/me` is asked: never the news again.)
            let
                missing =
                    found
                        |> Maybe.map (\counts -> News.missed asked (List.map Tuple.first counts) (List.map .slug (Session.workspaces model.session)) model.missed)
                        |> Maybe.withDefault model.missed
            in
            newsStep (News.Answered n found) { model | missed = missing }
                |> andThen
                    (\m ->
                        if List.any (\slug -> not (List.member slug model.missed)) missing then
                            ( m, Auth.fetchMe m.session GotMe )

                        else
                            ( m, Cmd.none )
                    )

        HopFree tap ->
            ( { model | hop = Recents.freed tap model.hop }, Cmd.none )


{-| Where a sign-in's Continue goes: its `next`, and when that is only
home, the reader's default workspace if they have one (a fresh load of
`/` does the same on the server). Any other `next` wins; going home from
inside the app is never moved.
-}
arrival : Session -> String -> String
arrival session path =
    if path == "/" then
        Session.workspaces session
            |> List.filter .default
            |> List.head
            |> Maybe.map (\place -> Route.workspaceBase place.slug)
            |> Maybe.withDefault path

    else
        path


originOf : Url -> String
originOf url =
    (case url.protocol of
        Url.Https ->
            "https://"

        Url.Http ->
            "http://"
    )
        ++ url.host
        ++ (url.port_ |> Maybe.map (\p -> ":" ++ String.fromInt p) |> Maybe.withDefault "")


{-| The reader's photo was changed here: the page is told, and with no page
(or none that knows better) so is the account button.
-}
photoChanged : Workspace.Config.Asked -> Maybe Int -> Model -> Model
photoChanged asked version model =
    case model.session.me |> Maybe.andThen .id of
        Just id ->
            let
                next =
                    { model | session = Session.withPhoto id version model.session, photoKnown = True }
            in
            case next.page of
                WorkspacePage current ->
                    samePhoto { next | page = WorkspacePage { current | chat = Chat.photoIs asked id version current.chat } }

                _ ->
                    next

        Nothing ->
            model


{-| The frame's state moved (`Ui.Chrome`): its effect run.
-}
chrome : Chrome.Msg -> Model -> ( Model, Cmd Msg )
chrome msg model =
    let
        ( next, effect ) =
            Chrome.update msg model.chrome
    in
    ( { model | chrome = next }
    , case effect of
        Chrome.NoEffect ->
            Cmd.none

        Chrome.FocusOn target ->
            Focus.after target Focused

        Chrome.FocusFirst ->
            Focus.after (Shell.drawerFirst { places = Session.workspaces model.session, entries = Sections.visible Sections.shipped }) Focused
    )


andThen : (Model -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
andThen next ( model, cmd ) =
    next model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])


{-| The session changed (`/papi/me`, a sign-in, a log-out): a held
workspace address decides now; an open workspace's page takes the newest
token, or is the unknown page if the reader is no longer its member; the
bell follows.
-}
settle : Model -> ( Model, Cmd Msg )
settle model =
    case ( model.route, model.page ) of
        ( Route.Workspace _ _, WorkspaceHeld ) ->
            go Nothing model.route model

        ( Route.Workspace slug _, WorkspacePage current ) ->
            case placeOf model.session slug of
                Just place ->
                    syncBell { model | page = WorkspacePage { current | chat = Chat.withConfig (workspaceConfig model place) current.chat } }

                Nothing ->
                    ( { model | page = NotFoundPage }, Chat.leave ) |> andThen syncBell

        _ ->
            syncBell model


{-| The bell follows the workspace on screen: started for a member there
(counted afresh, its lobby joined), kept while they stay, given the
newest token, and gone (its lobby left) anywhere else.
-}
syncBell : Model -> ( Model, Cmd Msg )
syncBell model =
    let
        here =
            case ( model.route, model.page ) of
                ( Route.Workspace slug _, WorkspacePage _ ) ->
                    placeOf model.session slug

                _ ->
                    Nothing
    in
    case ( here, model.bell ) of
        ( Just place, Just b ) ->
            if b.slug == place.slug then
                ( { model | bell = Just { b | bell = Bell.withConfig (workspaceConfig model place) b.bell } }, Cmd.none )

            else
                startBell place model

        ( Just place, Nothing ) ->
            startBell place model

        ( Nothing, Just _ ) ->
            ( { model | bell = Nothing }, Bell.leave )

        ( Nothing, Nothing ) ->
            ( model, Cmd.none )


{-| The workspace on screen is one the reader has opened on this device
(`Recents`): as they come to it (a member, at its address), the moment is
asked for once, and with it the list is kept (`Opened`).
-}
syncOpened : Model -> ( Model, Cmd Msg )
syncOpened model =
    let
        here =
            openedKey model
    in
    if here == model.openedHere then
        ( model, Cmd.none )

    else
        ( { model | openedHere = here }
        , case here of
            Just ( key, id ) ->
                Task.perform (Time.posixToMillis >> Opened key id) Time.now

            Nothing ->
                Cmd.none
        )


{-| Whose list, and which workspace: the reader's key and the id of the
workspace at the address, when they are in it.
-}
openedKey : Model -> Maybe ( String, String )
openedKey model =
    case model.route of
        Route.Workspace slug _ ->
            Maybe.map2 Tuple.pair
                (model.session.me |> Maybe.andThen .id |> Maybe.andThen Recents.key)
                (placeOf model.session slug |> Maybe.map .id)

        _ ->
            Nothing


{-| Whether a link followed is one of the phone's bar's buttons: on a
narrow screen, the address of another workspace the bar offers.
-}
isHop : Model -> Url -> Bool
isHop model url =
    case model.route of
        Route.Workspace slug _ ->
            (model.width < Shell.narrowBelow)
                && (placeOf model.session slug
                        |> Maybe.map (recentPlaces model)
                        |> Maybe.withDefault []
                        |> List.any (\p -> url.path == "/w/" ++ p.slug)
                   )

        _ ->
            False


{-| The other workspaces the phone's bar offers, for the reader in the
workspace `place`.
-}
recentPlaces : Model -> Session.Place -> List Session.Place
recentPlaces model place =
    case model.session.me |> Maybe.andThen .id |> Maybe.andThen Recents.key of
        Just key ->
            Recents.buttons
                { here = place.id
                , places = Session.workspaces model.session
                , kept = Dict.get key model.opened |> Maybe.withDefault []
                }

        Nothing ->
            []


{-| What there is to read elsewhere (`News`): an event in, its effect run.
-}
newsStep : News.Event -> Model -> ( Model, Cmd Msg )
newsStep event model =
    let
        ( next, effect ) =
            News.step event model.news
    in
    ( { model | news = next }
    , case effect of
        News.NoEffect ->
            Cmd.none

        News.Ask n slugs ->
            Workspaces.news model.session
                slugs
                (\answer ->
                    case answer of
                        Err (Api.ApiError refusal) ->
                            if refusal.code == "rate_limited" then
                                NewsEvent (News.Limited n)

                            else
                                NewsAnswered n slugs Nothing

                        _ ->
                            NewsAnswered n slugs (Result.toMaybe answer)
                )

        News.Wait timer ms ->
            Process.sleep (toFloat ms) |> Task.perform (\_ -> NewsEvent (News.Due timer))
    )


{-| Who reads, and where: a workspace's page is the one place with a
switcher.
-}
syncNews : Model -> ( Model, Cmd Msg )
syncNews model =
    newsStep
        (News.At
            { who = Session.username model.session
            , here = Maybe.map .slug model.bell
            , others = List.length (Session.workspaces model.session) > 1
            }
        )
        model


{-| The workspace the reader has just gone from keeps what its bell said.
-}
leftNews : Model -> Model -> ( Model, Cmd Msg )
leftNews before model =
    case before.bell of
        Just b ->
            if Maybe.map .slug model.bell == Just b.slug then
                ( model, Cmd.none )

            else
                case Bell.known b.bell of
                    Just n ->
                        newsStep (News.Left b.slug n) model

                    Nothing ->
                        ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


startBell : Session.Place -> Model -> ( Model, Cmd Msg )
startBell place model =
    let
        ( bell, cmd ) =
            Bell.init (workspaceConfig model place) 0
    in
    ( { model | bell = Just { slug = place.slug, bell = bell } }, Cmd.map (bellMsg bell) cmd )


{-| The workspace a reader holds by its slug (a member's alone).
-}
placeOf : Session -> String -> Maybe Session.Place
placeOf session slug =
    if Session.isAccount session then
        Session.workspaces session |> List.filter (\p -> p.slug == slug) |> List.head

    else
        Nothing


{-| What a workspace's page is told (`Workspace.Config`): where its API,
its page and its socket topics are, who is reading and their role there,
the session's current token, and which sections this build shows.
-}
workspaceConfig : Model -> Session.Place -> Workspace.Config.Config
workspaceConfig model place =
    let
        d =
            Workspace.Config.defaults

        session =
            model.session
    in
    { d
        | csrf = session.csrf
        , csrfRefresh = Just "/papi/me"
        , apiBase = "/papi/workspaces/" ++ place.slug
        , pageBase = Route.workspaceBase place.slug
        , topicPrefix = "w:" ++ place.id
        , slug = place.slug
        , origin = model.origin
        , reader =
            { name = Session.username session |> Maybe.withDefault ""
            , role =
                case place.role of
                    Session.Owner ->
                        Workspace.Menu.Owner

                    Session.Member ->
                        Workspace.Menu.Member
            }
        , workspaceId = place.id
        , workspaceName = place.name
        , readerId = session.me |> Maybe.andThen .id |> Maybe.withDefault ""
        , deployerName = Workspace.Config.deployerDefault
        , sections = Sections.shipped
        , visit = model.visits
        , tab = model.tab
    }


signInOut : SignIn.Out -> Maybe ( Session.User, Maybe String )
signInOut out =
    case out of
        SignIn.SignedIn user csrf ->
            Just ( user, Just csrf )

        SignIn.Renamed user ->
            Just ( user, Nothing )

        _ ->
            Nothing


{-| An account as an answer has it, but for a photo known by then to be newer.
-}
withAccount : Model -> Maybe Session.User -> Session -> Session
withAccount model user session =
    let
        next =
            Session.withUser user session
    in
    case ( model.photoKnown, session.me ) of
        ( True, Just me ) ->
            Session.withPhoto (Maybe.withDefault "" me.id) me.photo next

        _ ->
            next


{-| The reader's photo as the workspace's page has it (heard live, or read
there), on the account button too.
-}
samePhoto : Model -> Model
samePhoto model =
    case model.page of
        WorkspacePage current ->
            case Chat.ownPhoto current.chat of
                Just ( id, photo ) ->
                    if Maybe.andThen .photo model.session.me == photo then
                        model

                    else
                        { model | session = Session.withPhoto id photo model.session, photoKnown = True }

                Nothing ->
                    model

        _ ->
            model


{-| The people, as the workspace's page knows them.
-}
faces : Model -> Person.Faces
faces model =
    case model.page of
        WorkspacePage current ->
            Chat.faces current.chat

        _ ->
            \known -> { id = known.id, name = known.name, src = Nothing, online = False }


{-| Whether the reader is online to others, as the workspace's page has heard;
anywhere else nobody is there to be online to.
-}
ownOnline : Model -> Bool
ownOnline model =
    case model.page of
        WorkspacePage current ->
            Chat.ownOnline current.chat

        _ ->
            False


{-| This browser's time zone, sent if `Zone` says it is to be: asked after
every message, so however the reader signed in.
-}
syncZone : Model -> ( Model, Cmd Msg )
syncZone model =
    case Zone.next model.zone of
        Just ( zone, here ) ->
            ( { model | zone = zone }, Auth.sayZone model.session here ZoneSaid )

        Nothing ->
            ( model, Cmd.none )


ownZone : Model -> Maybe (Maybe String)
ownZone model =
    case model.page of
        WorkspacePage current ->
            Chat.ownZone current.chat

        _ ->
            Nothing


{-| The account a sign-in (or a rename) just named, and the fresh
session's CSRF token when a sign-in brought one.
-}
signedIn : Maybe ( Session.User, Maybe String ) -> Model -> Model
signedIn account model =
    case account of
        Just ( user, csrf ) ->
            { model | session = model.session |> withAccount model (Just user) |> Session.withCsrf (Maybe.withDefault "" csrf), zone = Zone.told (Just user.zone) model.zone }

        Nothing ->
            model


currentPath : Model -> String
currentPath model =
    case model.route of
        Route.Workspace slug at ->
            WRoute.toPath (Route.workspaceBase slug) at

        Route.NewWorkspace ->
            "/new"

        _ ->
            "/"


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ shellKeys model
        , Sub.map PhotoMsg Photo.subscriptions
        , Browser.Events.onResize (\w _ -> Resized w)
        , Browser.Events.onVisibilityChange (\v -> NewsEvent (News.Looked (v == Browser.Events.Visible)))
        , News.Live.nudges (News.Nudged >> NewsEvent)
        , Zone.seen ZoneSeen
        , case model.page of
            WorkspacePage current ->
                Sub.map (chatMsg current.chat) (Chat.subscriptions current.chat)

            _ ->
                Sub.none
        , case model.bell of
            Just b ->
                Sub.map (bellMsg b.bell) (Bell.subscriptions b.bell)

            Nothing ->
                Sub.none
        ]


shellKeys : Model -> Sub Msg
shellKeys model =
    if Photo.isOpen model.photo || model.dialog /= Nothing || model.menu /= Nothing || model.chrome.drawer then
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
            WorkspacePage current ->
                Route.title (placeOf model.session current.slug |> Maybe.map .name) model.route

            -- An address the reader may not see (or one that names
            -- nothing) says what the server's unknown page says.
            NotFoundPage ->
                Route.title Nothing Route.NotFound

            _ ->
                Route.title Nothing model.route
    , body =
        [ Shell.view
            { session = model.session
            , online = ownOnline model
            , frame = frame model
            , bell =
                case ( model.bell, model.session.me ) of
                    ( Just b, _ ) ->
                        Shell.Bell (Html.map (bellMsg b.bell) (Bell.view (faces model) b.bell))

                    ( Nothing, Nothing ) ->
                        Shell.HeldBell

                    ( Nothing, Just me ) ->
                        if me.signedIn then
                            Shell.HeldBell

                        else
                            Shell.NoBell
            , open = model.menu
            , onToggle = ToggledMenu
            , onClose = ClosedMenus
            , onLogIn = PressedLogIn
            , onLogOut = PressedLogOut
            , onLogOutEverywhere = PressedLogOutEverywhere
            , onPhoto = PressedPhoto
            , onPhotoRemove = PressedPhotoRemove
            }
            [ viewPage model ]
        , case model.dialog of
            Just signIn ->
                Dialog.view
                    { id = "signin-dialog", closeId = "signin-close", label = "Log in", heading = "LOG IN", onClose = ClosedDialog }
                    [ Html.map DialogMsg (SignIn.view model.session signIn) ]

            Nothing ->
                Html.text ""
        , Html.map PhotoMsg (Photo.view { me = Shell.reader False model.session, role = roleHere model } model.photo)
        ]
    }


{-| The chip beside the reader's name in the workspace on screen.
-}
roleHere : Model -> Maybe String
roleHere model =
    case model.route of
        Route.Workspace slug _ ->
            placeOf model.session slug |> Maybe.map (.role >> Session.roleLabel >> String.toUpper)

        _ ->
            Nothing


{-| The chrome a page sits in: a workspace's (its top bar, or the phone's slim bar and drawer), for a member at
its address while its page is up or held; the plain bar anywhere else.
-}
frame : Model -> Shell.Frame Msg
frame model =
    case ( model.route, model.page ) of
        ( Route.Workspace slug at, WorkspacePage current ) ->
            workspaceFrame model slug at (Chat.liveVersion current.chat)

        ( Route.Workspace slug at, WorkspaceHeld ) ->
            workspaceFrame model slug at Nothing

        _ ->
            Shell.Plain


workspaceFrame : Model -> String -> WRoute.Route -> Maybe String -> Shell.Frame Msg
workspaceFrame model slug at live =
    case placeOf model.session slug of
        Just place ->
            let
                unread =
                    model.bell |> Maybe.map (.bell >> Bell.unread) |> Maybe.withDefault 0
            in
            Shell.InWorkspace
                { place = place
                , places = Session.workspaces model.session
                , recent = recentPlaces model place
                , hopHeld = model.hop.held
                , unread = News.unread model.news
                , elsewhere = News.elsewhere model.news (List.map .slug (Session.workspaces model.session))
                , pageBase = Route.workspaceBase slug
                , entries = Sections.visible Sections.shipped
                , active = Sections.activeFor at
                , settingsActive = at == WRoute.Settings
                , count = Topbar.counts { unread = unread, live = live }
                , nested = always []
                , onPick = PickedSection
                , onSettings = ChromeMsg Chrome.Picked
                , width = model.width
                , drawer = model.chrome.drawer
                , onDrawer =
                    \open ->
                        ChromeMsg
                            (if open then
                                Chrome.OpenDrawer

                             else
                                Chrome.CloseDrawer
                            )
                , onTrap = Trapped
                }

        Nothing ->
            Shell.Plain


viewPage : Model -> Html Msg
viewPage model =
    case model.page of
        HomePage home ->
            Html.map HomeMsg (Home.view model.session home)

        NewPage new ->
            Html.map NewMsg (NewWorkspace.view model.session new)

        WorkspacePage current ->
            Html.map (chatMsg current.chat) (Chat.view current.chat)

        WorkspaceHeld ->
            Html.div [ class "av-chat-held", Html.Attributes.attribute "aria-busy" "true" ] []

        LoginPage login ->
            Html.map LoginMsg (Login.view model.session login)

        InvitePage invite ->
            Html.map InviteMsg (Invite.view model.session invite)

        NotFoundPage ->
            Html.p [ id "not-found", class "av-missing" ] [ Html.text "Nothing is here." ]


{-| The list of workspaces after something done in one the reader has gone on
from (`Workspace.Page.behind`).
-}
behind : Workspace.Config.From -> Chat.Msg -> Session -> Session
behind from sub session =
    case Chat.behind sub of
        Chat.Gone ->
            Session.dropPlace from.slug session

        Chat.LogoChanged logo ->
            Session.withLogo from.slug logo session

        _ ->
            session
