module Ui.Shell exposing (Bell(..), Config, Frame(..), Menu(..), WorkspaceFrame, drawerFirst, menuId, narrowBelow, reader, view)

{-| The chrome every page sits in. Two frames:

  - **Plain** (outside a workspace: home, a new workspace, the sign-in
    pages, the unknown page): a minimal bar, the mark home and the account
    menu, over the page.
  - **In a workspace** (`/w/<slug>/...`, a member's; the owner's decision
    14): on a wide screen (from 1024px) ONE top bar: the switcher (the mark
    and the workspace's name with a chevron), the sections side by side in
    one even row that starts at the line between a section's rail and its
    content (`Ui.Topbar`: each its word alone, no count and no version;
    Chat, Releases, Docs, Queries, Team and Skills), and at its right end
    the bell and the account (its menu: Settings, Log out, Log out
    everywhere; over them the reader, and their photo to add, change or
    remove). Each section owns everything under the bar. Under 1024px
    (a phone, and a narrow window: decision 17) a slim bar: the menu
    button, the switcher itself (the tile, the name, the chevron; its
    menu under it), up to two other workspaces the reader has opened on
    this device, each a button that switches in one tap (its tile and
    what is unread there; `Recents`), search and the bell. The menu
    button opens the drawer (`Ui.Drawer`): the sections, Settings, the
    account; focus kept inside it, Escape or a tap beside it closes it,
    choosing a section closes it. A reader in one workspace has no
    switcher in the bar (the plain name) and none of those buttons; the
    drawer then holds the switcher, for New workspace and All workspaces.

Which of the two a workspace draws is the shell's reading of the window's
width (`narrow`, under 1024px: where a section is one pane at a time, so
the bar's row has no line to start at), so every control is drawn once, under one
id. Rule of the shell: nothing moves when a control changes. The bars are
one fixed height (`--bar-h`, `--slim-h`), the drawer's counts keep their room, the
menus and the drawer float over the page; while the server has not said
who is reading (`Session.me` is Nothing) the account's place is held,
unseen.

-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, href, id, type_)
import Html.Events exposing (onClick)
import Session exposing (Place, Session)
import Svg
import Svg.Attributes as SvgAttr
import Ui.Count as Count
import Ui.Drawer as Drawer
import Ui.Focus as Focus
import Ui.Logo as Logo
import Ui.Person as Person
import Ui.Topbar as Topbar
import Workspace.Icon as Icon
import Workspace.Menu as Menu
import Workspace.Route as WRoute
import Workspace.Sections as Sections exposing (Section)


type Menu
    = Workspaces
    | Account


{-| The bell's slot in a workspace: held unseen (who is reading not yet
known), or the workspace's bell.
-}
type Bell msg
    = NoBell
    | HeldBell
    | Bell (Html msg)


type Frame msg
    = Plain
    | InWorkspace (WorkspaceFrame msg)


{-| A workspace's frame: the workspace, its sections as the reader sees
them (the ONE list's), the lit one and what each counts, the window's
width, whether the phone's drawer is open.
-}
type alias WorkspaceFrame msg =
    { place : Place
    , places : List Place

    -- The other workspaces the reader opened on this device, newest
    -- first, two at most (`Recents.buttons`): the phone's bar has a
    -- button for each
    , recent : List Place

    -- A button was tapped a moment ago: none takes a tap (`Recents.Hold`)
    , hopHeld : Bool

    -- What another workspace has to read, by slug (`News.unread`), and
    -- whether any has
    , unread : String -> Int
    , elsewhere : Bool
    , pageBase : String
    , entries : List Sections.Entry
    , active : Maybe Section
    , settingsActive : Bool
    , count : Section -> Maybe String
    , nested : Section -> List Drawer.Nested
    , onPick : Section -> msg
    , onSettings : msg
    , width : Int
    , drawer : Bool
    , onDrawer : Bool -> msg
    , onTrap : String -> msg
    }


type alias Config msg =
    { session : Session

    -- Whether the reader's own picture has the dot
    , online : Bool
    , frame : Frame msg
    , bell : Bell msg
    , open : Maybe Menu
    , onToggle : Menu -> msg
    , onClose : msg
    , onLogIn : msg
    , onLogOut : msg
    , onLogOutEverywhere : msg
    , onPhoto : msg
    , onPhotoRemove : msg
    }


{-| A menu's id: as it opens, focus goes to its first row.
-}
menuId : Menu -> String
menuId menu =
    case menu of
        Workspaces ->
            "workspace-menu"

        Account ->
            "account-menu"


{-| Under this width a workspace draws the slim bar and the drawer: the
width from which a section's rail and its content are side by side, and
the six sections always fit in the top bar's row (`Ui.Topbar`).
-}
narrowBelow : Int
narrowBelow =
    Topbar.railFrom


view : Config msg -> List (Html msg) -> Html msg
view config content =
    case config.frame of
        Plain ->
            Html.div [ class "av-paper" ]
                [ bar config
                , scrim config
                , Html.main_ [ id "page", class "av-page" ] content
                ]

        InWorkspace frame ->
            if frame.width < narrowBelow then
                narrow config frame content

            else
                wide config frame content


scrim : Config msg -> Html msg
scrim config =
    if config.open /= Nothing then
        Html.div [ class "av-scrim", onClick config.onClose, attribute "aria-hidden" "true" ] []

    else
        Html.text ""


bar : Config msg -> Html msg
bar config =
    Html.header [ class "av-bar" ]
        [ Html.a [ href "/", class "av-mark", attribute "aria-label" "Aveline home" ]
            [ mark
            , Html.span [ class "av-mark-word" ] [ Html.text "Aveline" ]
            ]
        , Html.span [ class "av-spacer" ] []
        , accountSlot config
        ]


mark : Html msg
mark =
    Html.img [ Html.Attributes.src "/favicon.svg", Html.Attributes.width 24, Html.Attributes.height 24, Html.Attributes.alt "" ] []


bellSlot : Config msg -> Html msg
bellSlot config =
    case config.bell of
        NoBell ->
            Html.text ""

        HeldBell ->
            Html.div [ class "av-bell is-held", attribute "aria-hidden" "true" ] []

        Bell bell ->
            bell


{-| A wide screen: one top bar.
-}
wide : Config msg -> WorkspaceFrame msg -> List (Html msg) -> Html msg
wide config frame content =
    let
        tab e =
            { entry = e, active = Just e.section == frame.active }

        tabs =
            List.map tab frame.entries
    in
    Html.div [ class "av-shell is-wide" ]
        [ Html.header [ class "av-bar av-topbar" ]
            [ switcher config frame "av-menu-left"
            , Topbar.view
                { pageBase = frame.pageBase
                , tabs = tabs
                , onPick = frame.onPick
                }
            , Html.span [ class "av-spacer" ] []
            , bellSlot config
            , accountButton config frame "av-menu-right"
            ]
        , scrim config
        , Html.main_ [ id "page", class "av-page is-chat" ] content
        ]


{-| A phone, or any window under 1024px: the slim bar, and the drawer
while it is open.
-}
narrow : Config msg -> WorkspaceFrame msg -> List (Html msg) -> Html msg
narrow config frame content =
    Html.div [ class "av-shell is-narrow", classList [ ( "is-drawer", frame.drawer ) ] ]
        [ Html.header [ class "av-slim" ]
            [ Html.button
                [ type_ "button"
                , id "nav-open"
                , class "av-bar-btn"
                , attribute "aria-label" "Menu"
                , attribute "aria-controls" "drawer"
                , attribute "aria-expanded" (boolWord frame.drawer)
                , onClick (frame.onDrawer True)
                ]
                [ burger ]
            , Html.div [ class "av-slim-where", classList [ ( "is-one", alone frame ), ( "is-two", List.length frame.recent > 1 ) ] ]
                (if alone frame then
                    [ Logo.tile Logo.Small frame.place
                    , Html.span [ class "av-slim-name", id "slim-name" ] [ Html.text frame.place.name ]
                    ]

                 else
                    [ switcher config (beside frame) "av-menu-left"

                    -- The first (the workspace last come from) is drawn
                    -- nearest search, the second before it (the row is
                    -- reversed), so the first is in one place whether there
                    -- are one or two and whatever the name's length.
                    , Html.div [ class "av-hops", classList [ ( "is-held", frame.hopHeld ) ] ] (List.map (jump frame) frame.recent)
                    ]
                )

            -- The Search Desk, one tap away (the top bar's Search tab on a
            -- wide screen).
            , Html.a
                [ href (frame.pageBase ++ "/search")
                , id "slim-search"
                , class "av-bar-btn av-slim-search"
                , classList [ ( "is-active", frame.active == Just Sections.Search ) ]
                , attribute "aria-label" "Search"
                ]
                [ Html.span [ class "av-ico av-ico-magnifying-glass is-20", attribute "aria-hidden" "true" ] [] ]
            , bellSlot config
            ]
        , if frame.drawer then
            Html.aside [ id "drawer", class "av-drawer", attribute "role" "dialog", attribute "aria-modal" "true", attribute "aria-label" "Workspace" ]
                [ Focus.trap (frame.onTrap "account-button")
                , Drawer.view
                    { pageBase = frame.pageBase
                    , entries = frame.entries
                    , active = frame.active
                    , count = frame.count
                    , nested = frame.nested
                    , onPick = frame.onPick
                    , settingsActive = frame.settingsActive
                    , onSettings = frame.onSettings
                    , switcher =
                        if alone frame then
                            switcher config frame "av-drawer-menu"

                        else
                            Html.text ""
                    , account = accountButton config frame "av-drawer-menu is-up"
                    }
                , Focus.trap (frame.onTrap (drawerFirst frame))
                ]

          else
            Html.text ""
        , if frame.drawer then
            Html.div [ class "av-drawer-scrim", id "drawer-scrim", onClick (frame.onDrawer False), attribute "aria-hidden" "true" ] []

          else
            Html.text ""
        , scrim config
        , Html.main_ [ id "page", class "av-page is-chat" ] content
        ]


{-| Whether the reader is in this workspace alone: then there is nothing
to switch to, and the phone's bar says the name plainly.
-}
alone : WorkspaceFrame msg -> Bool
alone frame =
    List.length frame.places < 2


{-| The drawer's first control, where focus goes as it opens: the
switcher when the drawer holds it (a reader in one workspace), else its
first section.
-}
drawerFirst : { a | places : List Place, entries : List Sections.Entry } -> String
drawerFirst frame =
    case ( List.length frame.places < 2, frame.entries ) of
        ( False, first :: _ ) ->
            "nav-" ++ first.key

        _ ->
            "workspace-button"


{-| The frame as the phone's switcher sees it: its dot is for the
workspaces that have no button of their own beside it, since each button
says its own.
-}
beside : WorkspaceFrame msg -> WorkspaceFrame msg
beside frame =
    { frame
        | elsewhere =
            frame.places
                |> List.any (\p -> p.slug /= frame.place.slug && not (List.any (\r -> r.slug == p.slug) frame.recent) && frame.unread p.slug > 0)
    }


{-| One other workspace, a tap away: its tile, and what its own bell says
if that is anything. A link, so it lands where the switcher's row does.
-}
jump : WorkspaceFrame msg -> Place -> Html msg
jump frame place =
    let
        unread =
            frame.unread place.slug
    in
    Html.a
        [ href ("/w/" ++ place.slug)
        , class "av-hop"
        , attribute "data-slug" place.slug
        , attribute "aria-label" (Count.words ("Switch to " ++ place.name) unread)
        ]
        [ Logo.tile Logo.Medium place
        , Count.badge [ class "av-hop-count" ] unread
        ]


{-| The workspace switcher: the workspace's logo (Aveline's mark where it
has none) and its name with a
chevron; the reader's workspaces, New workspace, All workspaces.
-}
switcher : Config msg -> WorkspaceFrame msg -> String -> Html msg
switcher config frame menuClass =
    Html.div [ class "av-switch" ]
        [ Html.button
            [ type_ "button"
            , id "workspace-button"
            , class "av-switch-btn"
            , attribute "aria-haspopup" "menu"
            , attribute "aria-expanded" (boolWord (config.open == Just Workspaces))
            , attribute "aria-label" (elsewhereWords ("Workspace: " ++ frame.place.name) frame)
            , onClick (config.onToggle Workspaces)
            ]
            [ Logo.tile Logo.Small frame.place
            , Html.span [ id "workspace-current", class "av-switch-name" ] [ Html.text frame.place.name ]
            , Html.span [ class "av-switch-chev" ] [ chevron ]
            , Menu.dot frame.elsewhere
            ]
        , if config.open == Just Workspaces then
            Html.div [ id (menuId Workspaces), class ("av-menu " ++ menuClass), attribute "tabindex" "-1", attribute "role" "menu", attribute "aria-label" "Workspaces" ]
                (List.map (placeRow frame) frame.places
                    ++ [ Html.div [ class "av-menu-rule", attribute "role" "separator" ] []
                       , Html.a [ href "/new", id "workspace-new", attribute "role" "menuitem", class "av-menu-row" ]
                            [ Html.span [ class "av-menu-icon" ] [ plus ]
                            , Html.span [ class "av-menu-grow" ] [ Html.text "New workspace" ]
                            ]
                       , Html.a [ href "/", id "workspace-all", attribute "role" "menuitem", class "av-menu-row" ]
                            [ Html.span [ class "av-menu-icon" ] [ grid ]
                            , Html.span [ class "av-menu-grow" ] [ Html.text "All workspaces" ]
                            ]
                       ]
                )

          else
            Html.text ""
        ]


{-| A button that leads to the other workspaces, named with the news there.
-}
elsewhereWords : String -> WorkspaceFrame msg -> String
elsewhereWords name frame =
    if frame.elsewhere then
        name ++ ", news in another workspace"

