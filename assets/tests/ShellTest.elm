module ShellTest exposing (suite)

{-| A workspace's frame (decision 14): one top bar on a wide screen, the
slim bar and its drawer on a phone, both views over the ONE sections
list; the workspace's settings, reached from the account; the two-pane
frame every section shares. Which entries are drawn, per what the build
ships and the reader's role; the entry an address lights; what an entry
counts; which bar a width draws; the drawer's state, message by
message; the settings' panels.
-}

import Expect
import Html
import Html.Attributes
import Session
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Time
import Ui.Chrome as Chrome
import Ui.Drawer as Drawer
import Ui.Shell as Shell
import Ui.Topbar as Topbar
import Ui.TwoPane as TwoPane
import Workspace.Config as Config
import Workspace.Route as Route
import Workspace.Sections as Sections exposing (Section(..))
import Workspace.Settings as Settings


tabsAt : List Section -> Route.Route -> List Topbar.Tab
tabsAt shown at =
    Sections.visible shown
        |> List.map (\e -> { entry = e, active = Just e.section == Sections.activeFor at })


keys : List Topbar.Tab -> List String
keys =
    List.map (.entry >> .key)


owner : Session.Place
owner =
    { id = "1", slug = "acme", name = "Acme", role = Session.Owner, logo = Nothing, default = False }


{-| The whole frame, as the shell draws it.
-}
frame : { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool, photo : Maybe Int } -> Query.Single ()
frame f =
    frameOf owner f


{-| The frame of a workspace as given (its logo, whether it is the default).
-}
frameOf : Session.Place -> { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool, photo : Maybe Int } -> Query.Single ()
frameOf held f =
    frameAmong [] (always 0) held f


{-| The frame of a workspace among others, with what each has to read.
-}
frameAmong : List Session.Place -> (String -> Int) -> Session.Place -> { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool, photo : Maybe Int } -> Query.Single ()
frameAmong others unread held f =
    let
        place =
            { held | role = f.role }
    in
    Shell.view
        { session = { csrf = "", me = Just { signedIn = True, username = Just "ann", workspaces = [ place ], id = Just "u-ann", photo = f.photo }, signup = Session.SignupOpen }
        , online = False
        , frame =
            Shell.InWorkspace
                { place = place
                , places = place :: others
                , unread = unread
                , elsewhere = List.any (\p -> unread p.slug > 0) others
                , pageBase = "/w/acme"
                , entries = Sections.visible Sections.shipped
                , active = Sections.activeFor f.at
                , settingsActive = f.at == Route.Settings
                , count = Topbar.counts { unread = 3, live = Just "v12" }
                , nested = always []
                , onPick = always ()
                , onSettings = ()
                , width = f.width
                , drawer = f.drawer
                , onDrawer = always ()
                , onTrap = always ()
                }
        , bell = Shell.HeldBell
        , open = f.open
        , onToggle = always ()
        , onClose = ()
        , onLogIn = ()
        , onLogOut = ()
        , onLogOutEverywhere = ()
        , onPhoto = ()
        , onPhotoRemove = ()
        }
        [ Html.text "" ]
        |> Query.fromHtml


wide : { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool, photo : Maybe Int }
wide =
    { width = 1280, role = Session.Owner, at = Route.Inbox, open = Nothing, drawer = False, photo = Nothing }


