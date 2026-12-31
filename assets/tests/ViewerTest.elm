module ViewerTest exposing (suite)

{-| The image viewer's two modes (docs/client.md, "The image viewer"): the
rule that opens a long image at its full width (a table of image sizes
by stage sizes), the toggle in the bar, the keys (which scroll, which
move, which are left alone), where a scroll lands, the stage that takes
the focus while it scrolls, and, through the page, that a chosen mode is
the open image's alone.
-}

import Expect
import Html.Attributes
import Json.Encode as E
import Set
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id)
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Page as Page
import Workspace.Review as Review
import Workspace.Route as Route
import Workspace.Viewer as Viewer exposing (Key(..), Mode(..), Scroll(..))



-- THE RULE


{-| A 1728 by 1000 window's stage (72px gutters, the bar, 16px under), a
1440 by 800 laptop's, a 390 by 844 phone's (in a browser, its bars
showing: 664px), that phone's over a review's dock, and the phone on its
side.
-}
desk : Viewer.Stage
desk =
    { w = 1584, h = 928 }


laptop : Viewer.Stage
laptop =
    { w = 1296, h = 728 }


phone : Viewer.Stage
phone =
    { w = 390, h = 600 }


phoneReview : Viewer.Stage
phoneReview =
    { w = 390, h = 540 }


sideways : Viewer.Stage
sideways =
    { w = 700, h = 318 }


sized : Int -> Int -> Viewer.Stage -> { opens : Mode, differ : Bool }
sized w h in_ =
    Viewer.sizing { width = w, height = h } in_


fitted : { opens : Mode, differ : Bool }
fitted =
    { opens = Fit, differ = False }


fitsWithChoice : { opens : Mode, differ : Bool }
fitsWithChoice =
    { opens = Fit, differ = True }


full : { opens : Mode, differ : Bool }
full =
    { opens = FullWidth, differ = True }


rule : Test
rule =
    describe "the rule: which mode an image opens in, and whether there is another"
        ([ ( "a 1280x800 shot on a large screen fits whole at its own size: nothing to choose", sized 1280 800 desk, fitted )
         , ( "the same on a laptop is a little taller than the stage: fitted, full width on offer", sized 1280 800 laptop, fitsWithChoice )
         , ( "a full page, 1280x3600, on a large screen: full width", sized 1280 3600 desk, full )
         , ( "and on a laptop", sized 1280 3600 laptop, full )
         , ( "a phone's page at 2x, 780x4800, on a desktop: full width (its own 780)", sized 780 4800 desk, full )
         , ( "a phone's page, 390x2400, on a phone: full width", sized 390 2400 phone, full )
         , ( "the same at 2x, 780x4800, on a phone: full width (the stage's 390)", sized 780 4800 phone, full )
         , ( "a desktop's page, 1280x3600, on a phone stays fitted (55% of the phone's width)", sized 1280 3600 phone, fitsWithChoice )
         , ( "and on a phone on its side is a sliver fitted: full width", sized 1280 3600 sideways, full )
         , ( "a panorama, 3000x600, fits the width: nothing to choose", sized 3000 600 desk, fitted )
         , ( "and on a phone", sized 3000 600 phone, fitted )
         , ( "two screens of a desktop, 1280x1800, stay fitted", sized 1280 1800 desk, fitsWithChoice )
         , ( "a page not yet two and a half times as tall as wide, 1280x3000, stays fitted", sized 1280 3000 desk, fitsWithChoice )
         ]
            |> List.map (\( name, got, want ) -> test name (\_ -> got |> Expect.equal want))
        )


{-| One screen of a phone is never opened long, whatever its pixels: on
a desktop its "full width" is two or three times the phone's own, and
fitted it is about as large as the phone.
-}
oneScreen : Test
oneScreen =
    describe "the rule: one phone's screen always opens fitted"
        ([ ( "780x1688 (2x) on a phone", sized 780 1688 phone )
         , ( "over a review's dock", sized 780 1688 phoneReview )
         , ( "on a large screen", sized 780 1688 desk )
         , ( "on a phone on its side", sized 780 1688 sideways )
         , ( "1170x2532 (3x) on a large screen", sized 1170 2532 desk )
         , ( "1170x2532 on a laptop over a review's dock", sized 1170 2532 { w = 1136, h = 676 } )
         , ( "1290x2796 (3x, the largest)", sized 1290 2796 laptop )
         , ( "1080x2400 (20:9)", sized 1080 2400 desk )
         , ( "1644x3840 (21:9)", sized 1644 3840 desk )
         , ( "1080x2640 (22:9, the tallest made)", sized 1080 2640 desk )
         ]
            |> List.map (\( name, got ) -> test name (\_ -> got |> Expect.equal fitsWithChoice))
        )


