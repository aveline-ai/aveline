module Ui.Topbar exposing (Fit, Tab, budget, counts, fit, railFrom, rowStart, tabWidth, view)

{-| A workspace's sections in its top bar (the owner's decision 14: one
top bar on a wide screen, every section a top-level entry): Chat,
Releases, Docs, Queries, Team and Skills, side by side in one even row
(every entry the same kind of tab, the same 4px between each), the
route's lit. A view over the ONE
`Workspace.Sections` list.

**Where the row starts.** From 1024px (`railFrom`) a section's rail and
its content are side by side (`Ui.TwoPane`), and the row starts at the
line between them: 8px right of the rail's edge (`rowStart`, 348), in
every section, so it never moves. The sheet does it (03-shell: the
switcher's box is as wide as the rail, `--rail-w`); `budget` counts it.
Under 1024px there is one pane and no line, and the row follows the
switcher.

**Every entry is its word** (the owner: "as big as needed to fit them, not
extra padding", and "I dont want any numbers in the top bar"): the label
and the same 12px each side, nothing else and nothing reserved. The unread
count and the live version are not in the bar or in More: they are where
they already were (the thread list and the bell; the Releases section;
the phone's drawer, `Ui.Drawer`, which `counts` is for). So nothing in the
row changes as news arrives.

**The fit rule.** The row never wraps and never moves. Each entry's width
is known before it is drawn (`tabWidth`: its label at the bar's face and
its padding);
the room the sections have is the bar's width less what its other parts
reserve (`budget`). Entries are taken in the list's order while they fit;
when some do not, those that do are taken while they fit beside a "More"
button, and the rest go in More's menu (`fit`). The active one in More
lights More.

-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, href, id, type_)
import Html.Events exposing (onClick)
import Workspace.Route as WRoute
import Workspace.Sections as Sections exposing (Section)


{-| An entry as the bar draws it: its section's entry, lit or not.
-}
type alias Tab =
    { entry : Sections.Entry
    , active : Bool
    }


{-| What is drawn in the row, and what goes in More (empty: no More).
-}
type alias Fit =
    { shown : List Tab
    , more : List Tab
    }


{-| An entry's width in pixels, never under what the browser draws: 8 a
character of its label at the bar's 13px medium face (measured: "Chat"
27.6px, "Releases" 53.7, "Docs" 29.3, "Queries" 46.1, "Team" 32.5,
"Skills" 32.1: the widest a character is Team's 8.1, which the padding's
spare pixel covers), and 25 of padding (24, and a pixel for the face's
rounding).
Nothing else: an entry shows its word alone.
-}
tabWidth : Sections.Entry -> Int
tabWidth entry =
    8 * String.length entry.label + 25


{-| From this width a section's rail and its content are side by side (the
sheet's 1024px), and the row starts at the line between them.
-}
railFrom : Int
railFrom =
    1024


{-| Where the row starts from `railFrom`: the rail's width (340, the
sheet's `--rail-w`) and the bar's one gap (8).
-}
rowStart : Int
rowStart =
    340 + 8


{-| The room the sections have in a bar this wide. Under `railFrom`: the
width less the bar's padding (24), the switcher (its name cut at 120: 176
with the mark and the chevron), the right end (the bell 44, the account
cut at 120, their gap 8) and the gaps around the row (28). From
`railFrom`: the width less where the row starts (`rowStart`), the same
right end, the bar's padding after it (12) and the gaps between the row
and the right end (16). The row starting further right, its room is
less at 1024 (476) than at 1023 (623): this build's six sections need
434 (57 + 89 + 57 + 81 + 57 + 73, and five gaps of 4), so they fit at
both, and from 834px under it (the room there is the width less 400).
From 768 to 833 what does not fit goes in More: Team and Skills up to
817 (Chat, Releases, Docs and Queries beside More need 296 + 4 + 57 =
357, and 768 has 368), Skills alone from 818 (five beside More need
418).
-}
budget : Int -> Int
budget width =
    if width >= railFrom then
        width - rowStart - (44 + 120 + 8) - 12 - 16

    else
        width - 24 - 176 - (44 + 120 + 8) - 28


{-| The More button's width: a tab like the others, its word by the same
rule (`tabWidth`: 4 characters and the padding, 57; drawn, 54.1).
-}
moreWidth : Int
moreWidth =
    8 * 4 + 25


{-| The tabs that fit in `room` pixels (4 between each), in order; the
rest in More.
-}
fit : Int -> List Tab -> Fit
fit room tabs =
    let
        widths =
            List.map (.entry >> tabWidth) tabs

        total =
            List.sum widths + 4 * max 0 (List.length tabs - 1)
    in
    if total <= room then
        { shown = tabs, more = [] }

    else
        let
            n =
                taken (room - moreWidth - 4) widths 0 0
        in
        { shown = List.take n tabs, more = List.drop n tabs }


taken : Int -> List Int -> Int -> Int -> Int
taken room widths used n =
    case widths of
        w :: rest ->
            let
                next =
                    used
                        + w
                        + (if n > 0 then
                            4

                           else
                            0
                          )
            in
            if next <= room then
                taken room rest next (n + 1)

            else
                n

        [] ->
            n


type alias Config msg =
    { pageBase : String
    , fit : Fit
    , moreOpen : Bool
    , onMore : msg
    , onPick : Section -> msg
    }


view : Config msg -> Html msg
view config =
    Html.nav [ class "av-tabsbar", attribute "aria-label" "Sections" ]
        (List.map (tabView config) config.fit.shown
            ++ (if List.isEmpty config.fit.more then
                    []

                else
                    [ moreView config ]
               )
        )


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


moreView : Config msg -> Html msg
moreView config =
    Html.div [ class "av-top-more" ]
        [ Html.button
            [ type_ "button"
            , id "nav-more"
            , class "av-top-tab"
            , classList [ ( "is-on", List.any .active config.fit.more ) ]
            , attribute "aria-haspopup" "menu"
            , attribute "aria-expanded"
                (if config.moreOpen then
                    "true"

                 else
                    "false"
                )
            , onClick config.onMore
            ]
            [ Html.span [ class "av-top-label" ] [ Html.text "More" ] ]
        , if config.moreOpen then
            Html.div [ id "more-menu", class "av-menu av-top-menu", attribute "tabindex" "-1", attribute "role" "menu", attribute "aria-label" "More sections" ]
                (List.map
                    (\tab ->
                        Html.a
                            [ href (WRoute.toPath config.pageBase tab.entry.route)
                            , id ("nav-" ++ tab.entry.key)
                            , attribute "role" "menuitem"
                            , class "av-menu-row"
                            , classList [ ( "is-current", tab.active ) ]
                            , onClick (config.onPick tab.entry.section)
                            ]
                            [ Html.span [ class "av-menu-grow" ] [ Html.text tab.entry.label ] ]
                    )
                    config.fit.more
                )

          else
            Html.text ""
        ]


{-| What a section's row counts in the phone's drawer (`Ui.Drawer`; the
top bar and More show no numbers): the chat its unread threads (9+ past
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