suite : Test
suite =
    describe "a workspace's frame"
        [ describe "a workspace's tile"
            [ test "the switcher shows the workspace's logo, read at its version's address, in a fixed box" <|
                \_ ->
                    frameOf { owner | logo = Just 41 } wide
                        |> Query.find [ id "workspace-button" ]
                        |> Query.find [ class "av-logo", class "is-20" ]
                        |> Query.has [ tag "img", attribute (Html.Attributes.src "/papi/workspaces/acme/logo/41"), attribute (Html.Attributes.attribute "data-fallback" "/favicon.svg") ]
            , test "with no logo, Aveline's mark stands in, in the same box" <|
                \_ ->
                    frame wide
                        |> Query.find [ id "workspace-button" ]
                        |> Query.find [ class "av-logo", class "is-20" ]
                        |> Query.has [ tag "img", attribute (Html.Attributes.src "/favicon.svg") ]
            , test "the phone's slim bar shows it beside the name" <|
                \_ ->
                    frameOf { owner | logo = Just 41 } { wide | width = 390 }
                        |> Query.find [ class "av-slim" ]
                        |> Query.has [ attribute (Html.Attributes.src "/papi/workspaces/acme/logo/41") ]
            , test "the switcher's menu shows each workspace's own; no word of the default or of a role" <|
                \_ ->
                    frameAmong [ { owner | slug = "oskol", name = "oskol", role = Session.Member } ] (always 0) { owner | logo = Just 41, default = True } { wide | open = Just Shell.Workspaces }
                        |> Query.find [ id "workspace-menu" ]
                        |> Expect.all
                            ([ Query.has [ attribute (Html.Attributes.src "/papi/workspaces/acme/logo/41") ]
                             , Query.has [ attribute (Html.Attributes.attribute "aria-label" "Acme") ]
                             , Query.has [ attribute (Html.Attributes.attribute "aria-label" "oskol") ]
                             ]
                                ++ List.map (\word -> Query.hasNot [ text word ]) [ "Default", "Owner", "Member" ]
                            )
            ]
        , describe "news in another workspace" <|
            let
                menu f others =
                    frameAmong (List.map (\( slug, _ ) -> { owner | slug = slug, name = slug }) others)
                        (\slug -> List.filter (Tuple.first >> (==) slug) others |> List.map Tuple.second |> List.sum)
                        owner
                        f

                named what name =
                    Query.find [ id what ] >> Query.has [ attribute (Html.Attributes.attribute "aria-label" name) ]

                open =
                    { wide | open = Just Shell.Workspaces }

                row slug =
                    Query.find [ attribute (Html.Attributes.attribute "data-slug" slug) ]
            in
            [ test "a row has the bell's badge, capped as the bell's is, and says the whole number" <|
                \_ ->
                    Expect.all
                        [ row "oskol" >> Query.has [ class "av-count", text "3", attribute (Html.Attributes.attribute "aria-label" "oskol, 3 new") ]
                        , row "big" >> Query.has [ class "av-count", text "9+", attribute (Html.Attributes.attribute "aria-label" "big, 120 new") ]
                        , row "none" >> Query.hasNot [ class "av-count" ]
                        , row "acme" >> Query.hasNot [ class "av-count" ]
                        ]
                        (menu open [ ( "oskol", 3 ), ( "big", 120 ), ( "none", 0 ) ])
            , test "every row keeps the badge's room" <|
                \_ -> menu open [ ( "oskol", 3 ), ( "none", 0 ) ] |> Query.findAll [ class "av-menu-count" ] |> Query.count (Expect.equal 3)
            , test "closed, the switcher has the dot and says so; drawn and unlit with none" <|
                \_ ->
                    Expect.all
                        [ \_ -> menu wide [ ( "oskol", 3 ) ] |> named "workspace-button" "Workspace: Acme, news in another workspace"
                        , \_ -> menu wide [ ( "oskol", 3 ) ] |> Query.find [ id "workspace-button" ] |> Query.has [ class "av-menu-dot", class "is-on" ]
                        , \_ -> menu wide [ ( "oskol", 0 ) ] |> named "workspace-button" "Workspace: Acme"
                        , \_ -> menu wide [ ( "oskol", 0 ) ] |> Query.find [ class "av-menu-dot" ] |> Query.hasNot [ class "is-on" ]
                        ]
                        ()
            , test "a phone: the dot is on the menu button too, the switcher being in the drawer" <|
                \_ ->
                    Expect.all
                        [ \_ -> menu { wide | width = 390 } [ ( "oskol", 3 ) ] |> named "nav-open" "Menu, news in another workspace"
                        , \_ -> menu { wide | width = 390 } [ ( "oskol", 3 ) ] |> Query.find [ id "nav-open" ] |> Query.has [ class "is-on" ]
                        , \_ -> menu { wide | width = 390 } [ ( "oskol", 0 ) ] |> named "nav-open" "Menu"
                        , \_ -> menu { open | width = 390, drawer = True } [ ( "oskol", 3 ) ] |> row "oskol" |> Query.has [ class "av-count", text "3" ]
                        ]
                        ()
            ]
        , describe "the top bar"
            [ test "this build: Chat, Releases, Docs, Queries, Team, Skills and Search, side by side, each its own entry" <|
                \_ -> keys (tabsAt Sections.shipped Route.Inbox) |> Expect.equal [ "inbox", "releases", "docs", "queries", "team", "skills", "search" ]
            , test "every section shipped: My agent has no entry (it is a settings panel)" <|
                \_ -> keys (tabsAt Sections.all Route.Inbox) |> Expect.equal [ "inbox", "releases", "docs", "queries", "team", "skills", "search" ]
            , test "a section not shipped is not drawn" <|
                \_ -> keys (tabsAt [ Chat ] Route.Inbox) |> Expect.equal [ "inbox" ]
            , test "an owner's bar and a member's are the same: the sections, the bell, the account; no Connect agent" <|
                \_ ->
                    Expect.all
                        [ \_ -> frame wide |> Query.has [ id "nav-inbox", id "nav-releases", id "account-button" ]
                        , \_ -> frame { wide | role = Session.Member } |> Query.has [ id "nav-inbox", id "nav-releases", id "account-button" ]
                        , \_ -> frame wide |> Query.findAll [ id "nav-connect" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "the account's menu: Settings above Log out, for an owner and a member" <|
                \_ ->
                    Expect.all
                        [ \_ -> frame { wide | open = Just Shell.Account } |> Query.find [ id "account-settings" ] |> Query.has [ attribute (Html.Attributes.href "/w/acme/settings") ]
                        , \_ -> frame { wide | open = Just Shell.Account, role = Session.Member } |> Query.has [ id "account-settings", id "account-logout", id "account-logout-everywhere" ]
                        , \_ -> frame { wide | open = Just Shell.Account } |> Query.find [ id "account-photo" ] |> Query.has [ text "Add a photo" ]
                        , \_ -> frame { wide | open = Just Shell.Account } |> Query.hasNot [ id "account-photo-remove" ]
                        , \_ -> frame { wide | open = Just Shell.Account, photo = Just 4 } |> Query.find [ id "account-photo" ] |> Query.has [ text "Change photo" ]
                        , \_ -> frame { wide | open = Just Shell.Account, photo = Just 4 } |> Query.has [ id "account-photo-remove" ]
                        , \_ -> frame { wide | photo = Just 4 } |> Query.find [ id "account-button" ] |> Query.has [ attribute (Html.Attributes.src "/papi/me/photo/4") ]
                        ]
                        ()
            , test "wide: no slim bar, no drawer; narrow: the slim bar and no top bar" <|
                \_ ->
                    Expect.all
                        [ \_ -> frame wide |> Query.findAll [ id "nav-open" ] |> Query.count (Expect.equal 0)
                        , \_ -> frame { wide | width = 390 } |> Query.has [ id "nav-open", id "slim-name" ]
                        , \_ -> frame { wide | width = 390 } |> Query.findAll [ class "av-topbar" ] |> Query.count (Expect.equal 0)
                        , \_ -> frame { wide | width = 390 } |> Query.findAll [ id "drawer" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            ]
        , describe "the entry an address lights"
            [ test "each address its section; the settings and My agent none" <|
                \_ ->
                    [ Route.Inbox, Route.Thread 7, Route.Releases, Route.Release "v1", Route.Settings, Route.MyAgent, Route.Docs Route.DocList, Route.Docs (Route.DocPage "x"), Route.Docs Route.QueryList, Route.Skills, Route.Skill "x" ]
                        |> List.map Sections.activeFor
                        |> Expect.equal [ Just Chat, Just Chat, Just Releases, Just Releases, Nothing, Nothing, Just Docs, Just Docs, Just Queries, Just Skills, Just Skills ]
            , test "a thread lights Chat, and only Chat" <|
                \_ -> tabsAt Sections.shipped (Route.Thread 7) |> List.filter .active |> keys |> Expect.equal [ "inbox" ]
            , test "drawn: the lit entry says so" <|
                \_ ->
                    frame { wide | at = Route.Releases }
                        |> Query.find [ id "nav-releases" ]
                        |> Query.has [ class "is-on", attribute (Html.Attributes.attribute "aria-current" "page") ]
            , test "on the settings no section is lit" <|
                \_ -> frame { wide | at = Route.Settings } |> Query.findAll [ class "av-top-tab", class "is-on" ] |> Query.count (Expect.equal 0)
            ]
        , describe "what a drawer's row counts, and that the top bar shows no numbers"
            [ test "Chat its unread threads, Releases the live version, nothing else" <|
                \_ ->
                    List.map (Topbar.counts { unread = 3, live = Just "v12" }) [ Chat, Releases, Docs, Queries, Team, Skills ]
                        |> Expect.equal [ Just "3", Just "v12", Nothing, Nothing, Nothing, Nothing ]
            , test "nothing unread: no count; past nine: 9+" <|
                \_ ->
                    [ Topbar.counts { unread = 0, live = Nothing } Chat, Topbar.counts { unread = 12, live = Nothing } Chat ]
                        |> Expect.equal [ Nothing, Just "9+" ]
            , test "the top bar's entries say their word alone, with 3 unread and v12 live" <|
                \_ ->
                    Expect.all
                        [ \_ -> frame wide |> Query.findAll [ id "nav-inbox-count" ] |> Query.count (Expect.equal 0)
                        , \_ -> frame wide |> Query.findAll [ id "nav-releases-count" ] |> Query.count (Expect.equal 0)
                        , \_ -> frame wide |> Query.find [ id "nav-inbox" ] |> Query.children [] |> Query.count (Expect.equal 1)
                        , \_ -> frame wide |> Query.find [ id "nav-releases" ] |> Query.has [ text "Releases" ]
                        , \_ -> frame wide |> Query.find [ id "nav-releases" ] |> Query.hasNot [ text "v12" ]
                        , \_ -> frame wide |> Query.find [ id "nav-inbox" ] |> Query.hasNot [ text "3" ]
                        ]
                        ()
            , test "the phone's drawer still counts: the unread threads and the live version" <|
                \_ ->
                    Expect.all
                        [ \_ -> frame { wide | width = 390, drawer = True } |> Query.find [ id "nav-inbox-count" ] |> Query.has [ text "3" ]
                        , \_ -> frame { wide | width = 390, drawer = True } |> Query.find [ id "nav-releases-count" ] |> Query.has [ text "v12" ]
                        ]
                        ()
            ]
        , describe "which bar is drawn (decision 17)"
            [ test "from 1024, where a section's two panes are side by side: the top bar, all seven sections in its row, no More" <|
                \_ ->
                    [ 1024, 1280, 1920 ]
                        |> List.map
                            (\w ->
                                frame { wide | width = w }
                                    |> Expect.all
                                        [ Query.find [ class "av-tabsbar" ] >> Query.children [] >> Query.count (Expect.equal 7)
                                        , Query.find [ class "av-tabsbar" ] >> Query.has [ id "nav-inbox", id "nav-releases", id "nav-docs", id "nav-queries", id "nav-team", id "nav-skills", id "nav-search" ]
                                        , Query.findAll [ id "nav-more" ] >> Query.count (Expect.equal 0)
                                        , Query.findAll [ id "nav-open" ] >> Query.count (Expect.equal 0)
                                        ]
                            )
                        |> (\checks -> Expect.all (List.map always checks) ())
            , test "under 1024 (a phone, a narrow window): the slim bar and its menu button, no top bar and no row" <|
                \_ ->
                    [ 320, 390, 768, 900, 1023 ]
                        |> List.map
                            (\w ->
                                frame { wide | width = w }
                                    |> Expect.all
                                        [ Query.has [ id "nav-open", id "slim-name" ]

                                        -- The Search Desk, a magnifier beside the bell.
                                        , Query.find [ id "slim-search" ] >> Query.has [ tag "a", attribute (Html.Attributes.href "/w/acme/search"), attribute (Html.Attributes.attribute "aria-label" "Search") ]
                                        , Query.findAll [ class "av-topbar" ] >> Query.count (Expect.equal 0)
                                        , Query.findAll [ class "av-tabsbar" ] >> Query.count (Expect.equal 0)
                                        , Query.findAll [ id "nav-more" ] >> Query.count (Expect.equal 0)
                                        ]
                            )
                        |> (\checks -> Expect.all (List.map always checks) ())
            , test "at 768 the drawer, open, holds every section, Settings and the account" <|
                \_ ->
                    frame { wide | width = 768, drawer = True }
                        |> Query.find [ id "drawer" ]
                        |> Query.has [ id "nav-inbox", id "nav-releases", id "nav-docs", id "nav-queries", id "nav-team", id "nav-skills", id "nav-settings", id "account-button" ]
            , test "the row is the list's entries, in order, the address's lit" <|
                \_ ->
                    Topbar.view { pageBase = "/w/acme", tabs = tabsAt Sections.all (Route.Skill "x"), onPick = always () }
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.children [] >> Query.count (Expect.equal 7)
                            , Query.find [ id "nav-search" ] >> Query.has [ attribute (Html.Attributes.href "/w/acme/search") ]
                            , Query.find [ id "nav-skills" ] >> Query.has [ class "is-on", attribute (Html.Attributes.href "/w/acme/skills") ]
                            , Query.findAll [ class "is-on" ] >> Query.count (Expect.equal 1)
                            ]
            ]
        , describe "the phone's drawer"
            [ test "open: the switcher, the sections, Settings, the account" <|
                \_ -> frame { wide | width = 390, drawer = True } |> Query.find [ id "drawer" ] |> Query.has [ id "workspace-button", id "nav-inbox", id "nav-releases", id "nav-skills", id "nav-settings", id "account-button" ]
            , test "its rows are the list's" <|
                \_ ->
                    Drawer.rows { pageBase = "/w/acme", entries = Sections.visible Sections.shipped, active = Just Chat, count = always Nothing, nested = always [], onPick = always (), settingsActive = False, onSettings = (), switcher = Html.text "", account = Html.text "" }
                        |> List.map (\r -> ( r.entry.key, r.active ))
                        |> Expect.equal [ ( "inbox", True ), ( "releases", False ), ( "docs", False ), ( "queries", False ), ( "team", False ), ( "skills", False ), ( "search", False ) ]
            , test "on the settings, its Settings row is lit" <|
                \_ -> frame { wide | width = 390, drawer = True, at = Route.Settings } |> Query.find [ id "nav-settings" ] |> Query.has [ class "is-on" ]
            , test "it opens with focus on the switcher; Escape closes it and gives focus back to the menu button" <|
                \_ ->
                    let
                        ( opened, onOpen ) =
                            Chrome.update Chrome.OpenDrawer Chrome.init

                        ( closed, onClose ) =
                            Chrome.update Chrome.PressedEscape opened
                    in
                    ( ( opened.drawer, onOpen ), ( closed.drawer, onClose ) )
                        |> Expect.equal ( ( True, Chrome.FocusOn "workspace-button" ), ( False, Chrome.FocusOn "nav-open" ) )
            , test "a tap beside it closes it too" <|
                \_ ->
                    Chrome.update Chrome.OpenDrawer Chrome.init
                        |> Tuple.first
                        |> Chrome.update Chrome.CloseDrawer
                        |> Tuple.mapFirst .drawer
                        |> Expect.equal ( False, Chrome.FocusOn "nav-open" )
            , test "choosing a section, or any move, closes it" <|
                \_ ->
                    let
                        open =
                            Chrome.update Chrome.OpenDrawer Chrome.init |> Tuple.first
                    in
                    [ Chrome.update Chrome.Picked open, Chrome.update Chrome.Navigated open ]
                        |> List.map (Tuple.mapFirst .drawer)
                        |> Expect.equal [ ( False, Chrome.NoEffect ), ( False, Chrome.NoEffect ) ]
            , test "Escape with it shut changes nothing" <|
                \_ -> Chrome.update Chrome.PressedEscape Chrome.init |> Expect.equal ( Chrome.init, Chrome.NoEffect )
            ]
        , describe "the settings"
            [ test "its panels, in order, from one list" <|
                \_ -> List.map .title Settings.panels |> Expect.equal [ "Workspace", "Agents", "Members and invites", "Connections", "Account" ]
            , test "Workspace (its logo) and Members and invites are an owner's alone" <|
                \_ ->
                    Expect.all
                        [ \_ -> Settings.visiblePanels True |> List.map .key |> Expect.equal [ "workspace", "agents", "invites", "connections", "account" ]
                        , \_ -> Settings.visiblePanels False |> List.map .key |> Expect.equal [ "agents", "connections", "account" ]
                        , \_ ->
                            Settings.view { owner = False, slug = "acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                                |> Html.div []
                                |> Query.fromHtml
                                |> Query.findAll [ id "settings-invites" ]
                                |> Query.count (Expect.equal 0)
                        , \_ ->
                            Settings.view { owner = False, slug = "acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                                |> Html.div []
                                |> Query.fromHtml
                                |> Query.findAll [ id "logo-upload" ]
                                |> Query.count (Expect.equal 0)
                        , \_ ->
                            Settings.view { owner = True, slug = "acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                                |> Html.div []
                                |> Query.fromHtml
                                |> Query.has [ id "settings-workspace", id "logo-upload", id "logo-current" ]
                        ]
                        ()
            , test "the account: Revoke my agent keys beside Log out everywhere, and a sentence that logging out never revokes them" <|
                \_ ->
                    Settings.view { owner = False, slug = "acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                        |> Html.div []
                        |> Query.fromHtml
                        |> Query.find [ id "settings-account" ]
                        |> Expect.all
                            [ Query.has [ id "settings-revoke-keys" ]
                            , Query.has [ text "Logging out never revokes an agent's key" ]
                            ]
            , test "an owner: the deployer's key to make or rotate" <|
                \_ ->
                    Settings.view { owner = True, slug = "acme", username = "ann", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                        |> Html.div []
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ id "settings-agents" ] >> Query.has [ id "av-connect-mint" ]
                            , Query.find [ id "settings-account" ] >> Query.has [ text "ann", id "settings-logout-everywhere" ]
                            ]
            , test "a member: who manages the deployer, no key to make" <|
                \_ ->
                    Settings.view { owner = False, slug = "acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                        |> Html.div []
                        |> Query.fromHtml
                        |> Query.find [ id "settings-agents" ]
                        |> Expect.all [ Query.has [ id "av-connect-owner-only" ], Query.hasNot [ id "av-connect-mint" ] ]
            , test "Log out everywhere is the shell's to do" <|
                \_ ->
                    Settings.view { owner = True, slug = "acme", username = "ann", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                        |> Html.div []
                        |> Query.fromHtml
                        |> Query.find [ id "settings-logout-everywhere" ]
                        |> Event.simulate Event.click
                        |> Event.toResult
                        |> Result.map (\m -> Settings.update m (Settings.init Config.defaults |> Tuple.first) |> (\( _, _, out ) -> out))
                        |> Expect.equal (Ok Settings.LogOutEverywhere)
            ]
        , describe "the two-pane frame every section shares"
            [ test "a rail and the content; the whole width has no rail" <|
                \_ ->
                    let
                        pane width =
                            TwoPane.view { side = TwoPane.RailLeft, width = width, open = False, railLabel = "Things", rail = [ Html.text "rail" ], contentAttrs = [], content = [ Html.text "content" ], over = [], covered = False }
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> pane TwoPane.WithRail |> Query.find [ tag "aside" ] |> Query.has [ text "rail", attribute (Html.Attributes.attribute "aria-label" "Things") ]
                        , \_ -> pane TwoPane.Whole |> Query.findAll [ tag "aside" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "the rail on the right is one property" <|
                \_ ->
                    TwoPane.view { side = TwoPane.RailRight, width = TwoPane.WithRail, open = True, railLabel = "Things", rail = [], contentAttrs = [], content = [], over = [], covered = False }
                        |> Query.fromHtml
                        |> Query.has [ class "is-rail-right", class "is-open" ]
            ]
        ]