edges : Test
edges =
    describe "the rule's edges"
        ([ ( "long, and fitted at exactly half the full width: fitted", sized 200 1200 { w = 1000, h = 600 }, fitsWithChoice )
         , ( "a pixel taller, under half: full width", sized 200 1201 { w = 1000, h = 600 }, full )
         , ( "a pixel shorter: fitted", sized 200 1199 { w = 1000, h = 600 }, fitsWithChoice )
         , ( "exactly half where the stage is the narrower", sized 2000 6000 { w = 1000, h = 1500 }, fitsWithChoice )
         , ( "and a pixel taller there", sized 2000 6001 { w = 1000, h = 1500 }, full )
         , ( "under half, and exactly two and a half times as tall as wide: fitted", sized 400 1000 { w = 1000, h = 400 }, fitsWithChoice )
         , ( "a pixel taller than that: full width", sized 400 1001 { w = 1000, h = 400 }, full )
         , ( "a pixel shorter than two and a half: fitted", sized 400 999 { w = 1000, h = 400 }, fitsWithChoice )
         , ( "under half but not long (twice as tall as wide): fitted", sized 1000 2000 { w = 1000, h = 600 }, fitsWithChoice )
         , ( "long but over half: fitted", sized 400 1100 { w = 1000, h = 600 }, fitsWithChoice )
         , ( "as tall as the stage at full width: nothing to choose", sized 1000 600 { w = 1000, h = 600 }, fitted )
         , ( "under a pixel taller: nothing to choose", sized 2000 1201 { w = 1000, h = 600 }, fitted )
         , ( "a pixel taller: a choice", sized 1000 601 { w = 1000, h = 600 }, fitsWithChoice )
         , ( "a tiny image is never enlarged: it fits at its own size", sized 16 16 desk, fitted )
         , ( "a tiny long one that fits the stage at its own size: nothing to choose", sized 10 100 desk, fitted )
         , ( "a small tall one, 100x300 in a 200px stage, stays fitted (67%)", sized 100 300 { w = 1000, h = 200 }, fitsWithChoice )
         , ( "a small long one, 100x1000, is full width at its own 100, never wider", sized 100 1000 { w = 1000, h = 200 }, full )
         , ( "a width that is not known", sized 0 3600 desk, fitted )
         , ( "a height that is not known", sized 1280 0 desk, fitted )
         , ( "neither", sized 0 0 desk, fitted )
         , ( "a negative size", sized -5 3600 desk, fitted )
         , ( "a stage with no width", sized 1280 3600 { w = 0, h = 928 }, fitted )
         , ( "a stage with no height", sized 1280 3600 { w = 1584, h = 0 }, fitted )
         ]
            |> List.map (\( name, got, want ) -> test name (\_ -> got |> Expect.equal want))
        )


