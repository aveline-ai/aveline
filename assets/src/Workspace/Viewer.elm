module Workspace.Viewer exposing
    ( Config
    , GridAt
    , Reviewing
    , Shown
    , controls
    , dialogId
    , gridTarget
    , indexOf
    , neighbour
    , tabIds
    , tabTarget
    , view
    )

{-| The Workspace's image viewer. Every image of the open thread, in order,
a message's and a card's alike: one at a time, fitted to the screen on a
dark ground, with
the count ("3 / 8"), who posted it and when, its first words, the
original in a new tab, and arrows that stop at the ends.

Elm owns which image is open (`Workspace.Page`'s `viewer`, by image id).
The zoom and the pan, the pinch, the wheel and the swipe are the
`<av-zoom>` element's (`assets/js/workspace_viewer.js`): one per image
(keyed by its id), so a new image always starts fitted; a swipe comes
back as a `viewerswipe` event. Only the open image and its two neighbours
load.

On a grid's cell a person may review (`Config`'s `review`), the viewer
also carries the review's dock (Pick, the note, the tray's button), its
marks on the mini-map and, when it is open, the tray
(`Workspace.Review`). An image that is no grid's cell is as it always
was.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Html.Keyed as Keyed
import Json.Decode as D
import Set exposing (Set)
import Workspace.Api exposing (Image)
import Workspace.Icon as Icon
import Workspace.Review as Review


{-| One image of the thread with its caption: who posted it and when
("Agent · 3:15 pm"), and the message's first words ("" for none).
-}
type alias Shown =
    { image : Image
    , who : String
    , words : String
    , grid : Maybe GridAt
    }


{-| Where an image stands in its message's grid (docs/client.md, "Mock
grids"): the grid's message, its names and cells, and this image's
variant and page.
-}
type alias GridAt =
    { messageId : Int
    , variants : List String
    , pages : List String
    , cells : List { variant : Int, page : Int, imageId : Int }
    , variant : Int
    , page : Int
    }


{-| The image a grid move lands on: `dx` across the variants on the same
page, `dy` across the pages in the same variant, stepping over a missing
cell; Nothing at an edge.
-}
gridTarget : GridAt -> Int -> Int -> Maybe Int
gridTarget g dx dy =
    let
        nv =
            List.length g.variants

        np =
            List.length g.pages

        at v p =
            g.cells |> List.filter (\c -> c.variant == v && c.page == p) |> List.head |> Maybe.map .imageId

        go v p =
            if v < 0 || p < 0 || v >= nv || p >= np then
                Nothing

            else
                case at v p of
                    Just id ->
                        Just id

                    Nothing ->
                        go (v + dx) (p + dy)
    in
    if dx == 0 && dy == 0 then
        Nothing

    else
        go (g.variant + dx) (g.page + dy)


type alias Config msg =
    { shown : List Shown
    , at : Int
    , loaded : Set Int
    , failed : Set Int
    , close : msg
    , step : Int -> Maybe String -> msg
    , loadedMsg : Int -> msg
    , failedMsg : Int -> msg
    , tab : String -> msg

    -- A grid's moves (across variants, across pages) and a jump to a cell.
    , move : Int -> Int -> Maybe String -> msg
    , jump : Int -> msg

    -- The reader's review of the open grid (`Workspace.Review`), where
    -- they may write one: Nothing leaves the viewer as it is without.
    , review : Maybe (Reviewing msg)
    }


{-| A review being written in the viewer: the draft of the grid the open
cell belongs to (`draft`, by the grid's message), whether the tray is
open, and the messages its controls send (`go`: to a cell, from the
tray).
-}
type alias Reviewing msg =
    { draft : Int -> Review.Draft
    , tray : Bool
    , toMsg : Int -> Review.Msg -> msg
    , openTray : Bool -> msg
    , go : Int -> msg
    }


{-| Where an image is in the thread's list, if it is there.
-}
indexOf : Int -> List Shown -> Maybe Int
indexOf imageId shown =
    shown
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, s ) -> s.image.id == imageId)
        |> List.head
        |> Maybe.map Tuple.first


{-| The image one step on (`1`) or back (`-1`): it stops at the ends.
-}
neighbour : Int -> Int -> List Shown -> Maybe Shown
neighbour at by shown =
    if at + by < 0 then
        Nothing

    else
        shown |> List.drop (at + by) |> List.head


