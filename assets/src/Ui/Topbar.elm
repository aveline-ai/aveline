module Ui.Topbar exposing (Tab, counts, railFrom, view)

{-| A workspace's sections in its top bar (the owner's decision 14: one
top bar on a wide screen, every section a top-level entry): Chat,
Releases, Docs, Queries, Team and Skills, side by side in one even row
(every entry the same kind of tab, the same 4px between each), the
route's lit. A view over the ONE `Workspace.Sections` list.

**From 1024px only** (`railFrom`; decision 17). The bar is drawn where a
section's rail and its content are side by side (`Ui.TwoPane`), and its
row starts at the line between them: 8px right of the rail's edge
(348px), in every section, so it never moves. The sheet does it
(03-shell: the switcher's box is as wide as the rail, `--rail-w`). Under
1024px the shell draws the phone's slim bar and its drawer instead
(`Ui.Shell`, `Ui.Drawer`): there is no row there, so no "More" and no
rule for what fits.

**Every entry is its word** (the owner: "as big as needed to fit them, not
extra padding", and "I dont want any numbers in the top bar"): the label
and the same 12px each side, nothing else and nothing reserved. The unread
count and the live version are not in the bar: they are where they
already were (the thread list and the bell; the Releases section; the
drawer, `Ui.Drawer`, which `counts` is for). So nothing in the row
changes as news arrives.

**The six always fit.** At 1024px, the narrowest the row is drawn, it has
476px (the width less where it starts, 348; the bell, 44; the account,
cut at 120; their gap, 8; the bar's padding, 12; and the gaps before the
right end, 16), and the six are drawn in 385px. The row never wraps (its
entries do not shrink). A seventh section, or longer words, would need
that sum done again: the smoke measures it (playwright/lib/frame.js,
`rowHolds`, which test-team calls at 1024 with the longest names).

-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, href, id)
import Html.Events exposing (onClick)
import Workspace.Route as WRoute
import Workspace.Sections as Sections exposing (Section)


{-| An entry as the bar draws it: its section's entry, lit or not.
-}
type alias Tab =
    { entry : Sections.Entry
    , active : Bool
    }


{-| From this width a section's rail and its content are side by side (the
sheet's 1024px), the top bar is drawn, and its row starts at the line
between them. Under it: the slim bar and the drawer (`Ui.Shell`).
-}
railFrom : Int
railFrom =
    1024


type alias Config msg =
    { pageBase : String
    , tabs : List Tab
    , onPick : Section -> msg
    }


view : Config msg -> Html msg
view config =
    Html.nav [ class "av-tabsbar", attribute "aria-label" "Sections" ]
        (List.map (tabView config) config.tabs)


tabView : Config msg -> Tab -> Html msg
tabView config tab =
    Html.a
        [ href (WRoute.toPath config.pageBase tab.entry.route)
        , id ("nav-" ++ tab.entry.key)
        , class "av-top-tab"
        , classList [ ( "is-on", tab.active ) ]
        , attribute "aria-current"
            (if tab.active then
                "page"

             else
                "false"
            )
        , onClick (config.onPick tab.entry.section)
        ]
        -- The word alone: no unread count, no version (the owner: no
        -- numbers in the top bar), so the tab is as wide as its word and
        -- nothing in the row changes as news arrives.
        [ Html.span [ class "av-top-label" ] [ Html.text tab.entry.label ] ]


{-| What a section's row counts in the phone's drawer (`Ui.Drawer`; the
top bar shows no numbers): the chat its unread threads (9+ past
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