looks : Test
looks =
    let
        stages =
            Viewer.noStages |> Viewer.staged False desk |> Viewer.staged True phoneReview

        tall =
            { width = 1280, height = 3600 }
    in
    describe "the open image's look"
        [ test "nothing until its stage has said its size; each stage is its own" <|
            \_ ->
                Expect.all
                    [ \_ -> Viewer.look Viewer.noStages False Nothing tall |> Expect.equal Nothing
                    , \_ -> Viewer.look (Viewer.staged True desk Viewer.noStages) False Nothing tall |> Expect.equal Nothing
                    , \_ -> Viewer.look stages False Nothing tall |> Expect.equal (Just { mode = FullWidth, differ = True })
                    , \_ -> Viewer.look (Viewer.staged True { w = 390, h = 720 } stages) True Nothing { width = 780, height = 2200 } |> Expect.equal (Just { mode = Fit, differ = True })
                    , \_ -> Viewer.look (Viewer.staged True { w = 390, h = 384 } stages) True Nothing { width = 780, height = 2200 } |> Expect.equal (Just { mode = FullWidth, differ = True })
                    , \_ -> Viewer.look stages False Nothing { width = 1280, height = 800 } |> Expect.equal (Just { mode = Fit, differ = False })
                    ]
                    ()
        , test "while a note is written on a phone an image that is not long is fitted whole, with no choice; a long one, and anything wider than a phone, is as it was" <|
            \_ ->
                let
                    onPhone =
                        Viewer.staged True phoneReview Viewer.noStages

                    deskStage =
                        Viewer.staged True desk Viewer.noStages

                    aScreen =
                        { width = 780, height = 1688 }

                    aLong =
                        { width = 780, height = 2200 }

                    atFull =
                        Just { mode = FullWidth, differ = True }

                    whole =
                        Just { mode = Fit, differ = False }
                in
                Expect.all
                    [ \_ -> Viewer.whileNoting onPhone True aScreen atFull |> Expect.equal whole
                    , \_ -> Viewer.whileNoting onPhone True aScreen (Just { mode = Fit, differ = True }) |> Expect.equal whole
                    , \_ -> Viewer.whileNoting onPhone False aScreen atFull |> Expect.equal atFull
                    , \_ -> Viewer.whileNoting onPhone True aLong atFull |> Expect.equal atFull
                    , \_ -> Viewer.whileNoting onPhone True aLong (Just { mode = Fit, differ = True }) |> Expect.equal (Just { mode = Fit, differ = True })

                    -- Exactly two and a half times as tall is not long (`sizing`).
                    , \_ -> Viewer.whileNoting onPhone True { width = 400, height = 1000 } atFull |> Expect.equal whole
                    , \_ -> Viewer.whileNoting onPhone True { width = 400, height = 1001 } atFull |> Expect.equal atFull
                    , \_ -> Viewer.whileNoting deskStage True aScreen atFull |> Expect.equal atFull
                    , \_ -> Viewer.whileNoting (Viewer.staged True { w = 599, h = 400 } Viewer.noStages) True aScreen atFull |> Expect.equal whole
                    , \_ -> Viewer.whileNoting (Viewer.staged True { w = 600, h = 400 } Viewer.noStages) True aScreen atFull |> Expect.equal atFull

                    -- A stage that has not said its size, or an image not drawn yet: nothing to change.
                    , \_ -> Viewer.whileNoting Viewer.noStages True aScreen atFull |> Expect.equal atFull
                    , \_ -> Viewer.whileNoting onPhone True aScreen Nothing |> Expect.equal Nothing
                    ]
                    ()
        , test "a chosen mode wins where there is a choice, and is nothing where there is none" <|
            \_ ->
                Expect.all
                    [ \_ -> Viewer.look stages False (Just Fit) tall |> Expect.equal (Just { mode = Fit, differ = True })
                    , \_ -> Viewer.look stages False (Just FullWidth) { width = 1280, height = 1800 } |> Expect.equal (Just { mode = FullWidth, differ = True })
                    , \_ -> Viewer.look stages False (Just FullWidth) { width = 1280, height = 800 } |> Expect.equal (Just { mode = Fit, differ = False })
                    ]
                    ()
        ]



-- THE KEYS


scrolling : Maybe Viewer.Look
scrolling =
    Just { mode = FullWidth, differ = True }


fittedTall : Maybe Viewer.Look
fittedTall =
    Just { mode = Fit, differ = True }


plain : Maybe Viewer.Look
plain =
    Just { mode = Fit, differ = False }


type alias On =
    { reviewing : Bool, tray : Bool, picks : Bool, grid : Bool, map : Bool, look : Maybe Viewer.Look }


image : On
image =
    { reviewing = False, tray = False, picks = False, grid = False, map = False, look = scrolling }


cell : On
cell =
    { reviewing = True, tray = False, picks = True, grid = True, map = False, look = scrolling }


press : On -> String -> Key
press on k =
    pressOn on k "DIV" ""


pressOn : On -> String -> String -> String -> Key
pressOn on k tag elementId =
    Viewer.key on { key = k, tag = tag, id = elementId, held = False, shift = False, composing = False, repeat = False }