{-| The viewer's controls in the page's order, the arrows only while they
lead somewhere (a disabled one takes no focus).
-}
controls : Int -> Int -> List String
controls at count =
    [ "av-viewer-orig", "av-viewer-x" ]
        ++ (if at > 0 then
                [ "av-viewer-prev" ]

            else
                []
           )
        ++ (if at < count - 1 then
                [ "av-viewer-next" ]

            else
                []
           )


{-| The controls Tab walks: the viewer's own and, on a grid under review,
the dock's after them; while the tray is open, the tray's alone.
-}
tabIds : { at : Int, count : Int, reviewing : Bool, tray : Maybe (List String) } -> List String
tabIds state =
    case state.tray of
        Just ids ->
            ids

        Nothing ->
            controls state.at state.count
                ++ (if state.reviewing then
                        Review.dockIds

                    else
                        []
                   )


{-| Tab inside the viewer: the next control (Shift: the one before),
round from the last to the first, so the focus never leaves it. From
anywhere else (the dialog itself) the first, or with Shift the last.
-}
tabTarget : List String -> String -> Bool -> String
tabTarget ids current back =
    let
        n =
            List.length ids

        here =
            ids |> List.indexedMap Tuple.pair |> List.filter (\( _, c ) -> c == current) |> List.head |> Maybe.map Tuple.first

        pick i =
            ids |> List.drop (modBy (max 1 n) i) |> List.head |> Maybe.withDefault "av-viewer-x"
    in
    case ( here, back ) of
        ( Just i, False ) ->
            pick (i + 1)

        ( Just i, True ) ->
            pick (i - 1 + n)

        ( Nothing, False ) ->
            pick 0

        ( Nothing, True ) ->
            pick (n - 1)


{-| The dialog's id: the focus goes to it on opening, and back to it when
an arrow it held is spent at an end.
-}
dialogId : String
dialogId =
    "av-viewer-root"


