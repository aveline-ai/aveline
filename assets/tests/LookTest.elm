module LookTest exposing (suite)

{-| A mock grid that asks only for a look (docs/client.md, "A grid that
only shows"): a before and an after, the pages of something built. There
is nothing to choose, so nothing picks: no control, no key, no word. A
note can still be written on a cell and sent; until one is, nothing asks
to be sent. The pick grid beside it is as it was.
-}

import Dict
import Expect
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Set
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Page as Page
import Workspace.Review as Review
import Workspace.Route as Route
import Workspace.Viewer as Viewer


{-| Before and After, on a desktop and on a phone; image ids 11, 12
(Desktop), 13, 14 (Phone).
-}
look : W.Grid
look =
    { variants = [ "Before", "After" ]
    , pages = [ "Desktop", "Phone" ]
    , cells =
        [ { variant = 0, page = 0, imageId = 11 }
        , { variant = 1, page = 0, imageId = 12 }
        , { variant = 0, page = 1, imageId = 13 }
        , { variant = 1, page = 1, imageId = 14 }
        ]
    , ask = W.AsksLook
    }


{-| The same grid, asking for a pick.
-}
pick : W.Grid
pick =
    { look | ask = W.AsksPick }


{-| One thing built, three pages of it.
-}
built : W.Grid
built =
    { variants = [ "Built" ]
    , pages = [ "Arrivals", "Berths", "Booking" ]
    , cells = List.map (\p -> { variant = 0, page = p, imageId = 11 + p }) [ 0, 1, 2 ]
    , ask = W.AsksLook
    }


image : Int -> W.Image
image n =
    { id = n, url = "/i/" ++ String.fromInt n, width = 400, height = 800 }


apply : List Review.Msg -> Review.Draft
apply msgs =
    List.foldl Review.update Review.empty msgs


noted : Review.Draft
noted =
    apply [ Review.Note 14 "The x is hard to hit" ]


type Sent
    = Did Review.Msg
    | Tray Bool
    | Go Int
    | Other


shownOf : W.Grid -> List Viewer.Shown
shownOf g =
    List.map
        (\c -> { image = image c.imageId, who = "Agent", words = "Built", grid = Just { messageId = 40, variants = g.variants, pages = g.pages, cells = g.cells, ask = g.ask, variant = c.variant, page = c.page } })
        g.cells


viewer : W.Grid -> Int -> Bool -> Review.Draft -> Query.Single Sent
viewer g imageId tray draft =
    Viewer.view
        { shown = shownOf g
        , at = Viewer.indexOf imageId (shownOf g) |> Maybe.withDefault 0
        , loaded = Set.empty
        , failed = Set.empty
        , stages = Viewer.noStages
        , chosen = Nothing
        , stagedMsg = \_ _ -> Other
        , setMode = \_ -> Other
        , close = Other
        , step = \_ _ -> Other
        , loadedMsg = \_ -> Other
        , failedMsg = \_ -> Other
        , tab = \_ -> Other
        , move = \_ _ _ -> Other
        , jump = Go
        , mapOpen = False
        , openMap = \_ -> Other
        , review = Just { draft = \_ -> draft, tray = tray, toMsg = \_ -> Did, openTray = Tray, go = Go, noting = False, noted = \_ -> Other, noteLeft = Other, noteDone = Other, noteCancel = Other }
        }
        |> Query.fromHtml


at : W.Grid -> Int -> Int -> Viewer.GridAt
at g v p =
    { messageId = 40, variants = g.variants, pages = g.pages, cells = g.cells, ask = g.ask, variant = v, page = p }


{-| The page with a thread open that holds `g` on message 40, read as Ann.
-}
page : W.Grid -> Page.Model
page g =
    let
        thread =
            { id = 7, title = "here", lastMessageMs = 9000, lastMessageId = 40, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }

        message =
            { id = 40, threadId = 7, kind = "text", author = W.Agent W.deployer, body = "Built", replies = [], card = Nothing, images = List.map (.imageId >> image) g.cells, at = 1000, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Just g, review = Nothing, archive = Nothing, archiveTap = Nothing }

        ( landed, _, _ ) =
            Page.init Config.defaults (Route.Thread 7)
                |> Tuple.first
                |> Page.update (Page.GotThread 0 (Ok { role = "member", me = "u-ann", thread = thread, shortcuts = [], messages = [ message ], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }))
    in
    landed


after : List Page.Msg -> Page.Model -> Page.Model
after msgs model =
    List.foldl (\m acc -> Page.update m acc |> (\( next, _, _ ) -> next)) model msgs


drawn : Page.Model -> Query.Single Page.Msg
drawn model =
    Page.view model |> Query.fromHtml


stashed : String -> Page.Msg
stashed value =
    Page.Incoming (E.object [ ( "type", E.string "stash" ), ( "payload", E.object [ ( "key", E.string "av-review-u-ann-40" ), ( "value", E.string value ), ( "fresh", E.string "abcdefgh-1" ) ] ) ])


press : Bool -> Bool -> String -> Review.Key
press picks shift k =
    Review.key { reviewing = True, tray = False, picks = picks } { key = k, tag = "DIV", id = "", held = False, shift = shift, composing = False, repeat = False }


gridJson : String -> String
gridJson ask =
    """{"id":1,"thread_id":7,"kind":"text","author":{"kind":"agent","agent_id":null,"name":"Agent"},"body":"Built","replies":[],"card":null,"images":[{"id":5,"url":"/i/5","width":10,"height":10}],"at_ms":1000,"client_ref":null,"aside":false,"tags":[],"reactions":[],"refs":[],"handover_ref":null,"links":[],"form":null,"answers_to":null,"grid":{"variants":["A"],"pages":["P"],"cells":[{"variant":0,"page":0,"image_id":5}]"""
        ++ ask
        ++ "}}"


reviewJson : String -> String
reviewJson ask =
    """{"id":50,"thread_id":7,"kind":"text","author":{"kind":"user","id":"u-ann","name":"Ann","role":"member"},"body":"Notes","replies":[],"card":null,"images":[],"at_ms":1000,"client_ref":null,"aside":false,"tags":[],"reactions":[],"refs":[],"handover_ref":null,"links":[],"form":null,"answers_to":null,"grid":null,"review":{"grid_message_id":40,"comment":"Fine.","items":[]"""
        ++ ask
        ++ "}}"


suite : Test
suite =
    describe "A grid that asks only for a look"
        [ describe "the wire"
            [ test "a grid says what it asks; left out (an older server) or anything else, it asks for a pick" <|
                \_ ->
                    [ ( ""","ask":"look\"""", W.AsksLook ), ( ""","ask":"pick\"""", W.AsksPick ), ( "", W.AsksPick ), ( ""","ask":"LOOK\"""", W.AsksPick ), ( ""","ask":null""", W.AsksPick ), ( ""","ask":7""", W.AsksPick ) ]
                        |> List.map (\( ask, _ ) -> D.decodeString W.messageDecoder (gridJson ask) |> Result.map (.grid >> Maybe.map .ask))
                        |> Expect.equal (List.map (\a -> Ok (Just a)) [ W.AsksLook, W.AsksPick, W.AsksPick, W.AsksPick, W.AsksPick, W.AsksPick ])
            , test "and so does a review of one" <|
                \_ ->
                    [ ""","ask":"look\"""", ""","ask":"pick\"""", "" ]
                        |> List.map (\ask -> D.decodeString W.messageDecoder (reviewJson ask) |> Result.map (.review >> Maybe.map .ask))
                        |> Expect.equal (List.map (\a -> Ok (Just a)) [ W.AsksLook, W.AsksPick, W.AsksPick ])
            ]
        , describe "the draft"
            [ test "holds notes alone: a pick is dropped, its note kept, and a cell left with nothing is forgotten" <|
                \_ ->
                    apply [ Review.Pick 11, Review.Pick 12, Review.Note 12 "Tall", Review.Note 14 "Low", Review.Comment "Fine" ]
                        |> Review.unpicked W.AsksLook
                        |> Expect.all
                            [ .marks >> Dict.toList >> Expect.equal [ ( 12, { picked = False, note = "Tall" } ), ( 14, { picked = False, note = "Low" } ) ]
                            , .comment >> Expect.equal "Fine"
                            ]
            , test "a draft of picks alone is no draft" <|
                \_ -> apply [ Review.PickAll [ 11, 13 ] ] |> Review.unpicked W.AsksLook |> Review.isBlank |> Expect.equal True
            , test "a pick grid's draft is as it is" <|
                \_ ->
                    let
                        draft =
                            apply [ Review.Pick 11, Review.Note 12 "Tall" ]
                    in
                    Review.unpicked W.AsksPick draft |> Expect.equal draft
            , test "what is sent says picked false on every item" <|
                \_ ->
                    let
                        draft =
                            apply [ Review.Pick 11, Review.Note 11 "Old", Review.Pick 13, Review.Note 14 "New" ] |> Review.unpicked W.AsksLook
                    in
                    Review.encodeBody (Review.rows look draft) draft
                        |> E.encode 0
                        |> Expect.equal """{"items":[{"image_id":11,"picked":false,"note":"Old"},{"image_id":14,"picked":false,"note":"New"}]}"""
            , test "its words count notes and say nothing of picking" <|
                \_ ->
                    Expect.all
                        [ \_ -> Review.tally look noted |> Expect.equal (Just "1 note")
                        , \_ -> Review.tally look (apply [ Review.Note 11 "a", Review.Note 14 "b", Review.Comment "c" ]) |> Expect.equal (Just "2 notes, a comment")
                        , \_ -> Review.tally look Review.empty |> Expect.equal Nothing
                        ]
                        ()
            , test "a send that was sent before, or went elsewhere, is told in the grid's own words" <|
                \_ ->
                    Expect.all
                        [ \_ -> (Review.resent W.AsksLook noted).error |> Expect.equal (Just "An earlier version of these notes was already sent. Send notes sends these as new notes.")
                        , \_ -> (Review.goneElsewhere W.AsksLook noted).error |> Expect.equal (Just "These notes were sent or discarded in another tab. Send notes sends what is here as new notes.")
                        , \_ -> (Review.resent W.AsksPick noted).error |> Expect.equal (Just "An earlier version of this review was already sent. Send review sends this one as a new review.")
                        , \_ -> (Review.goneElsewhere W.AsksPick noted).error |> Expect.equal (Just "This review was sent or discarded in another tab. Send review sends what is here as a new review.")
                        , \_ -> (Review.resent W.AsksLook noted).marks |> Expect.equal noted.marks
                        ]
                        ()
            ]
        , describe "the keys"
            [ test "P and Shift+P are no keys; the arrows and Escape are the viewer's as ever" <|
                \_ ->
                    Expect.all
                        [ \_ -> List.map (\( shift, k ) -> press False shift k) [ ( False, "p" ), ( False, "P" ), ( True, "P" ), ( True, "p" ) ] |> Expect.equal (List.repeat 4 Review.NoKey)
                        , \_ -> List.map (press False False) [ "ArrowRight", "ArrowDown", "Escape" ] |> Expect.equal [ Review.Move 1 0, Review.Move 0 1, Review.CloseViewer ]
                        , \_ -> List.map (\( shift, k ) -> press True shift k) [ ( False, "p" ), ( True, "P" ) ] |> Expect.equal [ Review.PickWhole, Review.TogglePick ]
                        ]
                        ()
            , test "the viewer's own table hands that on" <|
                \_ ->
                    let
                        on picks =
                            Viewer.key { reviewing = True, tray = False, picks = picks, grid = True, map = False, look = Nothing } { key = "p", tag = "DIV", id = "", held = False, shift = False, composing = False, repeat = False }
                    in
                    ( on False, on True ) |> Expect.equal ( Viewer.NoKey, Viewer.Shared Review.PickWhole )
            , test "the page takes no pick by a key, nor by a message that says one" <|
                \_ ->
                    Expect.all
                        [ \_ -> page look |> after [ Page.OpenImage 11, Page.ViewerKey Review.PickWhole ] |> .reviewDrafts |> Dict.isEmpty |> Expect.equal True
                        , \_ -> page look |> after [ Page.OpenImage 11, Page.ViewerKey Review.TogglePick ] |> .reviewDrafts |> Dict.isEmpty |> Expect.equal True
                        , \_ -> page look |> after [ Page.ReviewMsg 40 (Review.Pick 11) ] |> .reviewDrafts |> Dict.isEmpty |> Expect.equal True
                        , \_ -> page look |> after [ Page.ReviewMsg 40 (Review.PickAll [ 11, 13 ]) ] |> .reviewDrafts |> Dict.isEmpty |> Expect.equal True
                        , \_ -> page pick |> after [ Page.OpenImage 11, Page.ViewerKey Review.PickWhole ] |> .reviewDrafts |> Dict.get 40 |> Maybe.map (.marks >> Dict.keys) |> Expect.equal (Just [ 11, 13 ])
                        ]
                        ()
            ]
        , describe "in the viewer"
            [ test "the dock has the note and nothing to pick" <|
                \_ ->
                    Expect.all
                        [ Query.has [ id Review.noteId ]
                        , Query.hasNot [ id "av-viewer-whole" ]
                        , Query.hasNot [ id "av-viewer-pick" ]
                        , Query.hasNot [ class "av-pick-circle" ]
                        , Query.hasNot [ text "Pick" ]
                        , Query.hasNot [ text "Review" ]
                        , Query.has [ class "is-look" ]
                        ]
                        (viewer look 14 False Review.empty)
            , test "with no note written nothing asks to be sent: the tray's button keeps its room and is no control" <|
                \_ ->
                    viewer look 14 False Review.empty
                        |> Query.find [ id "av-viewer-tray" ]
                        |> Expect.all
                            [ Query.has [ class "is-idle", attribute (Html.Attributes.tabindex -1), attribute (Html.Attributes.attribute "aria-hidden" "true") ]
                            , Event.simulate Event.click >> Event.toResult >> Result.toMaybe >> Expect.equal Nothing
                            ]
            , test "a note written: the button is there, says Notes and how many, and opens the tray" <|
                \_ ->
                    viewer look 14 False noted
                        |> Query.find [ id "av-viewer-tray" ]
                        |> Expect.all
                            [ Query.hasNot [ class "is-idle" ]
                            , Query.has [ text "Notes", text "1", attribute (Html.Attributes.attribute "aria-label" "Your notes: 1 note") ]
                            , Event.simulate Event.click >> Event.expect (Tray True)
                            ]
            , test "a comment alone (its note removed since) keeps the way back to it" <|
                \_ ->
                    let
                        left =
                            apply [ Review.Note 14 "Low", Review.Comment "Good to go", Review.Clear (Review.Page 14) ]
                    in
                    Expect.all
                        [ \_ -> Review.idleOn look left |> Expect.equal False
                        , \_ -> Review.idleOn look Review.empty |> Expect.equal True
                        , \_ -> Review.idleOn look (apply [ Review.Comment "   " ]) |> Expect.equal True
                        , \_ -> Review.idleOn pick Review.empty |> Expect.equal False
                        , \_ -> viewer look 14 False left |> Query.find [ id "av-viewer-tray" ] |> Query.hasNot [ class "is-idle" ]
                        , \_ -> viewer look 14 False left |> Query.find [ id "av-viewer-tray" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Your notes: a comment") ]
                        , \_ -> viewer look 14 False left |> Query.find [ id "av-viewer-tray" ] |> Event.simulate Event.click |> Event.expect (Tray True)
                        , \_ -> Review.dockIds (at look 1 1) left |> Expect.equal [ Review.noteId, "av-viewer-tray" ]
                        , \_ -> drawn (page look |> after [ Page.ReviewMsg 40 (Review.Note 14 "Low"), Page.ReviewMsg 40 (Review.Comment "Good to go"), Page.ReviewMsg 40 (Review.Clear (Review.Page 14)) ]) |> Query.find [ id "av-review-line-40" ] |> Query.has [ text "a comment, not sent yet" ]
                        ]
                        ()
            , test "Tab walks the note, and the tray's button only once it is there" <|
                \_ ->
                    Expect.all
                        [ \_ -> Review.dockIds (at look 1 1) Review.empty |> Expect.equal [ Review.noteId ]
                        , \_ -> Review.dockIds (at look 1 1) noted |> Expect.equal [ Review.noteId, "av-viewer-tray" ]
                        , \_ -> Review.dockIds (at pick 1 1) Review.empty |> Expect.equal [ "av-viewer-whole", "av-viewer-pick", Review.noteId, "av-viewer-tray" ]
                        ]
                        ()
            , test "the note is written as on any grid" <|
                \_ ->
                    viewer look 14 False Review.empty
                        |> Query.find [ id Review.noteId ]
                        |> Event.simulate (Event.input "Low")
                        |> Event.expect (Did (Review.Note 14 "Low"))
            , test "the tray is Your notes, lists them, and sends with Send notes: never review, never pick" <|
                \_ ->
                    viewer look 14 True noted
                        |> Query.find [ id Review.trayId ]
                        |> Expect.all
                            [ Query.has [ text "Your notes", text "1 note", text "After · Phone", text "The x is hard to hit", text "Send notes" ]
                            , Query.has [ attribute (Html.Attributes.attribute "aria-label" "Your notes") ]
                            , Query.hasNot [ text "Send review" ]
                            , Query.hasNot [ text "Your review" ]
                            , Query.hasNot [ text "Picked" ]
                            , Query.find [ id "av-tray-send" ] >> Event.simulate Event.click >> Event.expect (Did Review.Send)
                            , Query.find [ id "av-tray-clear-14" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Remove After · Phone from your notes") ]
                            ]
            , test "the mini-map marks a note and never a pick, whatever the draft was handed" <|
                \_ ->
                    viewer look 14 False (apply [ Review.Note 14 "Low", Review.Note 11 "Old" ])
                        |> Query.find [ id "av-viewer-map" ]
                        |> Expect.all
                            [ Query.findAll [ class "has-note" ] >> Query.count (Expect.equal 2)
                            , Query.findAll [ class "is-picked" ] >> Query.count (Expect.equal 0)
                            , Query.findAll [ class "is-whole" ] >> Query.count (Expect.equal 0)
                            ]
            , test "the pick grid beside it has its picks, its Review button and Send review" <|
                \_ ->
                    Expect.all
                        [ \_ -> viewer pick 14 False Review.empty |> Query.has [ id "av-viewer-whole", id "av-viewer-pick" ]
                        , \_ -> viewer pick 14 False Review.empty |> Query.hasNot [ class "is-look" ]
                        , \_ -> viewer pick 14 False Review.empty |> Query.find [ id "av-viewer-tray" ] |> Query.has [ text "Review", attribute (Html.Attributes.attribute "aria-label" "Your review: nothing marked yet") ]
                        , \_ -> viewer pick 14 False Review.empty |> Query.find [ id "av-viewer-tray" ] |> Query.hasNot [ class "is-idle" ]
                        , \_ -> viewer pick 14 True noted |> Query.find [ id Review.trayId ] |> Query.has [ text "Your review", text "Send review" ]
                        ]
                        ()
            ]
        , describe "in the thread"
            [ test "the card has no pick over a variant's name, and its foot says only what is true" <|
                \_ ->
                    drawn (page look)
                        |> Expect.all
                            [ Query.findAll [ class "av-grid-pick" ] >> Query.count (Expect.equal 0)
                            , Query.findAll [ class "av-grid-name" ] >> Query.count (Expect.equal 2)
                            , Query.find [ id "av-review-line-40" ] >> Query.has [ text "Open one to look closer or leave a note" ]
                            , Query.find [ class "av-msg-list" ] >> Query.hasNot [ text "Pick one here, or open a mock to leave a note" ]
                            , Query.find [ class "av-grid" ] >> Query.has [ class "is-look" ]
                            ]
            , test "the foot opens the viewer; notes written and not sent say so, and open the tray" <|
                \_ ->
                    Expect.all
                        [ \_ -> Review.line { open = Tray False, resume = Tray True } W.AsksLook 40 Nothing |> Query.fromHtml |> Event.simulate Event.click |> Event.expect (Tray False)
                        , \_ -> Review.line { open = Tray False, resume = Tray True } W.AsksLook 40 Nothing |> Query.fromHtml |> Query.hasNot [ class "is-draft" ]
                        , \_ -> Review.line { open = Tray False, resume = Tray True } W.AsksLook 40 (Just "2 notes") |> Query.fromHtml |> Query.has [ class "is-draft", text "2 notes, not sent yet" ]
                        , \_ -> Review.line { open = Tray False, resume = Tray True } W.AsksLook 40 (Just "2 notes") |> Query.fromHtml |> Event.simulate Event.click |> Event.expect (Tray True)
                        , \_ -> drawn (page look |> after [ Page.ReviewMsg 40 (Review.Note 14 "Low") ]) |> Query.find [ id "av-review-line-40" ] |> Query.has [ text "1 note, not sent yet" ]
                        ]
                        ()
            , test "one variant: no header over the single column; the pages name the rows" <|
                \_ ->
                    drawn (page built)
                        |> Query.find [ class "av-grid" ]
                        |> Expect.all
                            [ Query.findAll [ tag "thead" ] >> Query.count (Expect.equal 0)
                            , Query.hasNot [ text "Built" ]
                            , Query.findAll [ class "av-grid-page" ] >> Query.count (Expect.equal 3)
                            , Query.findAll [ class "av-grid-thumb" ] >> Query.count (Expect.equal 3)
                            ]
            , test "a pick grid of one variant keeps its header: the pick is under the name" <|
                \_ ->
                    drawn (page { built | ask = W.AsksPick })
                        |> Query.find [ class "av-grid" ]
                        |> Expect.all
                            [ Query.findAll [ tag "thead" ] >> Query.count (Expect.equal 1)
                            , Query.has [ text "Built", class "av-grid-pick" ]
                            ]
            , test "the pick grid beside it is as it was" <|
                \_ ->
                    drawn (page pick)
                        |> Expect.all
                            [ Query.findAll [ class "av-grid-pick" ] >> Query.count (Expect.equal 2)
                            , Query.find [ id "av-review-line-40" ] >> Query.has [ text "Pick one here, or open a mock to leave a note" ]
                            ]
            , test "sent notes read Notes on the pictures, with no Picked chip" <|
                \_ ->
                    let
                        said ask =
                            Review.message { open = \_ _ -> Nothing, itemId = identity }
                                (Just look)
                                { gridMessageId = Just 40, comment = Nothing, items = [ { variant = 1, page = 1, variantName = "After", pageName = "Phone", image = Just (image 14), picked = False, note = Just "Low" } ], ask = ask }
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> said W.AsksLook |> Query.has [ text "Notes on the pictures", text "After · Phone", text "Low" ]
                        , \_ -> said W.AsksLook |> Query.hasNot [ text "Review of the mocks" ]
                        , \_ -> said W.AsksLook |> Query.hasNot [ text "Picked" ]
                        , \_ -> said W.AsksPick |> Query.has [ text "Review of the mocks" ]
                        ]
                        ()
            ]
        , describe "this browser's copy"
            [ test "a kept draft that holds picks (an old copy, another program's) comes back as notes alone" <|
                \_ ->
                    let
                        kept =
                            Review.encodeDraft (apply [ Review.Pick 11, Review.Pick 13, Review.Note 14 "Low" ])

                        model =
                            page look |> after [ stashed kept ]
                    in
                    Expect.all
                        [ \_ -> drawn model |> Query.find [ id "av-review-line-40" ] |> Query.has [ text "1 note, not sent yet" ]
                        , \_ -> model.reviewDrafts |> Dict.get 40 |> Maybe.map (.marks >> Dict.toList) |> Expect.equal (Just [ ( 14, { picked = False, note = "Low" } ) ])
                        , \_ -> drawn model |> Query.findAll [ class "is-picked" ] |> Query.count (Expect.equal 0)
                        , \_ -> drawn (model |> after [ Page.OpenImage 11 ]) |> Query.find [ id "av-viewer-map" ] |> Query.findAll [ class "is-picked" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "one of picks alone asks for nothing: the foot is the way in, and Send sends nothing" <|
                \_ ->
                    let
                        model =
                            page look |> after [ stashed (Review.encodeDraft (apply [ Review.PickAll [ 11, 13 ] ])) ]
                    in
                    Expect.all
                        [ \_ -> drawn model |> Query.find [ id "av-review-line-40" ] |> Query.has [ text "Open one to look closer or leave a note" ]
                        , \_ -> model.reviewDrafts |> Dict.member 40 |> Expect.equal False
                        , \_ -> (page pick |> after [ stashed (Review.encodeDraft (apply [ Review.PickAll [ 11, 13 ] ])) ]).reviewDrafts |> Dict.get 40 |> Maybe.map (.marks >> Dict.keys) |> Expect.equal (Just [ 11, 13 ])
                        , \_ -> model |> after [ Page.ReviewMsg 40 Review.Send ] |> .reviewDrafts |> Dict.get 40 |> Maybe.map .sending |> Expect.notEqual (Just True)
                        ]
                        ()
            ]
        ]