keys : Test
keys =
    describe "the keys"
        [ test "on an image that scrolls: PageDown, PageUp, Space, Home and End scroll it; off a grid Up and Down scroll by a line" <|
            \_ ->
                Expect.all
                    [ \_ -> press image "PageDown" |> Expect.equal (ScrollBy (Screens 1))
                    , \_ -> press image "PageUp" |> Expect.equal (ScrollBy (Screens -1))
                    , \_ -> press image " " |> Expect.equal (ScrollBy (Screens 1))
                    , \_ -> Viewer.key image { key = " ", tag = "DIV", id = "", held = False, shift = True, composing = False, repeat = False } |> Expect.equal (ScrollBy (Screens -1))
                    , \_ -> press image "Home" |> Expect.equal (ScrollBy ToTop)
                    , \_ -> press image "End" |> Expect.equal (ScrollBy ToBottom)
                    , \_ -> press image "ArrowDown" |> Expect.equal (ScrollBy (Lines 1))
                    , \_ -> press image "ArrowUp" |> Expect.equal (ScrollBy (Lines -1))
                    ]
                    ()
        , test "Left and Right still move between images, and Escape closes, scrolling or not" <|
            \_ ->
                Expect.all
                    [ \_ -> press image "ArrowLeft" |> Expect.equal (Shared (Review.Move -1 0))
                    , \_ -> press image "ArrowRight" |> Expect.equal (Shared (Review.Move 1 0))
                    , \_ -> press image "Escape" |> Expect.equal (Shared Review.CloseViewer)
                    , \_ -> press { image | look = plain } "ArrowRight" |> Expect.equal (Shared (Review.Move 1 0))
                    ]
                    ()
        , test "while the phone's map is open Escape puts it back, not the viewer away; a field and the tray still come first" <|
            \_ ->
                Expect.all
                    [ \_ -> press { cell | map = True } "Escape" |> Expect.equal FoldMap
                    , \_ -> press { cell | map = True, reviewing = False } "Escape" |> Expect.equal FoldMap
                    , \_ -> press cell "Escape" |> Expect.equal (Shared Review.CloseViewer)
                    , \_ -> pressOn { cell | map = True } "Escape" "TEXTAREA" Review.noteId |> Expect.equal (Shared Review.LeaveField)
                    , \_ -> press { cell | map = True, tray = True } "Escape" |> Expect.equal (Shared Review.CloseTray)
                    , \_ -> press { cell | map = True } "ArrowDown" |> Expect.equal (Shared (Review.Move 0 1))
                    ]
                    ()
        , test "on a grid Up and Down are its pages', never the scroll's; the other keys scroll a cell that scrolls" <|
            \_ ->
                Expect.all
                    [ \_ -> press cell "ArrowDown" |> Expect.equal (Shared (Review.Move 0 1))
                    , \_ -> press cell "ArrowUp" |> Expect.equal (Shared (Review.Move 0 -1))
                    , \_ -> press { cell | reviewing = False } "ArrowDown" |> Expect.equal (Shared (Review.Move 0 1))
                    , \_ -> press { cell | look = plain } "ArrowDown" |> Expect.equal (Shared (Review.Move 0 1))
                    , \_ -> press cell "ArrowRight" |> Expect.equal (Shared (Review.Move 1 0))
                    , \_ -> press cell "PageDown" |> Expect.equal (ScrollBy (Screens 1))
                    , \_ -> press cell " " |> Expect.equal (ScrollBy (Screens 1))
                    , \_ -> press cell "End" |> Expect.equal (ScrollBy ToBottom)
                    , \_ -> press cell "p" |> Expect.equal (Shared Review.PickWhole)
                    ]
                    ()
        , test "an image that does not scroll takes none of the scroll's keys" <|
            \_ ->
                [ "PageDown", "PageUp", " ", "Home", "End", "ArrowDown", "ArrowUp" ]
                    |> List.concatMap (\k -> [ press { image | look = plain } k, press { image | look = fittedTall } k, press { image | look = Nothing } k ])
                    |> List.filter (\got -> got /= NoKey)
                    |> Expect.equal []
        , test "a text field's keys are its own, the tray's are the tray's, and nothing is taken with Ctrl, Alt or the command key" <|
            \_ ->
                let
                    held k =
                        Viewer.key image { key = k, tag = "DIV", id = "", held = True, shift = False, composing = False, repeat = False }
                in
                Expect.all
                    [ \_ -> [ " ", "Home", "End", "PageDown", "f" ] |> List.map (\k -> pressOn cell k "TEXTAREA" Review.noteId) |> List.filter (\got -> got /= NoKey) |> Expect.equal []
                    , \_ -> [ " ", "Home", "End", "PageDown", "f" ] |> List.map (\k -> pressOn cell k "INPUT" "") |> List.filter (\got -> got /= NoKey) |> Expect.equal []
                    , \_ -> [ " ", "Home", "End", "PageDown", "f" ] |> List.map (press { cell | tray = True }) |> List.filter (\got -> got /= NoKey) |> Expect.equal []
                    , \_ -> [ " ", "Home", "End", "PageDown", "f" ] |> List.map held |> List.filter (\got -> got /= NoKey) |> Expect.equal []
                    , \_ -> pressOn cell "Escape" "TEXTAREA" Review.noteId |> Expect.equal (Shared Review.LeaveField)
                    , \_ -> press { cell | tray = True } "Escape" |> Expect.equal (Shared Review.CloseTray)
                    ]
                    ()
        , test "Space on a button or a link is that control's press; the other keys scroll from there" <|
            \_ ->
                Expect.all
                    [ \_ -> pressOn image " " "BUTTON" "av-viewer-x" |> Expect.equal NoKey
                    , \_ -> pressOn image " " "A" "av-viewer-orig" |> Expect.equal NoKey
                    , \_ -> pressOn image "PageDown" "BUTTON" "av-viewer-x" |> Expect.equal (ScrollBy (Screens 1))
                    ]
                    ()
        , test "while the scrolling stage has the focus the browser scrolls it: the keys are not taken twice" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        [ "PageDown", "PageUp", " ", "Home", "End", "ArrowDown", "ArrowUp" ]
                            |> List.map (\k -> pressOn image k "AV-ZOOM" Viewer.stageId)
                            |> List.filter (\got -> got /= NoKey)
                            |> Expect.equal []
                    , \_ -> pressOn cell "ArrowDown" "AV-ZOOM" Viewer.stageId |> Expect.equal (Shared (Review.Move 0 1))
                    , \_ -> pressOn image "ArrowRight" "AV-ZOOM" Viewer.stageId |> Expect.equal (Shared (Review.Move 1 0))
                    , \_ -> pressOn image "f" "AV-ZOOM" Viewer.stageId |> Expect.equal ToggleMode
                    ]
                    ()
        , test "F changes the mode only where the two modes differ" <|
            \_ ->
                Expect.all
                    [ \_ -> press image "f" |> Expect.equal ToggleMode
                    , \_ -> press image "F" |> Expect.equal ToggleMode
                    , \_ -> press { image | look = fittedTall } "f" |> Expect.equal ToggleMode
                    , \_ -> press cell "f" |> Expect.equal ToggleMode
                    , \_ -> press { image | look = plain } "f" |> Expect.equal NoKey
                    , \_ -> press { image | look = Nothing } "f" |> Expect.equal NoKey
                    ]
                    ()
        , test "a scroll lands a line or most of a screen on, at an end, never past one" <|
            \_ ->
                let
                    at top =
                        { top = top, view = 1000, whole = 3600 }
                in
                Expect.all
                    [ \_ -> Viewer.scrollTo (Screens 1) (at 0) |> Expect.within (Expect.Absolute 0.001) 850
                    , \_ -> Viewer.scrollTo (Screens -1) (at 850) |> Expect.within (Expect.Absolute 0.001) 0
                    , \_ -> Viewer.scrollTo (Screens 1) (at 2500) |> Expect.within (Expect.Absolute 0.001) 2600
                    , \_ -> Viewer.scrollTo (Screens -1) (at 100) |> Expect.within (Expect.Absolute 0.001) 0
                    , \_ -> Viewer.scrollTo (Lines 1) (at 0) |> Expect.within (Expect.Absolute 0.001) 40
                    , \_ -> Viewer.scrollTo (Lines -1) (at 20) |> Expect.within (Expect.Absolute 0.001) 0
                    , \_ -> Viewer.scrollTo ToBottom (at 0) |> Expect.within (Expect.Absolute 0.001) 2600
                    , \_ -> Viewer.scrollTo ToTop (at 2600) |> Expect.within (Expect.Absolute 0.001) 0
                    , \_ -> Viewer.scrollTo ToBottom { top = 0, view = 1000, whole = 600 } |> Expect.within (Expect.Absolute 0.001) 0
                    ]
                    ()
        ]



