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
import Ui.Person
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
frame : { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool, photo : Maybe Int, held : Bool } -> Query.Single ()
frame f =
    frameOf owner f


{-| The frame of a workspace as given (its logo, whether it is the default).
-}
frameOf : Session.Place -> { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool, photo : Maybe Int, held : Bool } -> Query.Single ()
frameOf held f =
    frameAmong [] (always 0) held f


{-| The frame of a workspace among others, with what each has to read.
-}
frameAmong : List Session.Place -> (String -> Int) -> Session.Place -> { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool, photo : Maybe Int, held : Bool } -> Query.Single ()
frameAmong others unread held f =
    frameWith [] others unread held f


{-| The same, with the other workspaces opened on this device (the phone's
bar's buttons).
-}
frameWith : List Session.Place -> List Session.Place -> (String -> Int) -> Session.Place -> { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool, photo : Maybe Int, held : Bool } -> Query.Single ()
frameWith recent others unread held f =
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
                , recent = recent
                , hopHeld = f.held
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


wide : { width : Int, role : Session.Role, at : Route.Route, open : Maybe Shell.Menu, drawer : Bool, photo : Maybe Int, held : Bool }
wide =
    { width = 1280, role = Session.Owner, at = Route.Inbox, open = Nothing, drawer = False, photo = Nothing, held = False }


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
            , test "with no logo, its letter on its colour stands in, in the same box: two without a logo are told apart" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            frame wide
                                |> Query.find [ id "workspace-button" ]
                                |> Query.find [ class "av-logo", class "is-20" ]
                                |> Expect.all [ Query.has [ class "is-letter", text "A", class ("is-tint-" ++ String.fromInt (Ui.Person.hue "1")) ], Query.hasNot [ tag "img" ] ]
                        , \_ ->
                            frameAmong [ { owner | id = "w-2", slug = "oskol", name = " oskol" } ] (always 0) owner { wide | open = Just Shell.Workspaces }
                                |> Query.find [ id "workspace-menu" ]
                                |> Query.find [ attribute (Html.Attributes.attribute "data-slug" "oskol") ]
                                |> Query.has [ class "is-letter", text "O", class ("is-tint-" ++ String.fromInt (Ui.Person.hue "w-2")) ]
                        , \_ -> Ui.Person.hue "1" |> Expect.notEqual (Ui.Person.hue "w-2")
                        ]
                        ()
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
            , test "a phone: the switcher is in the bar and has the dot; the menu button says Menu and has none" <|
                \_ ->
                    Expect.all
                        [ \_ -> menu { wide | width = 390 } [ ( "oskol", 3 ) ] |> named "workspace-button" "Workspace: Acme, news in another workspace"
                        , \_ -> menu { wide | width = 390 } [ ( "oskol", 3 ) ] |> Query.find [ class "av-slim" ] |> Query.find [ id "workspace-button" ] |> Query.has [ class "av-menu-dot", class "is-on" ]
                        , \_ -> menu { wide | width = 390 } [ ( "oskol", 3 ) ] |> named "nav-open" "Menu"
                        , \_ -> menu { wide | width = 390 } [ ( "oskol", 3 ) ] |> Query.find [ id "nav-open" ] |> Query.hasNot [ class "av-menu-dot" ]
                        , \_ -> menu { open | width = 390 } [ ( "oskol", 3 ) ] |> Query.find [ class "av-slim" ] |> row "oskol" |> Query.has [ class "av-count", text "3" ]
                        ]
                        ()
            ]
        , describe "the phone's bar: the switcher and the other workspaces" <|
            let
                other slug =
                    { owner | id = "w-" ++ slug, slug = slug, name = slug }

                unread slug =
                    if slug == "oskol" then
                        3

                    else if slug == "quay" then
                        120

                    else
                        0

                bar recent others f =
                    frameWith (List.map other recent) (List.map other others) unread owner f |> Query.find [ class "av-slim" ]

                phone =
                    { wide | width = 390 }

                jumps =
                    Query.findAll [ class "av-hop" ]

                jump slug =
                    Query.find [ class "av-hop", attribute (Html.Attributes.attribute "data-slug" slug) ]
            in
            [ test "one workspace: the plain name, no switcher, no caret, no button" <|
                \_ ->
                    bar [] [] phone
                        |> Expect.all
                            [ Query.has [ id "slim-name", text "Acme" ]
                            , Query.findAll [ id "workspace-button" ] >> Query.count (Expect.equal 0)
                            , Query.findAll [ class "av-switch-chev" ] >> Query.count (Expect.equal 0)
                            , jumps >> Query.count (Expect.equal 0)
                            ]
            , test "two or more: the real switcher in the bar (its name, its caret, a menu button), and no plain name" <|
                \_ ->
                    bar [] [ "oskol" ] phone
                        |> Expect.all
                            [ Query.find [ id "workspace-button" ] >> Query.has [ tag "button", attribute (Html.Attributes.attribute "aria-haspopup" "menu"), attribute (Html.Attributes.attribute "aria-expanded" "false"), class "av-switch-chev" ]
                            , Query.find [ id "workspace-current" ] >> Query.has [ text "Acme" ]
                            , Query.findAll [ id "slim-name" ] >> Query.count (Expect.equal 0)
                            ]
            , test "its menu opens in the bar, the same menu: every workspace, New workspace, All workspaces" <|
                \_ ->
                    bar [] [ "oskol", "quay" ] { phone | open = Just Shell.Workspaces }
                        |> Expect.all
                            [ Query.find [ id "workspace-button" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-expanded" "true") ]
                            , Query.find [ id "workspace-menu" ] >> Query.has [ attribute (Html.Attributes.attribute "role" "menu"), id "workspace-new", id "workspace-all" ]
                            , Query.find [ id "workspace-menu" ] >> Query.findAll [ attribute (Html.Attributes.attribute "data-slug" "oskol") ] >> Query.count (Expect.equal 1)
                            ]
            , test "none opened here: no button; one: one; two: two, in the order given; each a link to its workspace" <|
                \_ ->
                    Expect.all
                        [ \_ -> bar [] [ "oskol", "quay" ] phone |> jumps |> Query.count (Expect.equal 0)
                        , \_ -> bar [ "oskol" ] [ "oskol", "quay" ] phone |> jumps |> Query.count (Expect.equal 1)
                        , \_ -> bar [ "quay", "oskol" ] [ "oskol", "quay" ] phone |> jumps |> Query.count (Expect.equal 2)
                        , \_ -> bar [ "quay", "oskol" ] [ "oskol", "quay" ] phone |> jumps |> Query.first |> Query.has [ tag "a", attribute (Html.Attributes.href "/w/quay") ]
                        , \_ -> bar [ "quay", "oskol" ] [ "oskol", "quay" ] phone |> jumps |> Query.index 1 |> Query.has [ attribute (Html.Attributes.href "/w/oskol") ]
                        ]
                        ()
            , test "a button is the workspace's tile and its bell's count, capped as the bell's; its name says the whole" <|
                \_ ->
                    bar [ "oskol", "quay" ] [ "oskol", "quay", "shed" ] phone
                        |> Expect.all
                            [ jump "oskol" >> Query.has [ class "av-logo", class "is-32", class "is-letter", text "O", class "av-count", text "3", attribute (Html.Attributes.attribute "aria-label" "Switch to oskol, 3 new") ]
                            , jump "quay" >> Query.has [ class "av-count", text "9+", attribute (Html.Attributes.attribute "aria-label" "Switch to quay, 120 new") ]
                            ]
            , test "nothing unread: no count, and the name says only where it goes; a logo is the logo" <|
                \_ ->
                    frameWith [ { owner | id = "w-9", slug = "shed", name = "shed", logo = Just 7 } ] [ { owner | id = "w-9", slug = "shed", name = "shed", logo = Just 7 } ] unread owner phone
                        |> Query.find [ class "av-hop" ]
                        |> Expect.all
                            [ Query.has [ attribute (Html.Attributes.attribute "aria-label" "Switch to shed"), attribute (Html.Attributes.src "/papi/workspaces/shed/logo/7") ]
                            , Query.hasNot [ class "av-count" ]
                            ]
            , test "the switcher's dot is for the workspaces with no button: a button says its own" <|
                \_ ->
                    Expect.all
                        [ \_ -> bar [ "oskol" ] [ "oskol", "shed" ] phone |> Query.find [ id "workspace-button" ] |> Expect.all [ Query.hasNot [ class "is-on" ], Query.has [ attribute (Html.Attributes.attribute "aria-label" "Workspace: Acme") ] ]
                        , \_ -> bar [ "shed" ] [ "oskol", "shed" ] phone |> Query.find [ id "workspace-button" ] |> Query.has [ class "is-on", attribute (Html.Attributes.attribute "aria-label" "Workspace: Acme, news in another workspace") ]
                        , \_ -> bar [ "oskol", "shed" ] [ "oskol", "shed", "quay" ] phone |> Query.find [ id "workspace-button" ] |> Query.has [ class "is-on" ]
                        ]
                        ()
            , test "two buttons are marked, for the narrowest screens to drop the name; search and the bell are always there" <|
                \_ ->
                    Expect.all
                        [ \_ -> bar [ "oskol", "quay" ] [ "oskol", "quay" ] phone |> Query.has [ class "av-slim-where", class "is-two", id "slim-search", class "av-bell" ]
                        , \_ -> bar [ "oskol" ] [ "oskol", "quay" ] phone |> Query.find [ class "av-slim-where" ] |> Query.hasNot [ class "is-two" ]
                        , \_ -> bar [] [] phone |> Query.has [ class "is-one", id "slim-search", class "av-bell" ]
                        ]
                        ()
            , test "the buttons are a group of their own after the switcher (held to the right, the first nearest search); tapped, they take no tap for a moment" <|
                \_ ->
                    Expect.all
                        [ \_ -> bar [ "quay", "oskol" ] [ "oskol", "quay" ] phone |> Query.find [ class "av-hops" ] |> Query.children [ class "av-hop" ] |> Query.count (Expect.equal 2)
                        , \_ -> bar [ "quay", "oskol" ] [ "oskol", "quay" ] phone |> Query.find [ class "av-slim-where" ] |> Query.children [] |> Query.index 1 |> Query.has [ class "av-hops" ]
                        , \_ -> bar [ "oskol" ] [ "oskol" ] phone |> Query.find [ class "av-hops" ] |> Query.hasNot [ class "is-held" ]
                        , \_ -> bar [ "oskol" ] [ "oskol" ] { phone | held = True } |> Query.find [ class "av-hops" ] |> Query.has [ class "is-held" ]
                        ]
                        ()
            , test "a wide screen has the switcher as before and no button" <|
                \_ -> frameWith [ other "oskol" ] [ other "oskol" ] unread owner wide |> Expect.all [ jumps >> Query.count (Expect.equal 0), Query.has [ id "workspace-button" ] ]
            , test "the drawer holds the switcher only for a reader in one workspace; focus goes to its first control" <|
                \_ ->
                    Expect.all
                        [ \_ -> frameWith [] [] unread owner { phone | drawer = True } |> Query.find [ id "drawer" ] |> Query.has [ id "workspace-button" ]
                        , \_ -> frameWith [] [ other "oskol" ] unread owner { phone | drawer = True } |> Query.find [ id "drawer" ] |> Query.findAll [ id "workspace-button" ] |> Query.count (Expect.equal 0)
                        , \_ -> frameWith [] [ other "oskol" ] unread owner { phone | drawer = True } |> Query.findAll [ id "workspace-button" ] |> Query.count (Expect.equal 1)
                        , \_ -> Shell.drawerFirst { places = [ owner ], entries = Sections.visible Sections.shipped } |> Expect.equal "workspace-button"
                        , \_ -> Shell.drawerFirst { places = [ owner, other "oskol" ], entries = Sections.visible Sections.shipped } |> Expect.equal "nav-inbox"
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
            , test "it opens with focus on its first control; Escape closes it and gives focus back to the menu button" <|
                \_ ->
                    let
                        ( opened, onOpen ) =
                            Chrome.update Chrome.OpenDrawer Chrome.init

                        ( closed, onClose ) =
                            Chrome.update Chrome.PressedEscape opened
                    in
                    ( ( opened.drawer, onOpen ), ( closed.drawer, onClose ) )
                        |> Expect.equal ( ( True, Chrome.FocusFirst ), ( False, Chrome.FocusOn "nav-open" ) )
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
                            Settings.view { owner = False, slug = "acme", id = "1", name = "Acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                                |> Html.div []
                                |> Query.fromHtml
                                |> Query.findAll [ id "settings-invites" ]
                                |> Query.count (Expect.equal 0)
                        , \_ ->
                            Settings.view { owner = False, slug = "acme", id = "1", name = "Acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                                |> Html.div []
                                |> Query.fromHtml
                                |> Query.findAll [ id "logo-upload" ]
                                |> Query.count (Expect.equal 0)
                        , \_ ->
                            Settings.view { owner = True, slug = "acme", id = "1", name = "Acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                                |> Html.div []
                                |> Query.fromHtml
                                |> Query.has [ id "settings-workspace", id "logo-upload", id "logo-current" ]
                        ]
                        ()
            , test "the logo's panel shows what stands in for none: the workspace's letter" <|
                \_ ->
                    Settings.view { owner = True, slug = "acme", id = "1", name = "Acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                        |> Html.div []
                        |> Query.fromHtml
                        |> Query.find [ id "logo-current" ]
                        |> Expect.all [ Query.has [ class "is-letter", class "is-64", text "A" ], Query.hasNot [ tag "img" ] ]
            , test "the account: Revoke my agent keys beside Log out everywhere, and a sentence that logging out never revokes them" <|
                \_ ->
                    Settings.view { owner = False, slug = "acme", id = "1", name = "Acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                        |> Html.div []
                        |> Query.fromHtml
                        |> Query.find [ id "settings-account" ]
                        |> Expect.all
                            [ Query.has [ id "settings-revoke-keys" ]
                            , Query.has [ text "Logging out never revokes an agent's key" ]
                            ]
            , test "an owner: the deployer's key to make or rotate" <|
                \_ ->
                    Settings.view { owner = True, slug = "acme", id = "1", name = "Acme", username = "ann", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                        |> Html.div []
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ id "settings-agents" ] >> Query.has [ id "av-connect-mint" ]
                            , Query.find [ id "settings-account" ] >> Query.has [ text "ann", id "settings-logout-everywhere" ]
                            ]
            , test "a member: who manages the deployer, no key to make" <|
                \_ ->
                    Settings.view { owner = False, slug = "acme", id = "1", name = "Acme", username = "bo", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
                        |> Html.div []
                        |> Query.fromHtml
                        |> Query.find [ id "settings-agents" ]
                        |> Expect.all [ Query.has [ id "av-connect-owner-only" ], Query.hasNot [ id "av-connect-mint" ] ]
            , test "Log out everywhere is the shell's to do" <|
                \_ ->
                    Settings.view { owner = True, slug = "acme", id = "1", name = "Acme", username = "ann", now = 0, zone = Time.utc } (Settings.init Config.defaults |> Tuple.first)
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