    else
        name


{-| A workspace's row: its tile, its name, and what its own bell says, if
that is anything; the count's room is kept, so no row moves as it comes.
-}
placeRow : WorkspaceFrame msg -> Place -> Html msg
placeRow frame place =
    let
        current =
            frame.place.slug

        unread =
            frame.unread place.slug
    in
    Html.a
        [ href ("/w/" ++ place.slug)
        , attribute "role" "menuitem"
        , class "av-menu-row"
        , classList [ ( "is-current", current == place.slug ) ]
        , attribute "data-slug" place.slug
        , attribute "aria-label" (Count.words place.name unread)
        ]
        [ Html.span [ class "av-menu-icon" ]
            [ if current == place.slug then
                check

              else
                Html.text ""
            ]
        , Logo.tile Logo.Small place
        , Html.span [ class "av-menu-grow av-menu-name" ] [ Html.text place.name ]
        , Html.span [ class "av-menu-count" ] [ Count.badge [] unread ]
        ]


{-| The reader, as `Ui.Person` shows them.
-}
reader : Bool -> Session -> Person.Shown
reader online session =
    { id = session.me |> Maybe.andThen .id |> Maybe.withDefault ""
    , name = Session.username session |> Maybe.withDefault ""
    , src = Session.photoUrl session
    , online = online
    }


{-| The account menu's head: the reader, and their photo to add, change or
remove.
-}
me : Config msg -> List (Html msg)
me config =
    let
        shown =
            reader config.online config.session