-- THE VIEW


type Sent
    = SetMode Mode
    | Staged Bool Viewer.Stage
    | Other


shot : Int -> Int -> Int -> Viewer.Shown
shot n w h =
    { image = { id = n, url = "/i/" ++ String.fromInt n, width = w, height = h }, who = "Agent", words = "", grid = Nothing }


{-| Image 1 a full page, image 2 an ordinary shot, image 3 a longish one
that opens fitted on a large screen (54% of its width).
-}
shots : List Viewer.Shown
shots =
    [ shot 1 1280 3600, shot 2 1280 800, shot 3 600 1700 ]


viewer : { at : Int, stages : Viewer.Stages, chosen : Maybe Mode, failed : Bool } -> Query.Single Sent
viewer state =
    Viewer.view
        { shown = shots
        , at = state.at
        , loaded = Set.empty
        , failed =
            if state.failed then
                Set.fromList [ 1, 2, 3 ]

            else
                Set.empty
        , stages = state.stages
        , chosen = state.chosen
        , stagedMsg = Staged
        , setMode = SetMode
        , close = Other
        , step = \_ _ -> Other
        , loadedMsg = \_ -> Other
        , failedMsg = \_ -> Other
        , tab = \_ -> Other
        , move = \_ _ _ -> Other
        , jump = \_ -> Other
        , mapOpen = False
        , openMap = \_ -> Other
        , review = Nothing
        }
        |> Query.fromHtml


