module ShellTest exposing (suite)

{-| A workspace's frame (decision 14): one top bar on a wide screen, the
slim bar and its drawer on a phone, both views over the ONE sections
list; the workspace's settings, reached from the account; the two-pane
frame every section shares. Which entries are drawn, per what the build
ships and the reader's role; the entry an address lights; what an entry
counts; the fit rule (what goes in More); the drawer's state, message by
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


{-| The six sections, as the fit is checked with.
-}
six : List Topbar.Tab
six =
    tabsAt Sections.all Route.Inbox


owner : Session.Place
owner =
    { id = "1", slug = "acme", name = "Acme", role = Session.Owner, logo = Nothing, default = False }


{-| The whole frame, as the shell draws it.
-}
frame : { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool } -> Query.Single ()
frame f =
    frameOf owner f


{-| The frame of a workspace as given (its logo, whether it is the default).
-}
frameOf : Session.Place -> { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool } -> Query.Single ()
frameOf held f =
    let
        place =
            { held | role = f.role }
    in
    Shell.view
        { session = { csrf = "", me = Just { signedIn = True, username = Just "ann", workspaces = [ place ] }, signup = Session.SignupOpen }
        , frame =
            Shell.InWorkspace
                { place = place
                , places = [ place ]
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
        }
        [ Html.text "" ]
        |> Query.fromHtml


wide : { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool }
wide =
    { width = 1280, role = Session.Owner, at = Route.Inbox, open = Nothing, drawer = False }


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
            , test "the switcher's menu shows each workspace's own, and marks the default" <|
                \_ ->
                    frameOf { owner | logo = Just 41, default = True } { wide | open = Just Shell.Workspaces }
                        |> Query.find [ id "workspace-menu" ]
                        |> Query.has [ attribute (Html.Attributes.src "/papi/workspaces/acme/logo/41"), text "Default · Owner" ]
            ]
        , describe "the top bar"
            [ test "this build: Chat, Releases, Docs, Queries, Team and Skills, side by side, each its own entry" <|
                \_ -> keys (tabsAt Sections.shipped Route.Inbox) |> Expect.equal [ "inbox", "releases", "docs", "queries", "team", "skills" ]
            , test "every section shipped: My agent has no entry (it is a settings panel)" <|
                \_ -> keys (tabsAt Sections.all Route.Inbox) |> Expect.equal [ "inbox", "releases", "docs", "queries", "team", "skills" ]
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
            , test "an entry is as wide as its word and its padding: nothing reserved for a count" <|
                \_ -> List.map (.entry >> Topbar.tabWidth) (tabsAt Sections.shipped Route.Inbox) |> Expect.equal [ 32 + 25, 64 + 25, 32 + 25, 56 + 25, 32 + 25, 48 + 25 ]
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
        , describe "the fit rule"
            [ test "this build's six sections need 434: more than 768 has (368), where Team and Skills go in More" <|
                \_ ->
                    ( List.sum (List.map (.entry >> Topbar.tabWidth) six) + 4 * 5, Topbar.budget 768, Topbar.fit (Topbar.budget 768) six |> (\f -> ( keys f.shown, keys f.more )) )
                        |> Expect.equal ( 434, 368, ( [ "inbox", "releases", "docs", "queries" ], [ "team", "skills" ] ) )
            , test "where More comes and goes under 1024: two in it to 817, Skills alone to 833, none from 834" <|
                \_ ->
                    [ 768, 817, 818, 833, 834, 1023 ]
                        |> List.map (\w -> Topbar.fit (Topbar.budget w) six |> (.more >> keys))
                        |> Expect.equal [ [ "team", "skills" ], [ "team", "skills" ], [ "skills" ], [ "skills" ], [], [] ]
            , test "in less room: what fits beside More, the rest in it" <|
                \_ -> Topbar.fit 300 six |> (\f -> ( keys f.shown, keys f.more )) |> Expect.equal ( [ "inbox", "releases", "docs" ], [ "queries", "team", "skills" ] )
            , test "the row's room is the sum of its entries and the 4px between them, to the pixel" <|
                \_ -> [ Topbar.fit 434 six, Topbar.fit 433 six ] |> List.map (.more >> List.length) |> Expect.equal [ 0, 1 ]
            , test "More is a tab like the others: beside it, the entries and it use the room to the pixel" <|
                \_ ->
                    -- Chat, Releases, Docs, Queries (296 with their gaps), 4, More (57).
                    [ Topbar.fit 357 six, Topbar.fit 356 six ] |> List.map (.shown >> List.length) |> Expect.equal [ 4, 3 ]
            , test "from 1024 the row starts at the rail's edge and still ends before the right end, all six in it" <|
                \_ ->
                    List.range Topbar.railFrom 1400
                        |> List.filter
                            (\w ->
                                let
                                    f =
                                        Topbar.fit (Topbar.budget w) six

                                    rowEnd =
                                        Topbar.rowStart + List.sum (List.map (.entry >> Topbar.tabWidth) f.shown) + 4 * (List.length f.shown - 1)
                                in
                                not (List.isEmpty f.more) || rowEnd + 16 > w - 12 - (44 + 120 + 8)
                            )
                        |> Expect.equal []
            , test "the row's room steps down where the row moves to the rail's edge, and six still fit on both sides" <|
                \_ ->
                    [ Topbar.budget 1023, Topbar.budget 1024 ]
                        |> List.map (\room -> ( room, List.length (Topbar.fit room six).more ))
                        |> Expect.equal [ ( 623, 0 ), ( 476, 0 ) ]
            , test "at every width from 768, the row (and More, when it is drawn) stays within its room" <|
                \_ ->
                    List.range 768 1400
                        |> List.filter
                            (\w ->
                                let
                                    f =
                                        Topbar.fit (Topbar.budget w) six

                                    used =
                                        List.sum (List.map (.entry >> Topbar.tabWidth) f.shown)
                                            + 4
                                            * (List.length f.shown - 1)
                                            + (if List.isEmpty f.more then
                                                0

                                               else
                                                4 + 57
                                              )
                                in
                                used > Topbar.budget w
                            )
                        |> Expect.equal []
            , test "More is drawn only when something is in it, and lit when the page is in it" <|
                \_ ->
                    let
                        lit =
                            List.map (\t -> { t | active = t.entry.key == "queries" }) six

                        moreBar =
                            Topbar.view { pageBase = "/w/acme", fit = Topbar.fit 300 lit, moreOpen = True, onMore = (), onPick = always () }
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> frame wide |> Query.findAll [ id "nav-more" ] |> Query.count (Expect.equal 0)
                        , \_ -> moreBar |> Query.find [ id "nav-more" ] |> Query.has [ class "is-on" ]
                        , \_ -> moreBar |> Query.find [ id "more-menu" ] |> Query.has [ id "nav-queries", id "nav-team", id "nav-skills" ]
                        , \_ -> moreBar |> Query.find [ id "more-menu" ] |> Query.find [ id "nav-team" ] |> Query.children [] |> Query.count (Expect.equal 1)
                        ]
                        ()
            ]
        , describe "the phone's drawer"
            [ test "open: the switcher, the sections, Settings, the account" <|
                \_ -> frame { wide | width = 390, drawer = True } |> Query.find [ id "drawer" ] |> Query.has [ id "workspace-button", id "nav-inbox", id "nav-releases", id "nav-skills", id "nav-settings", id "account-button" ]
            , test "its rows are the list's" <|
                \_ ->
                    Drawer.rows { pageBase = "/w/acme", entries = Sections.visible Sections.shipped, active = Just Chat, count = always Nothing, nested = always [], onPick = always (), settingsActive = False, onSettings = (), switcher = Html.text "", account = Html.text "" }
                        |> List.map (\r -> ( r.entry.key, r.active ))
                        |> Expect.equal [ ( "inbox", True ), ( "releases", False ), ( "docs", False ), ( "queries", False ), ( "team", False ), ( "skills", False ) ]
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
                            TwoPane.view { side = TwoPane.RailLeft, width = width, open = False, railLabel = "Things", rail = [ Html.text "rail" ], contentAttrs = [], content = [ Html.text "content" ], over = [] }
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> pane TwoPane.WithRail |> Query.find [ tag "aside" ] |> Query.has [ text "rail", attribute (Html.Attributes.attribute "aria-label" "Things") ]
                        , \_ -> pane TwoPane.Whole |> Query.findAll [ tag "aside" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "the rail on the right is one property" <|
                \_ ->
                    TwoPane.view { side = TwoPane.RailRight, width = TwoPane.WithRail, open = True, railLabel = "Things", rail = [], contentAttrs = [], content = [], over = [] }
                        |> Query.fromHtml
                        |> Query.has [ class "is-rail-right", class "is-open" ]
            ]
        ]