view : Config msg -> Html msg
view config =
    case List.drop config.at config.shown |> List.head of
        Nothing ->
            Html.text ""

        Just current ->
            let
                count =
                    List.length config.shown

                img =
                    current.image

                failed =
                    Set.member img.id config.failed

                loaded =
                    Set.member img.id config.loaded

                -- The review of this cell's grid, with the cells it marks.
                reviewing =
                    case ( current.grid, config.review ) of
                        ( Just g, Just r ) ->
                            let
                                draft =
                                    r.draft g.messageId
                            in
                            Just { grid = g, with = r, draft = draft, marks = Review.rows g draft }

                        _ ->
                            Nothing

                trayOpen =
                    reviewing |> Maybe.map (\r -> r.with.tray) |> Maybe.withDefault False

                ids =
                    tabIds
                        { at = config.at
                        , count = count
                        , reviewing = reviewing /= Nothing
                        , tray =
                            case reviewing of
                                Just r ->
                                    if r.with.tray then
                                        Just (Review.trayIds r.marks r.draft)

                                    else
                                        Nothing

                                Nothing ->
                                    Nothing
                        }

                -- A press on the ground (the scrim, the stage around the
                -- image) closes; the image, the bar and the buttons do not.
                onGround =
                    E.on "click"
                        (D.at [ "target", "dataset", "close" ] D.string
                            |> D.map (\_ -> config.close)
                        )

                trap =
                    E.preventDefaultOn "keydown"
                        (D.map3 (\k t s -> ( k, t, s ))
                            (D.field "key" D.string)
                            (D.oneOf [ D.at [ "target", "id" ] D.string, D.succeed "" ])
                            (D.oneOf [ D.field "shiftKey" D.bool, D.succeed False ])
                            |> D.andThen
                                (\( k, t, s ) ->
                                    if k == "Tab" then
                                        D.succeed ( config.tab (tabTarget ids t s), True )

                                    else
                                        D.fail "other"
                                )
                        )

                arrow by key label icon enabled =
                    Html.button
                        [ A.type_ "button"
                        , class ("av-viewer-nav is-" ++ key)
                        , id ("av-viewer-" ++ key)
                        , A.disabled (not enabled)
                        , A.attribute "aria-label" label
                        , A.attribute "data-tip" label
                        , E.onClick (config.step by (Just ("av-viewer-" ++ key)))
                        ]
                        [ Icon.icon icon Icon.S24 ]

                preload by =
                    case neighbour config.at by config.shown of
                        Just s ->
                            [ ( String.fromInt s.image.id, Html.img [ A.src s.image.url, A.alt "", A.attribute "decoding" "async" ] [] ) ]

                        Nothing ->
                            []
            in
            Html.div
                [ class "av-viewer"
                , classList [ ( "has-review", reviewing /= Nothing ), ( "is-tray", trayOpen ) ]
                , id dialogId
                , A.attribute "role" "dialog"
                , A.attribute "aria-modal" "true"
                , A.attribute "aria-label" "Images"
                , A.attribute "data-close" "1"
                , A.tabindex -1
                , onGround
                , trap
                ]
                [ Html.div [ class "av-viewer-bar" ]
                    [ case current.grid of
                        Just g ->
                            Html.p [ class "av-viewer-count av-viewer-where", id "av-viewer-count", A.attribute "aria-live" "polite" ]
                                [ Html.span [ class "av-viewer-where-names" ] [ Html.text (nameAt g.variants g.variant ++ " · " ++ nameAt g.pages g.page) ]
                                , Html.span [ class "av-viewer-where-count" ]
                                    [ Html.text
                                        ("variant "
                                            ++ String.fromInt (g.variant + 1)
                                            ++ " of "
                                            ++ String.fromInt (List.length g.variants)
                                            ++ " · page "
                                            ++ String.fromInt (g.page + 1)
                                            ++ " of "
                                            ++ String.fromInt (List.length g.pages)
                                        )
                                    ]
                                ]

                        Nothing ->
                            Html.p [ class "av-viewer-count", id "av-viewer-count", A.attribute "aria-live" "polite" ]
                                [ Html.text (String.fromInt (config.at + 1) ++ " / " ++ String.fromInt count) ]
                    , Html.p [ class "av-viewer-caption" ]
                        [ Html.span [ class "av-viewer-who" ] [ Html.text current.who ]
                        , if current.words == "" then
                            Html.text ""

                          else
                            Html.span [ class "av-viewer-words" ] [ Html.text current.words ]
                        ]
                    , Html.a
                        [ class "av-viewer-btn"
                        , id "av-viewer-orig"
                        , A.href img.url
                        , A.target "_blank"
                        , A.rel "noopener noreferrer"
                        , A.attribute "aria-label" "Open the original in a new tab"
                        , A.attribute "data-tip" "Open original"
                        ]
                        [ Icon.icon "arrow-top-right-on-square" Icon.S20 ]
                    , Html.button
                        [ A.type_ "button"
                        , class "av-viewer-btn"
                        , id "av-viewer-x"
                        , A.attribute "aria-label" "Close"
                        , A.attribute "data-tip" "Close"
                        , E.onClick config.close
                        ]
                        [ Icon.icon "x-mark" Icon.S24 ]
                    ]
                , Keyed.node "div"
                    [ class "av-viewer-frame", A.attribute "data-close" "1" ]
                    [ ( String.fromInt img.id
                      , Html.node "av-zoom"
                            [ class "av-viewer-stage"
                            , classList [ ( "is-loaded", loaded ), ( "is-failed", failed ) ]
                            , A.attribute "data-close" "1"
                            , A.attribute "data-w" (String.fromInt img.width)
                            , A.attribute "data-h" (String.fromInt img.height)
                            , E.on "viewerswipe"
                                (D.at [ "detail" ] D.int
                                    |> D.map
                                        (\by ->
                                            if current.grid /= Nothing then
                                                config.move by 0 Nothing

                                            else
                                                config.step by Nothing
                                        )
                                )
                            , E.on "viewerswipev" (D.at [ "detail" ] D.int |> D.map (\by -> config.move 0 by Nothing))
                            ]
                            (if failed then
                                [ Html.p [ class "av-viewer-failed" ] [ Html.text "This image didn't load." ] ]

                             else
                                [ Html.img
                                    [ class "av-viewer-img"
                                    , A.src img.url
                                    , A.alt ""
                                    , A.attribute "draggable" "false"
                                    , E.on "load" (D.succeed (config.loadedMsg img.id))
                                    , E.on "error" (D.succeed (config.failedMsg img.id))
                                    ]
                                    []
                                , Html.span [ class "av-viewer-spin", A.attribute "aria-hidden" "true" ] []
                                ]
                            )
                      )
                    ]
                , case current.grid of
                    Just g ->
                        gridControls config g (reviewing |> Maybe.map .draft)

                    Nothing ->
                        Html.div [ class "av-viewer-arrows" ]
                            [ arrow -1 "prev" "Previous image" "chevron-left" (config.at > 0)
                            , arrow 1 "next" "Next image" "chevron-right" (config.at < count - 1)
                            ]
                , case reviewing of
                    Just r ->
                        Review.dock
                            { toMsg = r.with.toMsg r.grid.messageId, openTray = r.with.openTray, trayOpen = r.with.tray }
                            { imageId = img.id, name = nameAt r.grid.variants r.grid.variant ++ " · " ++ nameAt r.grid.pages r.grid.page }
                            r.marks
                            r.draft

                    Nothing ->
                        Html.text ""
                , case reviewing of
                    Just r ->
                        if r.with.tray then
                            Review.tray
                                { toMsg = r.with.toMsg r.grid.messageId
                                , openTray = r.with.openTray
                                , go = r.with.go
                                , thumb = \imageId -> config.shown |> List.filter (\s -> s.image.id == imageId) |> List.head |> Maybe.map (\s -> s.image.url)
                                }
                                r.marks
                                r.draft

                        else
                            Html.text ""

                    Nothing ->
                        Html.text ""
                , Keyed.node "div" [ class "av-viewer-preload", A.attribute "aria-hidden" "true" ] (preload -1 ++ preload 1)
                ]


