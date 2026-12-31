module Workspace.Viewer exposing
    ( Config
    , GridAt
    , Key(..)
    , Look
    , Mode(..)
    , Reviewing
    , Scroll(..)
    , Shown
    , Stage
    , Stages
    , controls
    , dialogId
    , gridControlIds
    , gridTarget
    , indexOf
    , key
    , look
    , mapRows
    , neighbour
    , noStages
    , scrollTo
    , sizing
    , stageId
    , staged
    , tabIds
    , tabTarget
    , view
    , whileNoting
    )

{-| The Workspace's image viewer. Every image of the open thread, in order,
a message's and a card's alike: one at a time, fitted to the screen on a
dark ground, with
the count ("3 / 8"), who posted it and when, its first words, the
original in a new tab, and arrows that stop at the ends. On a mock grid's
cell the bar says the variant's name instead, large and always in one
place, so a person skimming the pages sees which look they are in.

Elm owns which image is open (`Workspace.Page`'s `viewer`, by image id).
The zoom and the pan, the pinch, the wheel and the swipe are the
`<av-zoom>` element's (`assets/js/workspace_viewer.js`): one per image
(keyed by its id), so a new image always starts fitted; a swipe comes
back as a `viewerswipe` event. Only the open image and its two neighbours
load.

A long image (a full page's screenshot) fitted to the screen is a thin
strip nobody can read, so each image opens in one of two modes (`Mode`,
decided by `sizing` from its stored size and the stage's): fitted, or at
its full width and scrolling down inside the stage. One button in the
bar (and F) changes the open image's mode; `key` is the viewer's key map.

On a grid's cell a person may review (`Config`'s `review`), the viewer
also carries the review's dock (the picks, the note, the tray's button), its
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
import Workspace.Api as W exposing (Image)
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
    , ask : W.Ask
    , variant : Int
    , page : Int
    }


{-| The image a grid move lands on; Nothing at an edge.

  - `dy`: the next page down (or up) that this variant has.
  - `dx`: the next variant across, on this page; where it lacks the page,
    its nearest one (of two as near, the one above), so a person going
    across always sees the next look. Only a variant with no cell at all
    is stepped over.

-}
gridTarget : GridAt -> Int -> Int -> Maybe Int
gridTarget g dx dy =
    let
        dv c =
            c.variant - g.variant

        dp c =
            c.page - g.page

        ahead c =
            if dx /= 0 then
                dv c * dx > 0

            else
                dv c == 0 && dp c * dy > 0

        far c =
            ( abs (dv c), abs (dp c), dp c )
    in
    g.cells |> List.filter ahead |> List.sortBy far |> List.head |> Maybe.map .imageId


{-| How the open image is laid out in the stage: fitted whole (and then
zoomed and panned by `<av-zoom>`), or at its full width, scrolling down.
-}
type Mode
    = Fit
    | FullWidth


{-| The stage's size in CSS pixels, as `<av-zoom>` measures it
(`viewerstage`).
-}
type alias Stage =
    { w : Float, h : Float }


{-| The last size each of the viewer's two stages said it has: a plain
image's, and the shorter one over a review's dock. Kept apart so the
mode of an image is decided from its own stage before it is drawn.
-}
type alias Stages =
    { plain : Maybe Stage, review : Maybe Stage }


noStages : Stages
noStages =
    { plain = Nothing, review = Nothing }


{-| A stage said its size (`reviewing`: the one over a review's dock).
-}
staged : Bool -> Stage -> Stages -> Stages
staged reviewing stage stages =
    if reviewing then
        { stages | review = Just stage }

    else
        { stages | plain = Just stage }


{-| The rule (docs/client.md, "The image viewer"). Full width is the
image's own width or the stage's, whichever is less: an image is never
enlarged. The two modes differ when the image at full width is taller
than the stage (by a pixel or more); otherwise fitted is full width and
there is nothing to choose.

An image opens at full width when both hold, and fitted otherwise:

  - it is long: more than two and a half times as tall as it is wide.
    No single screen is that shape (the tallest phones are 2.44), so one
    phone's screenshot, at any pixel density, always opens fitted: a
    mock of a phone drawn at three pixels a point is 1170 wide and must
    not open three screens tall.
  - fitted, it would be drawn at less than half its full width.

At exactly two and a half, or exactly half: fitted. A size that is not
known (zero, of the image or of the stage) is fitted, with nothing to
choose.

-}
sizing : { a | width : Int, height : Int } -> Stage -> { opens : Mode, differ : Bool }
sizing natural stage =
    let
        w =
            toFloat natural.width

        h =
            toFloat natural.height

        full =
            min w stage.w

        -- Fitted, a taller image is `w * stage.h / h` wide: compared by
        -- multiplying, so a whole-number case is exact.
        differ =
            full * h >= w * (stage.h + 1)

        long =
            2 * natural.height > 5 * natural.width

        small =
            2 * w * stage.h < full * h
    in
    if natural.width <= 0 || natural.height <= 0 || stage.w <= 0 || stage.h <= 0 then
        { opens = Fit, differ = False }

    else if differ && long && small then
        { opens = FullWidth, differ = True }

    else
        { opens = Fit, differ = differ }


{-| How the open image is drawn now, and whether the other mode would
draw it differently (the toggle is live only then).
-}
type alias Look =
    { mode : Mode, differ : Bool }


{-| The open image's look: the mode the rule opens it in, or the one the
reader chose for it (`chosen`) where there is a choice. Nothing until
its stage has said its size.
-}
look : Stages -> Bool -> Maybe Mode -> { a | width : Int, height : Int } -> Maybe Look
look stages reviewing chosen natural =
    (if reviewing then
        stages.review

     else
        stages.plain
    )
        |> Maybe.map
            (\stage ->
                let
                    sized =
                        sizing natural stage
                in
                { mode =
                    if sized.differ then
                        chosen |> Maybe.withDefault sized.opens

                    else
                        sized.opens
                , differ = sized.differ
                }
            )


{-| A stage as narrow as a phone's: there the dock under a review is the
note alone while it is written (05-workspace.css, the same width).
-}
phoneBelow : Float
phoneBelow =
    600


{-| The look while the cell's note is being written. On a phone the
keyboard and the note leave the image a short stage. An image that is
not long (`sizing`'s rule: a phone's screen, a desktop's) is fitted whole
to what is left, whatever mode it was in, so the person sees what they
are writing about, and there is no choice of mode until the note is
left. A long one fitted to so short a stage would be a sliver nobody
could read: it keeps its mode, so at full width the part the person had
scrolled to stays under their eyes. Wider than a phone, nothing changes.
-}
whileNoting : Stages -> Bool -> { a | width : Int, height : Int } -> Maybe Look -> Maybe Look
whileNoting stages noting natural drawn =
    case ( noting, stages.review ) of
        ( True, Just stage ) ->
            if stage.w < phoneBelow && 2 * natural.height <= 5 * natural.width then
                drawn |> Maybe.map (\_ -> { mode = Fit, differ = False })

            else
                drawn

        _ ->
            drawn


{-| A move of a scrolling image: by lines, by screens, to an end.
-}
type Scroll
    = Lines Int
    | Screens Int
    | ToTop
    | ToBottom


{-| Where a scroll lands: `top` of `view` pixels shown of `whole`. A line
is 40 pixels, a screen most of what is shown (so a line or two carries
over); never past an end.
-}
scrollTo : Scroll -> { top : Float, view : Float, whole : Float } -> Float
scrollTo scroll at =
    let
        to =
            case scroll of
                Lines n ->
                    at.top + toFloat n * 40

                Screens n ->
                    at.top + toFloat n * max 40 (at.view * 0.85)

                ToTop ->
                    0

                ToBottom ->
                    at.whole
    in
    clamp 0 (max 0 (at.whole - at.view)) to


{-| What a key is to the viewer: one of the review's (`Review.key`:
Escape, Enter in the note, the arrows, P, Shift and P), a scroll of the open image,
its mode's toggle, the phone's opened map put back, or nothing.
-}
type Key
    = Shared Review.Key
    | ScrollBy Scroll
    | ToggleMode
    | FoldMap
    | NoKey


{-| The viewer's key map (docs/client.md, "The image viewer"). Everything
`Review.key` decides stays as it decides it: Escape, Enter in the note,
P, and the arrows (Left and Right move between images, or across a
grid's variants; Up and Down move down a grid's pages, scrollable or
not). The viewer's own keys are never a text field's, never the tray's,
and never taken with Ctrl, Alt or the command key held:

  - Escape, where it would close the viewer, puts the phone's map back
    while that is open (`map`).
  - F changes the open image's mode, where the two modes differ.
  - On an image that scrolls: PageDown and Space a screen down, PageUp
    and Shift with Space a screen up, Home and End to the ends; off a
    grid, where Up and Down move nothing, they scroll by a line.
    Space on a button or a link is that control's press. While the
    scrolling stage itself has the focus these are the browser's own
    (it scrolls what has the focus), and are not taken twice.

-}
key : { reviewing : Bool, tray : Bool, picks : Bool, grid : Bool, map : Bool, look : Maybe Look } -> Review.Pressed -> Key
key state pressed =
    let
        free =
            not (pressed.tag == "INPUT" || pressed.tag == "TEXTAREA") && not state.tray && not pressed.held

        scrolls =
            (state.look |> Maybe.map .mode) == Just FullWidth

        toggles =
            (state.look |> Maybe.map .differ) == Just True

        -- The focused stage scrolls itself.
        mine =
            free && scrolls && pressed.id /= stageId

        onControl =
            pressed.tag == "BUTTON" || pressed.tag == "A"

        scroll by =
            if mine then
                ScrollBy by

            else
                NoKey
    in
    case Review.key { reviewing = state.reviewing, tray = state.tray, picks = state.picks } pressed of
        Review.Move 0 dy ->
            if state.grid then
                Shared (Review.Move 0 dy)

            else
                scroll (Lines dy)

        Review.CloseViewer ->
            if state.map then
                FoldMap

            else
                Shared Review.CloseViewer

        Review.NoKey ->
            case pressed.key of
                "PageDown" ->
                    scroll (Screens 1)

                "PageUp" ->
                    scroll (Screens -1)

                "Home" ->
                    scroll ToTop

                "End" ->
                    scroll ToBottom

                " " ->
                    if onControl then
                        NoKey

                    else if pressed.shift then
                        scroll (Screens -1)

                    else
                        scroll (Screens 1)

                _ ->
                    if (pressed.key == "f" || pressed.key == "F") && toggles && free then
                        ToggleMode

                    else
                        NoKey

        other ->
            Shared other


type alias Config msg =
    { shown : List Shown
    , at : Int
    , loaded : Set Int
    , failed : Set Int

    -- The stages' sizes as they said them (`staged`), and the mode the
    -- reader chose for the open image, if they chose one.
    , stages : Stages
    , chosen : Maybe Mode
    , stagedMsg : Bool -> Stage -> msg
    , setMode : Mode -> msg
    , close : msg
    , step : Int -> Maybe String -> msg
    , loadedMsg : Int -> msg
    , failedMsg : Int -> msg
    , tab : String -> msg

    -- A grid's moves (across variants, across pages) and a jump to a cell.
    , move : Int -> Int -> Maybe String -> msg
    , jump : Int -> msg

    -- On a phone the mini-map is small until it is tapped (`mapOpen`).
    , mapOpen : Bool
    , openMap : Bool -> msg

    -- The reader's review of the open grid (`Workspace.Review`), where
    -- they may write one: Nothing leaves the viewer as it is without.
    , review : Maybe (Reviewing msg)
    }


{-| A review being written in the viewer: the draft of the grid the open
cell belongs to (`draft`, by the grid's message), whether the tray is
open, and the messages its controls send (`go`: to a cell, from the
tray).
`noting`: the cell's note has the focus (`noted` says when it takes and
loses it; `noteDone` and `noteCancel` are the two ways out of it on a
phone).
-}
type alias Reviewing msg =
    { draft : Int -> Review.Draft
    , tray : Bool
    , toMsg : Int -> Review.Msg -> msg
    , openTray : Bool -> msg
    , go : Int -> msg
    , noting : Bool
    , noted : Bool -> msg
    , noteDone : msg
    , noteCancel : msg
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


{-| The same on a grid's cell: its four arrows, each only while it leads
somewhere.
-}
gridControlIds : GridAt -> List String
gridControlIds g =
    [ "av-viewer-orig", "av-viewer-x" ]
        ++ List.filterMap
            (\( name, dx, dy ) ->
                if gridTarget g dx dy == Nothing then
                    Nothing

                else
                    Just ("av-viewer-" ++ name)
            )
            [ ( "prev", -1, 0 ), ( "next", 1, 0 ), ( "up", 0, -1 ), ( "down", 0, 1 ) ]


{-| The controls Tab walks: the viewer's own (`controls`, or
`gridControlIds`) and, on a grid under review, the dock's after them; while the tray is open, the tray's alone. Where
the image has two modes (`toggles`) the mode's button comes first, as
it does in the bar; while the image scrolls in the stage (`scrolls`)
the stage itself comes after the bar's.
-}
tabIds : { own : List String, dock : List String, toggles : Bool, scrolls : Bool, tray : Maybe (List String) } -> List String
tabIds state =
    case state.tray of
        Just ids ->
            ids

        Nothing ->
            (if state.toggles then
                [ modeId ]

             else
                []
            )
                ++ List.concatMap
                    (\control ->
                        if control == "av-viewer-x" && state.scrolls then
                            [ control, stageId ]

                        else
                            [ control ]
                    )
                    state.own
                ++ state.dock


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


{-| The stage's id: what scrolls, and takes the focus, while the image is
at its full width.
-}
stageId : String
stageId =
    "av-viewer-stage"


modeId : String
modeId =
    "av-viewer-mode"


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
                            Just { grid = g, with = r, draft = r.draft g.messageId }

                        _ ->
                            Nothing

                trayOpen =
                    reviewing |> Maybe.map (\r -> r.with.tray) |> Maybe.withDefault False

                -- How the image is drawn: nothing until its stage has
                -- said its size (and the image is not shown until then).
                drawn =
                    if failed then
                        Just { mode = Fit, differ = False }

                    else
                        look config.stages (reviewing /= Nothing) config.chosen img
                            |> whileNoting config.stages noting img

                -- The cell's note is being written.
                noting =
                    reviewing |> Maybe.map (\r -> r.with.noting) |> Maybe.withDefault False

                scrolls =
                    (drawn |> Maybe.map .mode) == Just FullWidth

                differ =
                    (drawn |> Maybe.map .differ) == Just True

                ids =
                    tabIds
                        { own = current.grid |> Maybe.map gridControlIds |> Maybe.withDefault (controls config.at count)
                        , dock = reviewing |> Maybe.map (\r -> Review.dockIds r.grid r.draft) |> Maybe.withDefault []
                        , toggles = differ
                        , scrolls = scrolls
                        , tray =
                            case reviewing of
                                Just r ->
                                    if r.with.tray then
                                        Just (Review.trayIds (Review.trayRows r.grid r.draft) r.draft)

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

                arrow by name label icon enabled =
                    Html.button
                        [ A.type_ "button"
                        , class ("av-viewer-nav is-" ++ name)
                        , id ("av-viewer-" ++ name)
                        , A.disabled (not enabled)
                        , A.attribute "aria-label" label
                        , A.attribute "data-tip" label
                        , E.onClick (config.step by (Just ("av-viewer-" ++ name)))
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
                , classList
                    (( "has-review", reviewing /= Nothing )
                        :: ( "is-look", (reviewing |> Maybe.map (\r -> r.grid.ask)) == Just W.AsksLook )
                        :: ( "is-tray", trayOpen )
                        :: ( "is-noting", noting )
                        :: (current.grid |> Maybe.map nameRoom |> Maybe.withDefault [])
                    )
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
                            gridName g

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
                    , Html.button
                        ([ A.type_ "button"
                         , class "av-viewer-btn"
                         , id modeId
                         , A.attribute "aria-label" "Full width"
                         , A.attribute "aria-pressed" (bool scrolls)
                         , A.attribute "aria-disabled" (bool (not differ))
                         , A.attribute "aria-keyshortcuts" "F"

                         -- With nothing to choose it says so and Tab passes it by; it is
                         -- never `disabled`, which would drop the focus it may be holding
                         -- (and the keys with it) when the viewer moves on.
                         , A.tabindex
                            (if differ then
                                0

                             else
                                -1
                            )
                         , A.attribute "data-tip"
                            (if not differ then
                                "Already at full width"

                             else if scrolls then
                                "Fit to screen (F)"

                             else
                                "Full width (F)"
                            )
                         ]
                            ++ (if differ then
                                    [ E.onClick
                                        (config.setMode
                                            (if scrolls then
                                                Fit

                                             else
                                                FullWidth
                                            )
                                        )
                                    ]

                                else
                                    []
                               )
                        )
                        [ Icon.icon
                            (if scrolls then
                                "arrows-pointing-in"

                             else
                                "arrows-pointing-out"
                            )
                            Icon.S20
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
                            ([ class "av-viewer-stage"
                             , classList [ ( "is-loaded", loaded ), ( "is-failed", failed ), ( "in-grid", current.grid /= Nothing ) ]
                             , id stageId
                             , A.attribute "data-close" "1"
                             , A.attribute "data-w" (String.fromInt img.width)
                             , A.attribute "data-h" (String.fromInt img.height)
                             , E.on "viewerstage"
                                (D.map2 (\w h -> config.stagedMsg (reviewing /= Nothing) { w = w, h = h })
                                    (D.at [ "detail", "w" ] D.float)
                                    (D.at [ "detail", "h" ] D.float)
                                )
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
                                ++ (case drawn of
                                        Just { mode } ->
                                            case mode of
                                                Fit ->
                                                    [ A.attribute "data-mode" "fit" ]

                                                -- What scrolls takes the focus and says what it is.
                                                FullWidth ->
                                                    [ A.attribute "data-mode" "full"
                                                    , A.tabindex 0
                                                    , A.attribute "role" "group"
                                                    , A.attribute "aria-label" "The image at full width: it scrolls"
                                                    ]

                                        Nothing ->
                                            []
                                   )
                            )
                            (if failed then
                                [ Html.p [ class "av-viewer-failed" ] [ Html.text "This image didn't load." ] ]

                             else
                                [ -- How far down a scrolling image is (drawn by <av-zoom>; no sign while fitted).
                                  Html.span [ class "av-viewer-pos", A.attribute "aria-hidden" "true" ] [ Html.span [ class "av-viewer-pos-thumb" ] [] ]
                                , Html.img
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
                            { toMsg = r.with.toMsg r.grid.messageId
                            , openTray = r.with.openTray
                            , trayOpen = r.with.tray
                            , noting = r.with.noting
                            , focused = r.with.noted
                            , done = r.with.noteDone
                            , cancel = r.with.noteCancel
                            }
                            r.grid
                            img.id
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
                                r.grid
                                r.draft

                        else
                            Html.text ""

                    Nothing ->
                        Html.text ""
                , Keyed.node "div" [ class "av-viewer-preload", A.attribute "aria-hidden" "true" ] (preload -1 ++ preload 1)
                ]


bool : Bool -> String
bool b =
    if b then
        "true"

    else
        "false"


nameAt : List String -> Int -> String
nameAt names i =
    List.drop i names |> List.head |> Maybe.withDefault ""


{-| Where the open cell is: the variant's name, large, and under it which
variant of how many, the page's name, and which page of how many. A
count of one says nothing and is left out.
-}
gridName : GridAt -> Html msg
gridName g =
    let
        place said n names =
            if List.length names > 1 then
                Html.span [ class "av-viewer-name-of" ] [ Html.text (said ++ String.fromInt (n + 1) ++ " of " ++ String.fromInt (List.length names)) ]

            else
                Html.text ""
    in
    Html.div [ class "av-viewer-name", id "av-viewer-count", A.attribute "aria-live" "polite" ]
        [ Html.p [ class "av-viewer-name-variant" ] [ Html.text (nameAt g.variants g.variant) ]
        , Html.p [ class "av-viewer-name-page" ]
            [ place "" g.variant g.variants
            , Html.span [ class "av-viewer-name-pagename" ] [ Html.text (nameAt g.pages g.page) ]
            , place "page " g.page g.pages
            ]
        ]


{-| The room a grid's names take in the bar: by the longest of them, not
the open one, so the bar is one height from one variant to the next
(05-workspace.css: on a phone a name over 17 characters takes two lines,
on the narrowest one over 13: what fits on one in wide capitals).
-}
nameRoom : GridAt -> List ( String, Bool )
nameRoom g =
    let
        longest =
            g.variants |> List.map String.length |> List.maximum |> Maybe.withDefault 0
    in
    [ ( "is-named", True ), ( "has-mid", longest > 13 ), ( "has-long", longest > 17 ) ]


{-| The opened map's rows: 32px, or less where this many pages would not
fit between the bar and the dock (the map's own edges and the gaps
between rows taken off), and never under 16px.
-}
mapRows : Int -> String
mapRows pages =
    let
        n =
            max 1 pages

        edges =
            String.fromInt (46 + 3 * (n - 1)) ++ "px"
    in
    "repeat("
        ++ String.fromInt n
        ++ ", clamp(16px, (100dvh - var(--av-bar-h) - var(--av-dock-h) - env(safe-area-inset-top) - env(safe-area-inset-bottom) - "
        ++ edges
        ++ ") / "
        ++ String.fromInt n
        ++ ", 32px))"


{-| A grid's controls: across the variants (left, right), across the
pages (up, down), each only while it leads somewhere, and the mini-map:
every cell, the current one marked, a missing one empty; a tap jumps.
Under a review each cell also shows what the draft holds on it: a dot in
its middle for picked, a bar along its foot for a note (two shapes, and
the cell's name says both), and a variant picked whole is one solid bar
down its column.

On a phone the map would cover a corner of the mock, so it is small and
only shows; a tap on it (`openMap`) draws it at a finger's size, until a
cell is tapped or anything beside it.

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

        wholeAt v =
            draft |> Maybe.map (\d -> Review.wholeOf g d v == Review.AllOf) |> Maybe.withDefault False

        firstOf v =
            g.cells |> List.filter (\c -> c.variant == v) |> List.map .page |> List.minimum

        nav dx dy name label icon =
            Html.button
                [ A.type_ "button"
                , class ("av-viewer-nav is-" ++ name)
                , id ("av-viewer-" ++ name)
                , A.disabled (gridTarget g dx dy == Nothing)
                , A.attribute "aria-label" label
                , A.attribute "data-tip" label
                , E.onClick (config.move dx dy (Just ("av-viewer-" ++ name)))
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
        , Html.button
            [ A.type_ "button"
            , class "av-viewer-map-away"
            , classList [ ( "is-open", config.mapOpen ) ]
            , A.tabindex -1
            , A.attribute "aria-label" "Close the map"
            , E.onClick (config.openMap False)
            ]
            []
        , Html.div
            [ class "av-viewer-map"
            , classList [ ( "is-open", config.mapOpen ) ]
            , id "av-viewer-map"
            , A.attribute "role" "grid"
            , A.attribute "aria-label" "The grid"
            , A.style "grid-template-columns" ("repeat(" ++ String.fromInt (List.length g.variants) ++ ", 1fr)")
            , A.style "grid-template-rows"
                (if config.mapOpen then
                    mapRows (List.length g.pages)

                 else
                    "none"
                )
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
                                        , classList [ ( "is-on", v == g.variant && p == g.page ), ( "is-picked", mark.picked ), ( "has-note", noted ), ( "is-whole", wholeAt v ), ( "is-first", firstOf v == Just p ) ]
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
                ++ [ Html.button
                        [ A.type_ "button"
                        , class "av-viewer-map-open"
                        , id "av-viewer-map-open"
                        , A.tabindex -1
                        , A.attribute "aria-label" "Open the map of the grid"
                        , E.onClick (config.openMap True)
                        ]
                        []
                   ]
            )
        ]