onDesk : Viewer.Stages
onDesk =
    Viewer.staged False desk Viewer.noStages


attr : String -> String -> Test.Html.Selector.Selector
attr name value =
    attribute (Html.Attributes.attribute name value)


views : Test
views =
    describe "in the viewer"
        [ test "a full page opens at full width: the stage scrolls, takes the focus and says what it is; the toggle is pressed" <|
            \_ ->
                Expect.all
                    [ Query.find [ id "av-viewer-stage" ] >> Query.has [ attr "data-mode" "full", attribute (Html.Attributes.tabindex 0), attr "role" "group", attr "aria-label" "The image at full width: it scrolls" ]
                    , Query.find [ id "av-viewer-mode" ] >> Query.has [ attr "aria-pressed" "true", attr "aria-disabled" "false", attr "aria-label" "Full width", attr "data-tip" "Fit to screen (F)" ]
                    , Query.find [ id "av-viewer-mode" ] >> Event.simulate Event.click >> Event.expect (SetMode Fit)
                    ]
                    (viewer { at = 0, stages = onDesk, chosen = Nothing, failed = False })
        , test "fitted by choice: the stage is as it always was, and the toggle offers full width" <|
            \_ ->
                Expect.all
                    [ Query.find [ id "av-viewer-stage" ] >> Query.has [ attr "data-mode" "fit" ]
                    , Query.find [ id "av-viewer-stage" ] >> Query.hasNot [ attribute (Html.Attributes.tabindex 0) ]
                    , Query.find [ id "av-viewer-stage" ] >> Query.hasNot [ attr "role" "group" ]
                    , Query.find [ id "av-viewer-mode" ] >> Query.has [ attr "aria-pressed" "false", attr "aria-disabled" "false", attr "aria-label" "Full width", attr "data-tip" "Full width (F)" ]
                    , Query.find [ id "av-viewer-mode" ] >> Event.simulate Event.click >> Event.expect (SetMode FullWidth)
                    ]
                    (viewer { at = 0, stages = onDesk, chosen = Just Fit, failed = False })
        , test "an ordinary image is fitted and the toggle says there is nothing to choose: a press sends nothing" <|
            \_ ->
                Expect.all
                    [ Query.find [ id "av-viewer-stage" ] >> Query.has [ attr "data-mode" "fit" ]
                    , Query.find [ id "av-viewer-mode" ] >> Query.has [ attr "aria-pressed" "false", attr "aria-disabled" "true", attr "data-tip" "Already at full width" ]
                    , Query.find [ id "av-viewer-mode" ] >> Event.simulate Event.click >> Event.toResult >> Expect.err
                    ]
                    (viewer { at = 1, stages = onDesk, chosen = Just FullWidth, failed = False })
        , test "a longish image opens fitted with full width on offer" <|
            \_ ->
                Expect.all
                    [ Query.find [ id "av-viewer-stage" ] >> Query.has [ attr "data-mode" "fit" ]
                    , Query.find [ id "av-viewer-mode" ] >> Query.has [ attr "aria-pressed" "false", attr "aria-disabled" "false" ]
                    ]
                    (viewer { at = 2, stages = onDesk, chosen = Nothing, failed = False })
        , test "until the stage has said its size no mode is written (the image is not shown yet), and the toggle waits" <|
            \_ ->
                Expect.all
                    [ Query.find [ id "av-viewer-stage" ] >> Query.hasNot [ attr "data-mode" "fit" ]
                    , Query.find [ id "av-viewer-stage" ] >> Query.hasNot [ attr "data-mode" "full" ]
                    , Query.find [ id "av-viewer-mode" ] >> Query.has [ attr "aria-disabled" "true" ]
                    ]
                    (viewer { at = 0, stages = Viewer.noStages, chosen = Nothing, failed = False })
        , test "the stage says its size, and which stage it is" <|
            \_ ->
                viewer { at = 0, stages = Viewer.noStages, chosen = Nothing, failed = False }
                    |> Query.find [ id "av-viewer-stage" ]
                    |> Event.simulate (Event.custom "viewerstage" (E.object [ ( "detail", E.object [ ( "w", E.float 1584 ), ( "h", E.float 928 ) ] ) ]))
                    |> Event.expect (Staged False desk)
        , test "an image that did not load has no mode to choose" <|
            \_ ->
                Expect.all
                    [ Query.find [ id "av-viewer-stage" ] >> Query.has [ attr "data-mode" "fit" ]
                    , Query.find [ id "av-viewer-mode" ] >> Query.has [ attr "aria-disabled" "true" ]
                    ]
                    (viewer { at = 0, stages = onDesk, chosen = Nothing, failed = True })
        , test "the toggle is a button in the bar in both states, before the original and the close" <|
            \_ ->
                [ Nothing, Just Fit ]
                    |> List.map
                        (\chosen ->
                            viewer { at = 0, stages = onDesk, chosen = chosen, failed = False }
                                |> Query.find [ class "av-viewer-bar" ]
                                |> Query.findAll [ class "av-viewer-btn" ]
                                |> Expect.all
                                    [ Query.count (Expect.equal 3)
                                    , Query.first >> Query.has [ id "av-viewer-mode", Test.Html.Selector.tag "button" ]
                                    ]
                        )
                    |> List.map (\e -> \_ -> e)
                    |> (\all -> Expect.all all ())
        , test "Tab walks the toggle first where there are two modes, and the stage after the bar while it scrolls; otherwise as it always did" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Viewer.tabIds { own = Viewer.controls 1 3, dock = [], toggles = True, scrolls = True, tray = Nothing }
                            |> Expect.equal [ "av-viewer-mode", "av-viewer-orig", "av-viewer-x", "av-viewer-stage", "av-viewer-prev", "av-viewer-next" ]
                    , \_ ->
                        Viewer.tabIds { own = Viewer.controls 1 3, dock = [], toggles = True, scrolls = False, tray = Nothing }
                            |> Expect.equal [ "av-viewer-mode", "av-viewer-orig", "av-viewer-x", "av-viewer-prev", "av-viewer-next" ]
                    , \_ -> Viewer.tabIds { own = Viewer.controls 1 3, dock = [], toggles = False, scrolls = False, tray = Nothing } |> Expect.equal (Viewer.controls 1 3)
                    , \_ -> Viewer.tabIds { own = Viewer.controls 0 3, dock = [ "av-viewer-whole" ], toggles = True, scrolls = True, tray = Just [ "av-tray-x" ] } |> Expect.equal [ "av-tray-x" ]
                    , \_ -> viewer { at = 0, stages = onDesk, chosen = Nothing, failed = False } |> Query.find [ id "av-viewer-mode" ] |> Query.has [ attribute (Html.Attributes.tabindex 0) ]
                    , \_ -> viewer { at = 1, stages = onDesk, chosen = Nothing, failed = False } |> Query.find [ id "av-viewer-mode" ] |> Query.has [ attribute (Html.Attributes.tabindex -1) ]
                    ]
                    ()
        ]



