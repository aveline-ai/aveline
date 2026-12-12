module Ui.Sidebar exposing (Config, Nested, Row, counts, rows, view)

{-| A workspace's sidebar (the owner's decision 14: Aveline v1's, in v1's
palette): the workspace switcher at its top, the workspace's sections
down its side, its foot group, and the account at its very foot. A view
over data: the rows are `rows`, made from the ONE `Workspace.Sections`
list (what this build ships, what the reader's role sees), the route's
section lit, each row's count; nothing here lists a section of its own.

The shell (`Ui.Shell`) gives it the switcher and the account (their menus
are the shell's), and draws it beside the page from 768px, or as a drawer
over the page on a phone. Collapsed, it is icons alone, each with its name
in a tip (`data-tip`). Docs' saved views will nest under Docs (`nested`),
as v1's did.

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
    , active : Section
    , count : Section -> Maybe String
    , nested : Section -> List Nested
    , collapsed : Bool
    , onPick : Section -> msg
    , switcher : Html msg
    , account : Html msg
    }


{-| The rows of each group, in the list's order: the top's, then the
foot's.
-}
rows : Config msg -> { top : List Row, foot : List Row }
rows config =
    let
        row e =
            { entry = e
            , active = e.section == config.active
            , count = config.count e.section
            , nested = config.nested e.section
            }

        of_ group =
            config.entries |> List.filter (\e -> e.group == group) |> List.map row
    in
    { top = of_ Sections.Top, foot = of_ Sections.Foot }


view : Config msg -> Html msg
view config =
    let
        groups =
            rows config
    in
    Html.div [ class "av-side-inner" ]
        [ Html.div [ class "av-side-head" ] [ config.switcher ]
        , Html.nav [ class "av-side-rows", attribute "aria-label" "Sections" ] (List.concatMap (rowView config) groups.top)
        , Html.div [ class "av-side-spacer" ] []
        , Html.nav [ class "av-side-rows av-side-rows-foot", attribute "aria-label" "Workspace" ] (List.concatMap (rowView config) groups.foot)
        , Html.div [ class "av-side-foot" ] [ config.account ]
        ]


rowView : Config msg -> Row -> List (Html msg)
rowView config row =
    Html.a
        ([ href (WRoute.toPath config.pageBase row.entry.route)
         , id ("side-" ++ row.entry.key)
         , class "av-side-row"
         , classList [ ( "is-on", row.active ) ]
         , attribute "aria-current"
            (if row.active then
                "page"

             else
                "false"
            )
         , onClick (config.onPick row.entry.section)
         ]
            ++ (if config.collapsed then
                    [ attribute "data-tip" row.entry.label, attribute "aria-label" row.entry.label ]

                else
                    []
               )
        )
        [ Icon.icon row.entry.icon Icon.S16
        , Html.span [ class "av-side-label" ] [ Html.text row.entry.label ]

        -- The count keeps its room whether it says anything or not, so the
        -- label never moves as it comes and goes.
        , Html.span [ class "av-side-count", id ("side-" ++ row.entry.key ++ "-count") ]
            [ Html.text (Maybe.withDefault "" row.count) ]
        ]
        :: List.map nestedView row.nested


nestedView : Nested -> Html msg
nestedView n =
    Html.a [ href n.href, class "av-side-row is-nested", classList [ ( "is-on", n.active ) ] ]
        [ Html.span [ class "av-side-label" ] [ Html.text n.label ] ]


{-| What a section's row counts: the chat its unread threads (9+ past
nine), the releases the live version.
-}
counts : { unread : Int, live : Maybe String } -> Section -> Maybe String
counts { unread, live } section =
    case section of
        Sections.Chat ->
            if unread > 9 then
                Just "9+"

            else if unread > 0 then
                Just (String.fromInt unread)

            else
                Nothing

        Sections.Releases ->
            live

        _ ->
            Nothing