        photo =
            Icon.icon "photo" Icon.S20
    in
    [ Html.div [ id "account-who", class "av-menu-who av-menu-me", attribute "role" "none" ]
        [ Person.still Person.S40 shown
        , Html.span [ class "av-menu-grow av-menu-name" ] [ Html.text shown.name ]
        ]
    ]
        ++ (if shown.src == Nothing then
                [ menuButton { rowId = "account-photo", label = "Add a photo", icon = photo, onPress = config.onPhoto } ]

            else
                [ menuButton { rowId = "account-photo", label = "Change photo", icon = photo, onPress = config.onPhoto }
                , menuButton { rowId = "account-photo-remove", label = "Remove photo", icon = Icon.icon "x-mark" Icon.S20, onPress = config.onPhotoRemove }
                ]
           )
        ++ [ Html.div [ class "av-menu-rule", attribute "role" "separator" ] [] ]


{-| The account in a workspace: the username (cut short), and on it the
workspace's Settings, Log out and Log out everywhere.
-}
accountButton : Config msg -> WorkspaceFrame msg -> String -> Html msg
accountButton config frame menuClass =
    let
        name =
            Session.username config.session |> Maybe.withDefault ""
    in
    Html.div [ class "av-user" ]
        [ Html.button
            [ type_ "button"
            , id "account-button"
            , class "av-user-btn"
            , attribute "aria-label" ("Account: " ++ name)
            , attribute "aria-haspopup" "menu"
            , attribute "aria-expanded" (boolWord (config.open == Just Account))
            , onClick (config.onToggle Account)
            ]
            [ Html.span [ class "av-user-icon" ] [ Person.still Person.S24 (reader config.online config.session) ]
            , Html.span [ id "account-username", class "av-user-name" ] [ Html.text name ]
            ]
        , if config.open == Just Account then
            Html.div [ id (menuId Account), class ("av-menu " ++ menuClass), attribute "tabindex" "-1", attribute "role" "menu", attribute "aria-label" "Account" ]
                (me config
                    ++ [ Html.a
                            [ href (WRoute.toPath frame.pageBase WRoute.Settings)
                            , id "account-settings"
                            , attribute "role" "menuitem"
                            , class "av-menu-row"
                            , onClick frame.onSettings
                            ]
                            [ Html.span [ class "av-menu-icon" ] [ Icon.icon "cog-6-tooth" Icon.S20 ]
                            , Html.span [ class "av-menu-grow" ] [ Html.text "Settings" ]
                            ]
                       , Html.div [ class "av-menu-rule", attribute "role" "separator" ] []
                       , menuButton { rowId = "account-logout", label = "Log out", icon = doorOut, onPress = config.onLogOut }
                       , menuButton { rowId = "account-logout-everywhere", label = "Log out everywhere", icon = doorOut, onPress = config.onLogOutEverywhere }
                       ]
                )

          else
            Html.text ""
        ]


accountSlot : Config msg -> Html msg
accountSlot config =
    case config.session.me of
        Nothing ->
            Html.div [ class "av-account is-held", attribute "aria-hidden" "true" ] []