-- THROUGH THE PAGE


message : W.Message
message =
    { id = 40
    , threadId = 7
    , kind = "text"
    , author = W.Agent W.deployer
    , body = "Shots"
    , replies = []
    , card = Nothing
    , images = List.map .image shots
    , at = 1000
    , clientRef = Nothing
    , aside = False
    , tags = []
    , reactions = []
    , refs = []
    , handoverRef = Nothing
    , links = []
    , form = Nothing
    , answersTo = Nothing
    , grid = Nothing
    , review = Nothing
    , archive = Nothing
    , archiveTap = Nothing
    }


page : Page.Model
page =
    let
        thread =
            { id = 7, title = "here", lastMessageMs = 9000, lastMessageId = 40, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }

        ( landed, _, _ ) =
            Page.init Config.defaults (Route.Thread 7)
                |> Tuple.first
                |> Page.update (Page.GotThread 0 (Ok { role = "member", me = "u-ann", thread = thread, shortcuts = [], messages = [ message ], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }))
    in
    landed


after : List Page.Msg -> Page.Model -> Page.Model
after msgs model =
    List.foldl (\m acc -> Page.update m acc |> (\( next, _, _ ) -> next)) model msgs


mode : Page.Model -> Query.Single Page.Msg
mode model =
    Page.view model |> Query.fromHtml |> Query.find [ id "av-viewer-mode" ]


stage : Page.Model -> Query.Single Page.Msg
stage model =
    Page.view model |> Query.fromHtml |> Query.find [ id "av-viewer-stage" ]


