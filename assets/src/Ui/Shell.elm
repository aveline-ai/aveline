module Ui.Shell exposing (Bell(..), Config, Menu(..), menuId, view)

{-| The chrome every page sits in: the bar on top (the mark home, the
workspace menu, the slack, the bell, the sun and moon, the account menu),
a menu floating under it, and the page.

Rule of the shell: nothing moves when a control changes. The bar is one
fixed height (`--bar-h`); the sun and the moon share one slot and the
sheet shows the one for the theme on screen (`03-shell.css`); the menus
float over the page; while the server has not said who is reading
(`Session.me` is Nothing) the workspace menu's and the account's places
are held, unseen. The bell (`Workspace.Bell`, the workspace on screen's)
has one slot, held unseen for an account on a page of no workspace.

The workspace menu (an account's): the reader's workspaces, with a check
by the one on screen, and "New workspace". The account menu: an
account's username, Log out and Log out everywhere (every browser of the
account), or a stranger's Log in.

-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, href, id, type_)
import Html.Events exposing (onClick)
import Scheme exposing (Scheme)
import Session exposing (Place, Session)
import Svg
import Svg.Attributes as SvgAttr


type Menu
    = Workspaces
    | Account


{-| The bell's slot: none (a stranger), held unseen (an account away
from a workspace, or who is reading not yet known), or the bell of the
workspace on screen.
-}
type Bell msg
    = NoBell
    | HeldBell
    | Bell (Html msg)


type alias Config msg =
    { session : Session
    , current : Maybe String
    , bell : Bell msg
    , chat : Bool
    , open : Maybe Menu
    , onToggle : Menu -> msg
    , onClose : msg
    , onPickScheme : Scheme -> msg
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
    Html.div [ class "av-paper" ]
        [ bar config
        , if config.open /= Nothing then
            Html.div [ class "av-scrim", onClick config.onClose, attribute "aria-hidden" "true" ] []

          else
            Html.text ""
        , Html.main_ [ id "page", class "av-page", classList [ ( "is-chat", config.chat ) ] ] content
        ]


bar : Config msg -> Html msg
bar config =
    Html.header [ class "av-bar" ]
        [ Html.a [ href "/", class "av-mark", attribute "aria-label" "Aveline home" ]
            [ Html.img [ Html.Attributes.src "/favicon.svg", Html.Attributes.width 24, Html.Attributes.height 24, Html.Attributes.alt "" ] []
            , Html.span [ class "av-mark-word" ] [ Html.text "Aveline" ]
            ]
        , workspaceSlot config
        , Html.span [ class "av-spacer" ] []
        , case config.bell of
            NoBell ->
                Html.text ""

            HeldBell ->
                Html.div [ class "av-bell is-held", attribute "aria-hidden" "true" ] []

            Bell bell ->
                bell
        , schemeButton config
        , accountSlot config
        ]


{-| The workspace menu: an account's; its place held while who is reading
is not known; nothing for a stranger.
-}
workspaceSlot : Config msg -> Html msg
workspaceSlot config =
    case config.session.me of
        Nothing ->
            Html.div [ class "av-ws is-held", attribute "aria-hidden" "true" ] []

        Just me ->
            if me.signedIn then
                Html.div [ class "av-ws" ]
                    [ Html.button
                        [ type_ "button"
                        , id "workspace-button"
                        , class "av-ws-btn"
                        , attribute "aria-haspopup" "menu"
                        , attribute "aria-expanded" (boolWord (config.open == Just Workspaces))
                        , onClick (config.onToggle Workspaces)
                        ]
                        [ Html.span [ id "workspace-current", class "av-ws-name" ] [ Html.text (currentName config me.workspaces) ]
                        , chevron
                        ]
                    , if config.open == Just Workspaces then
                        workspaceMenu config me.workspaces

                      else
                        Html.text ""
                    ]

            else
                Html.text ""


currentName : Config msg -> List Place -> String
currentName config places =
    config.current
        |> Maybe.andThen (\slug -> List.filter (\p -> p.slug == slug) places |> List.head)
        |> Maybe.map .name
        |> Maybe.withDefault "Workspaces"


workspaceMenu : Config msg -> List Place -> Html msg
workspaceMenu config places =
    Html.div [ id (menuId Workspaces), class "av-menu av-menu-left", attribute "tabindex" "-1", attribute "role" "menu", attribute "aria-label" "Workspaces" ]
        (List.map (placeRow config) places
            ++ [ Html.div [ class "av-menu-rule", attribute "role" "separator" ] []
               , Html.a [ href "/new", id "workspace-new", attribute "role" "menuitem", class "av-menu-row" ]
                    [ Html.span [ class "av-menu-icon" ] [ plus ]
                    , Html.span [ class "av-menu-grow" ] [ Html.text "New workspace" ]
                    ]
               ]
        )


placeRow : Config msg -> Place -> Html msg
placeRow config place =
    Html.a
        [ href ("/w/" ++ place.slug)
        , attribute "role" "menuitem"
        , class "av-menu-row"
        , classList [ ( "is-current", config.current == Just place.slug ) ]
        , attribute "data-slug" place.slug
        ]
        [ Html.span [ class "av-menu-icon" ]
            [ if config.current == Just place.slug then
                check

              else
                Html.text ""
            ]
        , Html.span [ class "av-menu-grow av-menu-name" ] [ Html.text place.name ]
        , Html.span [ class "av-menu-role" ] [ Html.text (Session.roleLabel place.role) ]
        ]


{-| The sun and the moon: a moon in light (go dark), a sun in dark (go
light). One slot; the sheet shows the one for the theme on screen.
-}
schemeButton : Config msg -> Html msg
schemeButton config =
    Html.div [ class "av-scheme" ]
        [ Html.button
            [ type_ "button"
            , id "scheme-dark"
            , class "av-bar-btn is-for-light"
            , attribute "aria-label" "Dark mode"
            , attribute "data-tip" "Dark mode"
            , onClick (config.onPickScheme Scheme.Dark)
            ]
            [ moon ]
        , Html.button
            [ type_ "button"
            , id "scheme-light"
            , class "av-bar-btn is-for-dark"
            , attribute "aria-label" "Light mode"
            , attribute "data-tip" "Light mode"
            , onClick (config.onPickScheme Scheme.Light)
            ]
            [ sun ]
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


moon : Html msg
moon =
    icon [ Svg.path [ SvgAttr.d "M20.5 14.1A8.5 8.5 0 0 1 9.9 3.5a8.5 8.5 0 1 0 10.6 10.6Z" ] [] ]


sun : Html msg
sun =
    icon
        [ Svg.circle [ SvgAttr.cx "12", SvgAttr.cy "12", SvgAttr.r "4" ] []
        , Svg.path [ SvgAttr.d "M12 2.5v2M12 19.5v2M4.6 4.6l1.4 1.4M18 18l1.4 1.4M2.5 12h2M19.5 12h2M4.6 19.4 6 18M18 6l1.4-1.4" ] []
        ]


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