nameAt : List String -> Int -> String
nameAt names i =
    List.drop i names |> List.head |> Maybe.withDefault ""


{-| A grid's controls: across the variants (left, right), across the
pages (up, down), each only while it leads somewhere, and the mini-map:
every cell, the current one marked, a missing one empty; a tap jumps.
Under a review each cell also shows what the draft holds on it: a dot in
its middle for picked, a bar along its foot for a note (two shapes, and
the cell's name says both).
-}
gridControls : Config msg -> GridAt -> Maybe Review.Draft -> Html msg
gridControls config g draft =
    let
        markAt imageId =
            draft |> Maybe.map (Review.markOf imageId) |> Maybe.withDefault { picked = False, note = "" }

        said mark =
            (if mark.picked then
                ", picked"

             else
                ""
            )
                ++ (if String.trim mark.note /= "" then
                        ", has a note"

                    else
                        ""
                   )

        nav dx dy key label icon =
            Html.button
                [ A.type_ "button"
                , class ("av-viewer-nav is-" ++ key)
                , id ("av-viewer-" ++ key)
                , A.disabled (gridTarget g dx dy == Nothing)
                , A.attribute "aria-label" label
                , A.attribute "data-tip" label
                , E.onClick (config.move dx dy (Just ("av-viewer-" ++ key)))
                ]
                [ Icon.icon icon Icon.S24 ]

        cellAt v p =
            g.cells |> List.filter (\c -> c.variant == v && c.page == p) |> List.head
    in
    Html.div [ class "av-viewer-arrows is-grid" ]
        [ nav -1 0 "prev" "Previous variant" "chevron-left"
        , nav 1 0 "next" "Next variant" "chevron-right"
        , nav 0 -1 "up" "Previous page" "arrow-up"
        , nav 0 1 "down" "Next page" "arrow-down"
        , Html.div
            [ class "av-viewer-map"
            , id "av-viewer-map"
            , A.attribute "role" "grid"
            , A.attribute "aria-label" "The grid"
            , A.style "grid-template-columns" ("repeat(" ++ String.fromInt (List.length g.variants) ++ ", 1fr)")
            ]
            (List.concatMap
                (\p ->
                    List.indexedMap
                        (\v _ ->
                            case cellAt v p of
                                Just c ->
                                    let
                                        mark =
                                            markAt c.imageId

                                        noted =
                                            String.trim mark.note /= ""
                                    in
                                    Html.button
                                        [ A.type_ "button"
                                        , class "av-viewer-map-cell"
                                        , classList [ ( "is-on", v == g.variant && p == g.page ), ( "is-picked", mark.picked ), ( "has-note", noted ) ]
                                        , A.attribute "aria-label" (nameAt g.variants v ++ ", " ++ nameAt g.pages p ++ said mark)
                                        , A.attribute "data-tip" (nameAt g.variants v ++ " · " ++ nameAt g.pages p ++ said mark)
                                        , E.onClick (config.jump c.imageId)
                                        ]
                                        [ Html.span [ class "av-viewer-map-pick", A.attribute "aria-hidden" "true" ] []
                                        , Html.span [ class "av-viewer-map-note", A.attribute "aria-hidden" "true" ] []
                                        ]

                                Nothing ->
                                    Html.span [ class "av-viewer-map-cell is-missing", A.attribute "aria-hidden" "true" ] []
                        )
                        g.variants
                )
                (List.range 0 (List.length g.pages - 1))
            )
        ]
