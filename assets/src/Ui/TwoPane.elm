module Ui.TwoPane exposing (Config, Side(..), Width(..), empty, head, view)

{-| The one frame every section of a workspace uses (the owner's words:
"the same structure so the page is familiar"): a rail of the section's
items (Chat's threads, Releases' versions; Docs' doc names, Queries' and
Skills' in their own PRs) and the content beside it (the thread, the
release, the doc).

  - The rail is one fixed width in every section (the sheet's `--rail-w`,
    340px, from 1024px), on the left (`RailLeft`); `RailRight` puts it on
    the right: one property of the frame (no section uses it, and the top
    bar's row starts at a left rail's edge).
  - The rail's head (`head`) holds the section's primary action and its
    filter (Chat: the views' menu and New thread; Docs: the views' menu and
    New doc).
  - One line under the heads: the rail's head (`av-col-head`) and the
    content's (`av-head`) take their height and bottom border from one
    rule in the sheet (`--head-h`; 05-workspace, "The frame's heads"), so
    the two lines are one line across the page in every section. A
    content with no head gets a blank one from the sheet. A content's
    head is an `av-head`, and no head says a height of its own.
  - Nothing picked, the content says what goes there and offers the
    section's action (`empty`), never an empty column.
  - The rail's rows are plain links marked `data-rail-row`; ArrowDown and
    ArrowUp move between them (`assets/js/workspace/workspace.js`), the
    picked one lit by its section. Picking one changes the content alone:
    the rail is the same element, so it keeps its scroll and nothing in it
    moves.
  - Under 1024px, one pane at a time: the rail, until an item is picked
    (`open`), then the content with its back arrow to the rail.
  - Some places take the whole width (`Whole`: the settings, "My agent",
    the doc editor): no rail.

-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, id)


type Side
    = RailLeft
    | RailRight


type Width
    = WithRail
    | Whole


type alias Config msg =
    { side : Side
    , width : Width
    , open : Bool
    , railLabel : String
    , rail : List (Html msg)
    , contentAttrs : List (Html.Attribute msg)
    , content : List (Html msg)

    -- something of `over` covers the whole frame (the Search Desk): the
    -- rail and the content stay as they are under it, out of reach
    , covered : Bool

    -- what floats over the frame (the viewer, who reacted)
    , over : List (Html msg)
    }


view : Config msg -> Html msg
view config =
    Html.div
        [ class "av-chat"
        , classList
            [ ( "is-open", config.open )
            , ( "is-whole", config.width == Whole )
            , ( "is-rail-right", config.side == RailRight )
            , ( "is-covered", config.covered )
            ]
        , id "workspace"
        ]
        ((case config.width of
            WithRail ->
                [ Html.aside [ class "av-list", attribute "aria-label" config.railLabel ] config.rail ]

            Whole ->
                []
         )
            ++ Html.section (class "av-pane" :: config.contentAttrs) config.content
            :: config.over
        )


{-| The rail's head: the section's primary action and its filter.
-}
head : List (Html msg) -> Html msg
head =
    Html.div [ class "av-col-head av-list-bar" ]


{-| The content with nothing picked: what goes there, and the section's
action when it has one.
-}
empty : { id : String, title : String, words : String, action : Maybe (Html msg) } -> Html msg
empty e =
    Html.div [ class "av-pane-empty", id e.id ]
        [ Html.div [ class "av-empty-words" ]
            ([ Html.p [ class "av-empty-title" ] [ Html.text e.title ]
             , Html.p [] [ Html.text e.words ]
             ]
                ++ (case e.action of
                        Just action ->
                            [ action ]

                        Nothing ->
                            []
                   )
            )
        ]
