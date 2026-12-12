module Ui.Shell exposing (Bell(..), Config, Frame(..), Menu(..), WorkspaceFrame, menuId, view)

{-| The chrome every page sits in. Two frames:

  - **Plain** (outside a workspace: home, a new workspace, the sign-in
    pages, the unknown page): a minimal bar, the mark home and the account
    menu, over the page.
  - **In a workspace** (`/w/<slug>/...`, a member's): the sidebar
    (`Ui.Sidebar`, Aveline v1's) beside the page from 768px, collapsible
    to icons (remembered per browser); on a phone a slim bar (the menu
    button, the workspace's name, the bell) and the same sidebar as a
    drawer over the page (focus kept inside it, Escape or a tap beside it
    closes it, choosing a section closes it). The workspace switcher sits
    at the sidebar's top, the account (username, Log out, Log out
    everywhere) at its foot.

Rule of the shell: nothing moves when a control changes. The bar and the
slim bar are one fixed height (`--bar-h`, `--slim-h`), the sidebar one
fixed width (`--side-w`, `--side-w-collapsed`); the menus and the drawer
float over the page; the bell is one element in one fixed slot that the
sheet places (the sidebar's head, under the mark when collapsed, the slim
bar's end on a phone), so its count never pushes anything; while the
server has not said who is reading (`Session.me` is Nothing) the account's
place is held, unseen.

-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, href, id, type_)
import Html.Events exposing (onClick, onFocus)
import Session exposing (Place, Session)
import Svg
import Svg.Attributes as SvgAttr
import Ui.Sidebar as Sidebar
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


{-| A workspace's frame: the workspace, the sidebar's data (its switcher
and account are the shell's), whether it is collapsed, whether the
phone's drawer is open.
-}
type alias WorkspaceFrame msg =
    { place : Place
    , places : List Place
    , pageBase : String
    , entries : List Sections.Entry
    , active : Section
    , count : Section -> Maybe String
    , nested : Section -> List Sidebar.Nested
    , onPick : Section -> msg
    , collapsed : Bool
    , drawer : Bool
    , onCollapse : msg
    , onDrawer : Bool -> msg
    , onTrap : String -> msg
    }


type alias Config msg =
    { session : Session
    , frame : Frame msg
    , bell : Bell msg
    , open : Maybe Menu
    , onToggle : Menu -> msg
    , onClose : msg
    , onLogIn : msg
    , onLogOut : msg
    , onLogOutEverywhere : msg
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
            inWorkspace config frame content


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


inWorkspace : Config msg -> WorkspaceFrame msg -> List (Html msg) -> Html msg
inWorkspace config frame content =
    Html.div
        [ class "av-shell"
        , classList [ ( "is-collapsed", frame.collapsed ), ( "is-drawer", frame.drawer ) ]
        ]
        [ Html.header [ class "av-slim" ]
            [ Html.button
                [ type_ "button"
                , id "nav-open"
                , class "av-bar-btn"
                , attribute "aria-label" "Menu"
                , attribute "aria-controls" "sidebar"
                , attribute "aria-expanded" (boolWord frame.drawer)
                , onClick (frame.onDrawer True)
                ]
                [ burger ]
            , Html.span [ class "av-slim-name", id "slim-name" ] [ Html.text frame.place.name ]
            ]
        , Html.aside
            ([ id "sidebar", class "av-side" ]
                ++ (if frame.drawer then
                        [ attribute "role" "dialog", attribute "aria-modal" "true", attribute "aria-label" "Workspace" ]

                    else
                        [ attribute "aria-label" "Workspace" ]
                   )
            )
            (trap frame.drawer (frame.onTrap "account-button")
                :: Sidebar.view
                    { pageBase = frame.pageBase
                    , entries = frame.entries
                    , active = frame.active
                    , count = frame.count
                    , nested = frame.nested
                    , collapsed = frame.collapsed && not frame.drawer
                    , onPick = frame.onPick
                    , switcher = switcher config frame
                    , account = accountFoot config frame
                    }
                :: [ trap frame.drawer (frame.onTrap "workspace-button") ]
            )
        , Html.button
            [ type_ "button"
            , id "side-collapse"
            , class "av-side-edge"
            , attribute "aria-label"
                (if frame.collapsed then
                    "Expand the sidebar"

                 else
                    "Collapse the sidebar"
                )
            , attribute "data-tip"
                (if frame.collapsed then
                    "Expand"

                 else
                    "Collapse"
                )
            , attribute "aria-expanded" (boolWord (not frame.collapsed))
            , onClick frame.onCollapse
            ]
            [ edgeChevron frame.collapsed ]
        , if frame.drawer then
            Html.div [ class "av-drawer-scrim", id "drawer-scrim", onClick (frame.onDrawer False), attribute "aria-hidden" "true" ] []

          else
            Html.text ""
        , scrim config
        , Html.div [ class "av-bell-slot" ]
            [ case config.bell of
                NoBell ->
                    Html.text ""

                HeldBell ->
                    Html.div [ class "av-bell is-held", attribute "aria-hidden" "true" ] []

                Bell bell ->
                    bell
            ]
        , Html.main_ [ id "page", class "av-page is-chat" ] content
        ]


{-| The drawer's focus trap: an edge that, focused (Tab past the last
control, or Shift-Tab before the first), sends focus round to the other
end.
-}
trap : Bool -> msg -> Html msg
trap on msg =
    if on then
        Html.span [ class "av-trap", attribute "tabindex" "0", onFocus msg, attribute "aria-hidden" "true" ] []

    else
        Html.text ""


{-| The workspace switcher: the mark and the workspace's name with a
chevron; the reader's workspaces, New workspace, All workspaces.
-}
switcher : Config msg -> WorkspaceFrame msg -> Html msg
switcher config frame =
    Html.div [ class "av-side-switch" ]
        [ Html.button
            [ type_ "button"
            , id "workspace-button"
            , class "av-side-switch-btn"
            , attribute "aria-haspopup" "menu"
            , attribute "aria-expanded" (boolWord (config.open == Just Workspaces))
            , attribute "aria-label" ("Workspace: " ++ frame.place.name)
            , attribute "data-tip" frame.place.name
            , onClick (config.onToggle Workspaces)
            ]
            [ mark
            , Html.span [ id "workspace-current", class "av-side-name" ] [ Html.text frame.place.name ]
            , Html.span [ class "av-side-chev" ] [ chevron ]
            ]
        , if config.open == Just Workspaces then
            Html.div [ id (menuId Workspaces), class "av-menu av-side-menu", attribute "tabindex" "-1", attribute "role" "menu", attribute "aria-label" "Workspaces" ]
                (List.map (placeRow frame.place.slug) frame.places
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


placeRow : String -> Place -> Html msg
placeRow current place =
    Html.a
        [ href ("/w/" ++ place.slug)
        , attribute "role" "menuitem"
        , class "av-menu-row"
        , classList [ ( "is-current", current == place.slug ) ]
        , attribute "data-slug" place.slug
        ]
        [ Html.span [ class "av-menu-icon" ]
            [ if current == place.slug then
                check

              else
                Html.text ""
            ]
        , Html.span [ class "av-menu-grow av-menu-name" ] [ Html.text place.name ]
        , Html.span [ class "av-menu-role" ] [ Html.text (Session.roleLabel place.role) ]
        ]


{-| The account at the sidebar's foot, as v1 has it: the username, and
on it a small menu (Log out, Log out everywhere) that opens upward.
-}
accountFoot : Config msg -> WorkspaceFrame msg -> Html msg
accountFoot config frame =
    let
        name =
            Session.username config.session |> Maybe.withDefault ""
    in
    Html.div [ class "av-side-user" ]
        [ Html.button
            [ type_ "button"
            , id "account-button"
            , class "av-side-user-btn"
            , attribute "aria-label" ("Account: " ++ name)
            , attribute "aria-haspopup" "menu"
            , attribute "aria-expanded" (boolWord (config.open == Just Account))
            , attribute "data-tip" name
            , onClick (config.onToggle Account)
            ]
            [ Html.span [ class "av-side-user-icon" ] [ person ]
            , Html.span [ id "account-username", class "av-side-label" ] [ Html.text name ]
            ]
        , if config.open == Just Account then
            Html.div [ id (menuId Account), class "av-menu av-side-menu is-up", attribute "tabindex" "-1", attribute "role" "menu", attribute "aria-label" "Account" ]
                [ menuButton { rowId = "account-logout", label = "Log out", icon = doorOut, onPress = config.onLogOut }
                , menuButton { rowId = "account-logout-everywhere", label = "Log out everywhere", icon = doorOut, onPress = config.onLogOutEverywhere }
                ]

          else
            Html.text ""
        ]


accountSlot : Config msg -> Html msg
accountSlot config =
    case config.session.me of
        Nothing ->
            Html.div [ class "av-account is-held", attribute "aria-hidden" "true" ] []

        Just me ->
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
                    [ person ]
                , if config.open == Just Account then
                    Html.div [ id (menuId Account), class "av-menu av-menu-right", attribute "tabindex" "-1", attribute "role" "menu", attribute "aria-label" "Account" ]
                        (if me.signedIn then
                            [ Html.div [ id "account-who", class "av-menu-who", attribute "role" "none" ]
                                [ Html.span [ class "av-menu-icon" ] [ person ]
                                , Html.span [ id "account-username", class "av-menu-grow av-menu-name" ]
                                    [ Html.text (Maybe.withDefault "Signed in" me.username) ]
                                ]
                            , menuButton { rowId = "account-logout", label = "Log out", icon = doorOut, onPress = config.onLogOut }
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


edgeChevron : Bool -> Html msg
edgeChevron collapsed =
    Svg.svg
        [ SvgAttr.viewBox "0 0 24 24"
        , SvgAttr.width "13"
        , SvgAttr.height "13"
        , SvgAttr.fill "none"
        , SvgAttr.stroke "currentColor"
        , SvgAttr.strokeWidth "2"
        , SvgAttr.strokeLinecap "round"
        , SvgAttr.strokeLinejoin "round"
        , attribute "aria-hidden" "true"
        ]
        [ Svg.polyline
            [ SvgAttr.points
                (if collapsed then
                    "9 18 15 12 9 6"

                 else
                    "15 18 9 12 15 6"
                )
            ]
            []
        ]