        Just account ->
            Html.div [ class "av-account" ]
                [ Html.button
                    [ type_ "button"
                    , id "account-button"
                    , class "av-bar-btn av-account-btn"
                    , attribute "aria-label" "Account"
                    , attribute "aria-haspopup" "menu"
                    , attribute "aria-expanded" (boolWord (config.open == Just Account))
                    , onClick (config.onToggle Account)
                    ]
                    [ if account.signedIn then
                        Person.still Person.S24 (reader config.online config.session)

                      else
                        person
                    ]
                , if config.open == Just Account then
                    Html.div [ id (menuId Account), class "av-menu av-menu-right", attribute "tabindex" "-1", attribute "role" "menu", attribute "aria-label" "Account" ]
                        (if account.signedIn then
                            me config
                                ++ [ menuButton { rowId = "account-logout", label = "Log out", icon = doorOut, onPress = config.onLogOut }
                                   , menuButton { rowId = "account-logout-everywhere", label = "Log out everywhere", icon = doorOut, onPress = config.onLogOutEverywhere }
                                   ]

                         else
                            [ menuButton { rowId = "account-login", label = "Log in", icon = doorIn, onPress = config.onLogIn } ]
                        )

                  else
                    Html.text ""
                ]


menuButton : { rowId : String, label : String, icon : Html msg, onPress : msg } -> Html msg
menuButton row =
    Html.button
        [ type_ "button", id row.rowId, attribute "role" "menuitem", class "av-menu-row", onClick row.onPress ]
        [ Html.span [ class "av-menu-icon" ] [ row.icon ]
        , Html.span [ class "av-menu-grow" ] [ Html.text row.label ]
        ]


person : Html msg
person =
    icon [ Svg.circle [ SvgAttr.cx "12", SvgAttr.cy "8", SvgAttr.r "4" ] [], Svg.path [ SvgAttr.d "M4 21a8 8 0 0 1 16 0" ] [] ]


doorIn : Html msg
doorIn =
    icon [ Svg.path [ SvgAttr.d "M14 4h4a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-4M3 12h11M10 8l4 4-4 4" ] [] ]


doorOut : Html msg
doorOut =
    icon [ Svg.path [ SvgAttr.d "M10 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h4M21 12H10M17 8l4 4-4 4" ] [] ]


plus : Html msg
plus =
    icon [ Svg.path [ SvgAttr.d "M12 5v14M5 12h14" ] [] ]


check : Html msg
check =
    icon [ Svg.path [ SvgAttr.d "M5 12l5 5 9-10" ] [] ]


chevron : Html msg
chevron =
    Svg.svg
        [ SvgAttr.viewBox "0 0 24 24"
        , SvgAttr.width "16"
        , SvgAttr.height "16"
        , SvgAttr.fill "none"
        , SvgAttr.stroke "currentColor"
        , SvgAttr.strokeWidth "2"
        , SvgAttr.strokeLinecap "round"
        , SvgAttr.strokeLinejoin "round"
        , attribute "aria-hidden" "true"
        ]
        [ Svg.path [ SvgAttr.d "M6 9l6 6 6-6" ] [] ]


{-| A 20px line icon in the text's colour.
-}
icon : List (Svg.Svg msg) -> Html msg
icon paths =
    Svg.svg
        [ SvgAttr.viewBox "0 0 24 24"
        , SvgAttr.width "20"
        , SvgAttr.height "20"
        , SvgAttr.fill "none"
        , SvgAttr.stroke "currentColor"
        , SvgAttr.strokeWidth "2"
        , SvgAttr.strokeLinecap "round"
        , SvgAttr.strokeLinejoin "round"
        , attribute "aria-hidden" "true"
        ]
        paths


boolWord : Bool -> String
boolWord b =
    if b then
        "true"

    else
        "false"


burger : Html msg
burger =
    icon [ Svg.path [ SvgAttr.d "M4 6h16M4 12h16M4 18h16" ] [] ]


grid : Html msg
grid =
    icon [ Svg.path [ SvgAttr.d "M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z" ] [] ]