throughThePage : Test
throughThePage =
    let
        open =
            page |> after [ Page.OpenImage 1, Page.ViewerStaged False desk ]
    in
    describe "through the page"
        [ test "a full page opens at full width once its stage has said its size" <|
            \_ ->
                Expect.all
                    [ \_ -> stage (page |> after [ Page.OpenImage 1 ]) |> Query.hasNot [ attr "data-mode" "full" ]
                    , \_ -> stage open |> Query.has [ attr "data-mode" "full" ]
                    , \_ -> mode open |> Query.has [ attr "aria-pressed" "true" ]
                    ]
                    ()
        , test "the toggle and F fit it and bring it back" <|
            \_ ->
                Expect.all
                    [ \_ -> mode open |> Event.simulate Event.click |> Event.expect (Page.ViewerMode Fit Nothing)
                    , \_ -> stage (open |> after [ Page.ViewerMode Fit Nothing ]) |> Query.has [ attr "data-mode" "fit" ]
                    , \_ -> stage (open |> after [ Page.ViewerToggleMode "" ]) |> Query.has [ attr "data-mode" "fit" ]
                    , \_ -> stage (open |> after [ Page.ViewerToggleMode "", Page.ViewerToggleMode "" ]) |> Query.has [ attr "data-mode" "full" ]
                    ]
                    ()
        , test "F on an image with nothing to choose changes nothing" <|
            \_ ->
                open
                    |> after [ Page.ViewerStep 1 Nothing, Page.ViewerToggleMode "" ]
                    |> Expect.all
                        [ .viewerChosen >> Expect.equal Nothing
                        , stage >> Query.has [ attr "data-mode" "fit" ]
                        ]
        , test "a chosen mode is the open image's alone: the next opens as the rule says, and so does this one when come back to" <|
            \_ ->
                let
                    fittedOne =
                        open |> after [ Page.ViewerMode Fit Nothing ]
                in
                Expect.all
                    [ \_ -> fittedOne |> after [ Page.ViewerStep 1 Nothing ] |> stage |> Query.has [ attr "data-mode" "fit" ]
                    , \_ -> fittedOne |> after [ Page.ViewerStep 1 Nothing ] |> mode |> Query.has [ attr "aria-disabled" "true" ]
                    , \_ -> fittedOne |> after [ Page.ViewerStep 1 Nothing, Page.ViewerStep -1 Nothing ] |> stage |> Query.has [ attr "data-mode" "full" ]
                    , \_ -> open |> after [ Page.ViewerStep 1 Nothing, Page.ViewerStep 1 Nothing, Page.ViewerMode FullWidth Nothing, Page.ViewerStep -1 Nothing, Page.ViewerStep 1 Nothing ] |> stage |> Query.has [ attr "data-mode" "fit" ]
                    , \_ -> fittedOne |> after [ Page.ViewerJump 1 ] |> stage |> Query.has [ attr "data-mode" "fit" ]
                    ]
                    ()
        , test "closing forgets the choice and the stages' sizes: the next opening waits for its stage again" <|
            \_ ->
                open
                    |> after [ Page.ViewerMode Fit Nothing, Page.CloseImage ]
                    |> Expect.all
                        [ .viewerChosen >> Expect.equal Nothing
                        , .viewerStages >> Expect.equal Viewer.noStages
                        , after [ Page.OpenImage 1 ] >> stage >> Query.hasNot [ attr "data-mode" "full" ]
                        , after [ Page.OpenImage 1, Page.ViewerStaged False desk ] >> stage >> Query.has [ attr "data-mode" "full" ]
                        ]
        , test "a stage that changes size (a window resized) decides again; a chosen mode stays" <|
            \_ ->
                Expect.all
                    [ \_ -> open |> after [ Page.ViewerStep 1 Nothing, Page.ViewerStep 1 Nothing ] |> stage |> Query.has [ attr "data-mode" "fit" ]
                    , \_ -> open |> after [ Page.ViewerStep 1 Nothing, Page.ViewerStep 1 Nothing, Page.ViewerStaged False sideways ] |> stage |> Query.has [ attr "data-mode" "full" ]
                    , \_ -> open |> after [ Page.ViewerMode Fit Nothing, Page.ViewerStaged False laptop ] |> stage |> Query.has [ attr "data-mode" "fit" ]
                    ]
                    ()
        ]


suite : Test
suite =
    describe "The image viewer's modes"
        [ rule, oneScreen, edges, looks, keys, views, throughThePage ]
