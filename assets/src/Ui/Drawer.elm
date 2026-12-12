module Ui.Drawer exposing (Config, Nested, Row, rows, view)

{-| A workspace's menu on a phone (the owner's decision 14: a top bar on
a wide screen, this drawer behind the slim bar's menu button on a phone):
the workspace switcher at its top, the workspace's sections, the
workspace's Settings, and the account at its foot. A view over data: the
rows are `rows`, made from the ONE `Workspace.Sections` list (what this
build ships, what the reader's role sees), the route's section lit, each
row's count; nothing here lists a section of its own. The shell
(`Ui.Shell`) gives it the switcher and the account (their menus are the
shell's). Docs' saved views will nest under Docs (`nested`).
-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, href, id)
import Html.Events exposing (onClick)
import Workspace.Icon as Icon
import Workspace.Route as WRoute
import Workspace.Sections as Sections exposing (Section)


{-| A row nested under a section's (a saved view under Docs).
-}
type alias Nested =
    { label : String
    , href : String
    , active : Bool
    }


{-| One row: its entry, whether it is lit, what it counts, what nests
under it.
-}
type alias Row =
    { entry : Sections.Entry
    , active : Bool
    , count : Maybe String
    , nested : List Nested
    }


type alias Config msg =
    { pageBase : String
    , entries : List Sections.Entry
    , active : Maybe Section
    , count : Section -> Maybe String
    , nested : Section -> List Nested
    , onPick : Section -> msg
    , settingsActive : Bool
    , onSettings : msg
    , switcher : Html msg
    , account : Html msg
    }


{-| The rows, in the list's order.
-}
rows : Config msg -> List Row
rows config =
    List.map
        (\e ->
            { entry = e
            , active = Just e.section == config.active
            , count = config.count e.section
            , nested = config.nested e.section
            }
        )
        config.entries


view : Config msg -> Html msg
view config =
    Html.div [ class "av-drawer-inner" ]
        [ Html.div [ class "av-drawer-head" ] [ config.switcher ]
        , Html.nav [ class "av-drawer-rows", attribute "aria-label" "Sections" ] (List.concatMap (rowView config) (rows config))
        , Html.div [ class "av-drawer-spacer" ] []
        , Html.nav [ class "av-drawer-rows", attribute "aria-label" "Workspace" ]
            [ Html.a
                [ href (WRoute.toPath config.pageBase WRoute.Settings)
                , id "nav-settings"
                , class "av-drawer-row"
                , classList [ ( "is-on", config.settingsActive ) ]
                , onClick config.onSettings
                ]
                [ Icon.icon "cog-6-tooth" Icon.S16, Html.span [ class "av-drawer-label" ] [ Html.text "Settings" ] ]
            ]
        , Html.div [ class "av-drawer-foot" ] [ config.account ]
        ]


rowView : Config msg -> Row -> List (Html msg)
rowView config row =
    Html.a
        [ href (WRoute.toPath config.pageBase row.entry.route)
        , id ("nav-" ++ row.entry.key)
        , class "av-drawer-row"
        , classList [ ( "is-on", row.active ) ]
        , attribute "aria-current"
            (if row.active then
                "page"

             else
                "false"
            )
        , onClick (config.onPick row.entry.section)
        ]
        [ Icon.icon row.entry.icon Icon.S16
        , Html.span [ class "av-drawer-label" ] [ Html.text row.entry.label ]

        -- The count keeps its room whether it says anything or not, so the
        -- label never moves as it comes and goes.
        , Html.span [ class "av-drawer-count", id ("nav-" ++ row.entry.key ++ "-count") ]
            [ Html.text (Maybe.withDefault "" row.count) ]
        ]
        :: List.map nestedView row.nested


nestedView : Nested -> Html msg
nestedView n =
    Html.a [ href n.href, class "av-drawer-row is-nested", classList [ ( "is-on", n.active ) ] ]
        [ Html.span [ class "av-drawer-label" ] [ Html.text n.label ] ]
