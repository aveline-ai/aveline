module ReviewTest exposing (suite)

{-| A review of a mock grid (docs/client.md, "A review of a grid"): the
draft and its changes, what this browser keeps of it (and what it makes
of an old or broken copy), what is sent, the keys, the viewer's dock, the
mini-map's marks and the tray, the grid's line in the thread, and a sent
review as everyone reads it (its image gone included).
-}

import Dict
import Expect
import Html
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Set
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, classes, containing, id, tag, text)
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Http as Http
import Workspace.Page as Page
import Workspace.Review as Review
import Workspace.Route as Route
import Workspace.Viewer as Viewer



-- Two variants by two pages, every cell; image ids 11, 12 (Home), 13, 14 (Settings).


grid : W.Grid
grid =
    { variants = [ "Calm", "Bold" ]
    , pages = [ "Home", "Settings" ]
    , cells =
        [ { variant = 0, page = 0, imageId = 11 }
        , { variant = 1, page = 0, imageId = 12 }
        , { variant = 0, page = 1, imageId = 13 }
        , { variant = 1, page = 1, imageId = 14 }
        ]
    , ask = W.AsksPick
    }


{-| A grid with holes: Wide on every page; Once on the second alone; Gap
on the first and the last; Never on none. Ids 100 + variant \* 10 + page.
-}
holed : W.Grid
holed =
    { variants = [ "Wide", "Once", "Gap", "Never" ]
    , pages = [ "One", "Two", "Three" ]
    , cells = List.map (\( v, p ) -> { variant = v, page = p, imageId = 100 + v * 10 + p }) [ ( 2, 2 ), ( 0, 2 ), ( 0, 0 ), ( 1, 1 ), ( 0, 1 ), ( 2, 0 ) ]
    , ask = W.AsksPick
    }


{-| One page: each variant's pick is its page's.
-}
onePage : W.Grid
onePage =
    { grid | pages = [ "Home" ], cells = List.take 2 grid.cells }


image : Int -> W.Image
image n =
    { id = n, url = "/i/" ++ String.fromInt n, width = 400, height = 800 }


apply : List Review.Msg -> Review.Draft
apply msgs =
    List.foldl Review.update Review.empty msgs


{-| Calm · Home picked and noted, Bold · Home noted, Bold · Settings picked.
-}
some : Review.Draft
some =
    apply [ Review.Pick 11, Review.Note 11 "Love the header", Review.Note 12 "Too loud", Review.Pick 14 ]


marks : Review.Draft -> List Review.Row
marks =
    Review.rows grid


shown : List Viewer.Shown
shown =
    shownOf grid


shownOf : W.Grid -> List Viewer.Shown
shownOf g =
    List.map
        (\c -> { image = image c.imageId, who = "Agent", words = "Mocks", grid = Just { messageId = 40, variants = g.variants, pages = g.pages, cells = g.cells, ask = g.ask, variant = c.variant, page = c.page } })
        g.cells


type Sent
    = Did Review.Msg
    | Tray Bool
    | Go Int
    | Noted Bool
    | NoteLeft
    | NoteDone
    | NoteCancel
    | Other


viewer : Int -> Bool -> Review.Draft -> Query.Single Sent
viewer =
    viewerOf grid


viewerOf : W.Grid -> Int -> Bool -> Review.Draft -> Query.Single Sent
viewerOf =
    viewerWith False


{-| The viewer with the cell's note being written, or not.
-}
viewerWith : Bool -> W.Grid -> Int -> Bool -> Review.Draft -> Query.Single Sent
viewerWith noting g imageId tray draft =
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
        , review = Just { draft = \_ -> draft, tray = tray, toMsg = \_ -> Did, openTray = Tray, go = Go, noting = noting, noted = Noted, noteLeft = NoteLeft, noteDone = NoteDone, noteCancel = NoteCancel }
        }
        |> Query.fromHtml


review : W.Review
review =
    { gridMessageId = Just 40
    , comment = Just "Calm, **overall**."
    , items =
        [ { variant = 0, page = 0, variantName = "Calm", pageName = "Home", image = Just (image 11), picked = True, note = Just "Love the <b>header</b>" }
        , { variant = 1, page = 0, variantName = "Bold", pageName = "Home", image = Just (image 99), picked = False, note = Just "Too loud" }
        , { variant = 1, page = 1, variantName = "Bold", pageName = "Settings", image = Nothing, picked = True, note = Nothing }
        ]
    , ask = W.AsksPick
    }


sent : Query.Single Sent
sent =
    sentOn (Just grid) review


sentOn : Maybe W.Grid -> W.Review -> Query.Single Sent
sentOn on said =
    Review.message
        { open =
            \_ imageId ->
                if imageId == 11 then
                    Just (Go imageId)

                else
                    Nothing
        , itemId = \row -> "item-" ++ row
        }
        on
        said
        |> Query.fromHtml


key : Bool -> Bool -> String -> String -> Review.Key
key reviewing tray pressed onTag =
    Review.key { reviewing = reviewing, tray = tray, picks = True } { key = pressed, tag = onTag, id = "", held = False, shift = False, composing = False, repeat = False }


message : Int -> W.Message
message n =
    { id = n, threadId = 7, kind = "text", author = W.Agent W.deployer, body = "Mocks", replies = [], card = Nothing, images = List.map (.imageId >> image) grid.cells, at = 1000, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Just grid, review = Nothing, archive = Nothing, archiveTap = Nothing }


{-| The page with a thread open that holds the grid on message 40, read
as `me`.
-}
page : String -> Page.Model
page me =
    let
        thread =
            { id = 7, title = "here", lastMessageMs = 9000, lastMessageId = 40, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }

        ( landed, _, _ ) =
            Page.init Config.defaults (Route.Thread 7)
                |> Tuple.first
                |> Page.update (Page.GotThread 0 (Ok { role = "member", me = me, thread = thread, shortcuts = [], messages = [ message 40 ], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }))
    in
    landed


after : List Page.Msg -> Page.Model -> Page.Model
after msgs model =
    List.foldl (\m acc -> Page.update m acc |> (\( next, _, _ ) -> next)) model msgs


stashed : Int -> String -> Page.Msg
stashed gridId value =
    Page.Incoming (E.object [ ( "type", E.string "stash" ), ( "payload", E.object [ ( "key", E.string ("av-review-u-ann-" ++ String.fromInt gridId) ), ( "value", E.string value ) ] ) ])


cell : W.Grid -> Int -> Int -> Viewer.GridAt
cell g v p =
    { messageId = 40, variants = g.variants, pages = g.pages, cells = g.cells, ask = g.ask, variant = v, page = p }


{-| This browser's answer about a grid's kept draft: the draft and an id
for the next one (`workspace.js`).
-}
stashedWith : Int -> String -> String -> Page.Msg
stashedWith gridId value freshId =
    Page.Incoming (E.object [ ( "type", E.string "stash" ), ( "payload", E.object [ ( "key", E.string ("av-review-u-ann-" ++ String.fromInt gridId) ), ( "value", E.string value ), ( "fresh", E.string freshId ) ] ) ])


{-| Its answer where nothing is kept.
-}
fresh : Int -> String -> Page.Msg
fresh gridId freshId =
    Page.Incoming (E.object [ ( "type", E.string "stash" ), ( "payload", E.object [ ( "key", E.string ("av-review-u-ann-" ++ String.fromInt gridId) ), ( "value", E.null ), ( "fresh", E.string freshId ) ] ) ])


suite : Test
suite =
    describe "A review of a mock grid"
        [ describe "the draft"
            [ test "a pick toggles, a note is kept beside it, and each cell keeps its own" <|
                \_ ->
                    Expect.all
                        [ \d -> Review.markOf 11 d |> Expect.equal { picked = True, note = "Love the header" }
                        , \d -> Review.markOf 12 d |> Expect.equal { picked = False, note = "Too loud" }
                        , \d -> Review.markOf 13 d |> Expect.equal { picked = False, note = "" }
                        , \d -> Review.markOf 14 d |> Expect.equal { picked = True, note = "" }
                        , \d -> Review.update (Review.Pick 11) d |> Review.markOf 11 |> Expect.equal { picked = False, note = "Love the header" }
                        ]
                        some
            , test "a cell with nothing left on it is forgotten; a blank draft is no draft" <|
                \_ ->
                    Expect.all
                        [ \_ -> apply [ Review.Pick 11, Review.Pick 11 ] |> Expect.equal Review.empty
                        , \_ -> apply [ Review.Note 11 "x", Review.Note 11 "" ] |> Expect.equal Review.empty
                        , \_ -> Review.isBlank Review.empty |> Expect.equal True
                        , \_ -> Review.isBlank (apply [ Review.Note 11 "   " ]) |> Expect.equal True
                        , \_ -> Review.isBlank (apply [ Review.Comment " \n " ]) |> Expect.equal True
                        , \_ -> Review.isBlank (apply [ Review.Comment "ok" ]) |> Expect.equal False
                        , \_ -> Review.isBlank some |> Expect.equal False
                        ]
                        ()
            , test "a whole variant: one press picks every page of it, from none or from some; the next clears the picks; the notes stay" <|
                \_ ->
                    let
                        calm =
                            Review.pickAll grid 0

                        picks d =
                            marks d |> List.filter .picked |> List.map .imageId

                        noted =
                            apply [ Review.Note 13 "Keep", Review.Pick 14 ]
                    in
                    Expect.all
                        [ \_ -> calm |> Expect.equal (Review.PickAll [ 11, 13 ])
                        , \_ -> apply [ calm ] |> picks |> Expect.equal [ 11, 13 ]
                        , \_ -> apply [ calm, calm ] |> Expect.equal Review.empty

                        -- Some of it picked: the rest joins; nothing is lost on the way.
                        , \_ -> apply [ Review.Pick 13, calm ] |> picks |> Expect.equal [ 11, 13 ]
                        , \_ -> apply [ calm, Review.Pick 11, calm ] |> picks |> Expect.equal [ 11, 13 ]

                        -- Another variant's pick, and a note on a page, stay through both presses.
                        , \_ -> Review.update calm noted |> picks |> Expect.equal [ 11, 13, 14 ]
                        , \_ -> Review.update calm noted |> Review.markOf 13 |> Expect.equal { picked = True, note = "Keep" }
                        , \_ -> noted |> Review.update calm |> Review.update calm |> Expect.equal noted
                        ]
                        ()
            , test "how much of a variant is picked: none, some, all; a missing cell is no page of it" <|
                \_ ->
                    [ ( [], 0, Review.NoneOf )
                    , ( [ Review.Note 100 "x" ], 0, Review.NoneOf )
                    , ( [ Review.Pick 100 ], 0, Review.SomeOf 1 )
                    , ( [ Review.Pick 100, Review.Pick 102 ], 0, Review.SomeOf 2 )
                    , ( [ Review.Pick 100, Review.Pick 101, Review.Pick 102 ], 0, Review.AllOf )
                    , ( [ Review.Pick 111 ], 1, Review.AllOf )
                    , ( [ Review.Pick 120, Review.Pick 122 ], 2, Review.AllOf )
                    , ( [ Review.pickAll holed 0 ], 2, Review.NoneOf )
                    , ( [], 3, Review.NoneOf )
                    ]
                        |> List.map (\( msgs, variant, is ) -> \_ -> Review.wholeOf holed (apply msgs) variant |> Expect.equal is)
                        |> (\all -> Expect.all all ())
            , test "the tray's rows: a whole variant is one, first; a noted page of it its own, saying no pick; other pages theirs" <|
                \_ ->
                    let
                        said draft =
                            Review.trayRows holed draft |> List.map (\row -> ( row.name, row.picked, row.note ))

                        mixed =
                            apply [ Review.Note 101 "Love this", Review.pickAll holed 2, Review.Pick 111, Review.pickAll holed 0, Review.Note 122 "Hm" ]
                    in
                    Expect.all
                        [ \_ -> said Review.empty |> Expect.equal []
                        , \_ -> said (apply [ Review.pickAll holed 0 ]) |> Expect.equal [ ( "Wide, all 3 pages", True, "" ) ]
                        , \_ -> said (apply [ Review.Pick 100, Review.Pick 101 ]) |> Expect.equal [ ( "Wide · One", True, "" ), ( "Wide · Two", True, "" ) ]

                        -- A variant of one page is that page.
                        , \_ -> said (apply [ Review.pickAll holed 1 ]) |> Expect.equal [ ( "Once · Two", True, "" ) ]
                        , \_ ->
                            said mixed
                                |> Expect.equal
                                    [ ( "Wide, all 3 pages", True, "" )
                                    , ( "Gap, all 2 pages", True, "" )
                                    , ( "Wide · Two", False, "Love this" )
                                    , ( "Once · Two", True, "" )
                                    , ( "Gap · Three", False, "Hm" )
                                    ]
                        , \_ -> Review.trayRows holed mixed |> List.map .imageId |> Expect.equal [ 100, 120, 101, 111, 122 ]

                        -- Its cross: the picks, the page's note, the page; each takes its own row away and no other.
                        , \_ ->
                            Review.trayRows holed mixed
                                |> List.map (\row -> Review.update (Review.Clear row.clears) mixed |> said |> List.length)
                                |> Expect.equal [ 4, 4, 4, 4, 4 ]
                        , \_ -> Review.update (Review.Clear (Review.Picks [ 100, 101, 102 ])) mixed |> Review.markOf 101 |> Expect.equal { picked = False, note = "Love this" }
                        , \_ -> Review.update (Review.Clear (Review.NoteOf 101)) mixed |> Review.markOf 101 |> Expect.equal { picked = True, note = "" }
                        ]
                        ()
            , test "what is sent is every page of a whole variant, as it was before one could be picked at once" <|
                \_ ->
                    let
                        draft =
                            apply [ Review.pickAll grid 0 ]
                    in
                    Review.encodeBody (marks draft) draft
                        |> E.encode 0
                        |> Expect.equal """{"items":[{"image_id":11,"picked":true},{"image_id":13,"picked":true}]}"""
            , test "a draft kept before this (its every page picked one by one) opens as it was, and reads as whole" <|
                \_ ->
                    Review.decodeDraft """{"v":1,"marks":[{"image":11,"picked":true,"note":""},{"image":12,"picked":false,"note":"Too loud"},{"image":13,"picked":true,"note":""}],"comment":"","id":"kept-kept-kept"}"""
                        |> Maybe.map (\d -> ( marks d |> List.map .imageId, Review.wholeOf grid d 0, d.id ))
                        |> Expect.equal (Just ( [ 11, 12, 13 ], Review.AllOf, "kept-kept-kept" ))
            , test "clear takes one cell out; discard takes everything" <|
                \_ ->
                    Expect.all
                        [ \_ -> Review.update (Review.Clear (Review.Page 11)) some |> marks |> List.map .imageId |> Expect.equal [ 12, 14 ]
                        , \_ -> Review.update Review.Discard (Review.update (Review.Comment "x") some) |> Expect.equal Review.empty
                        , \_ -> Review.update Review.Send some |> Expect.equal some
                        ]
                        ()
            , test "a note is one line of 500 characters at most, a comment 2,000" <|
                \_ ->
                    Expect.all
                        [ \_ -> apply [ Review.Note 11 "a\nb\tc" ] |> Review.markOf 11 |> .note |> Expect.equal "a b c"
                        , \_ -> apply [ Review.Note 11 (String.repeat 600 "n") ] |> Review.markOf 11 |> .note |> String.length |> Expect.equal 500
                        , \_ -> apply [ Review.Comment (String.repeat 2100 "c") ] |> .comment |> String.length |> Expect.equal 2000
                        , \_ -> apply [ Review.Comment "one\ntwo" ] |> .comment |> Expect.equal "one\ntwo"
                        ]
                        ()
            , test "a change clears the last error" <|
                \_ ->
                    { some | error = Just "No." } |> Review.update (Review.Pick 13) |> .error |> Expect.equal Nothing
            , test "the rows are the grid's marked cells in reading order, each with its names; a mark on no cell of the grid is left out" <|
                \_ ->
                    Review.update (Review.Pick 999) some
                        |> marks
                        |> Expect.equal
                            [ { imageId = 11, variantName = "Calm", pageName = "Home", picked = True, note = "Love the header" }
                            , { imageId = 12, variantName = "Bold", pageName = "Home", picked = False, note = "Too loud" }
                            , { imageId = 14, variantName = "Bold", pageName = "Settings", picked = True, note = "" }
                            ]
            , test "how far along it is, in words" <|
                \_ ->
                    let
                        said draft =
                            Review.tally grid draft
                    in
                    Expect.all
                        [ \_ -> said Review.empty |> Expect.equal Nothing
                        , \_ -> said some |> Expect.equal (Just "2 pages picked, 2 notes")
                        , \_ -> said (apply [ Review.Pick 11, Review.Pick 12, Review.Note 13 "x" ]) |> Expect.equal (Just "2 pages picked, 1 note")
                        , \_ -> said (apply [ Review.Comment "All fine" ]) |> Expect.equal (Just "a comment")
                        , \_ -> said (apply [ Review.Pick 11, Review.Comment "ok" ]) |> Expect.equal (Just "1 page picked, a comment")
                        , \_ -> said (apply [ Review.pickAll grid 0 ]) |> Expect.equal (Just "1 variant picked")
                        , \_ -> said (apply [ Review.pickAll grid 0, Review.Pick 12, Review.Note 11 "x", Review.Note 14 "y" ]) |> Expect.equal (Just "1 variant and 1 page picked, 2 notes")
                        , \_ -> said (apply [ Review.pickAll grid 0, Review.pickAll grid 1 ]) |> Expect.equal (Just "2 variants picked")
                        , \_ -> Review.tally onePage (apply [ Review.Pick 11 ]) |> Expect.equal (Just "1 variant picked")
                        ]
                        ()
            ]
        , describe "send"
            [ test "is offered once a cell is marked or the comment has a word, and not while sending" <|
                \_ ->
                    let
                        can draft =
                            Review.canSend (marks draft) draft
                    in
                    Expect.all
                        [ \_ -> can Review.empty |> Expect.equal False
                        , \_ -> can (apply [ Review.Comment "  " ]) |> Expect.equal False
                        , \_ -> can (apply [ Review.Note 11 "  " ]) |> Expect.equal False
                        , \_ -> can (apply [ Review.Pick 999 ]) |> Expect.equal False
                        , \_ -> can (apply [ Review.Pick 11 ]) |> Expect.equal True
                        , \_ -> can (apply [ Review.Comment "ok" ]) |> Expect.equal True
                        , \_ -> can { some | sending = True } |> Expect.equal False
                        ]
                        ()
            , test "what is sent: each cell by its image, a note only where there is one, the comment trimmed" <|
                \_ ->
                    let
                        draft =
                            Review.update (Review.Comment "  Calm.  ") some
                    in
                    Review.encodeBody (marks draft) draft
                        |> E.encode 0
                        |> Expect.equal """{"items":[{"image_id":11,"picked":true,"note":"Love the header"},{"image_id":12,"picked":false,"note":"Too loud"},{"image_id":14,"picked":true}],"comment":"Calm."}"""
            , test "the draft's id goes with it, when it has one" <|
                \_ ->
                    let
                        draft =
                            apply [ Review.Comment "Neither." ] |> Review.withId "0123456789abcdef0123456789abcdef"
                    in
                    Review.encodeBody (marks draft) draft
                        |> E.encode 0
                        |> Expect.equal """{"items":[],"comment":"Neither.","draft_id":"0123456789abcdef0123456789abcdef"}"""
            , test "a draft takes an id once, and only one the server would take" <|
                \_ ->
                    Expect.all
                        [ \_ -> (Review.withId "abcdefgh" some).id |> Expect.equal "abcdefgh"
                        , \_ -> (some |> Review.withId "abcdefgh" |> Review.withId "another-one").id |> Expect.equal "abcdefgh"
                        , \_ ->
                            [ "", "short12", String.repeat 65 "a", "has space 1", "accent-é-12", "new\nline-123", "semi;colon-1" ]
                                |> List.map (\word -> (Review.withId word some).id)
                                |> Expect.equal (List.repeat 7 "")
                        , \_ -> List.map Review.validId [ "abcdefgh", "A1_b2-C3", String.repeat 64 "z" ] |> Expect.equal [ True, True, True ]
                        , \_ -> (Review.update Review.Discard (Review.withId "abcdefgh" some)).id |> Expect.equal ""
                        ]
                        ()
            , test "a note and a comment are cut by whole characters: never half of one outside the basic plane" <|
                \_ ->
                    let
                        -- One code point, two UTF-16 units: `String.left`
                        -- would leave a lone surrogate.
                        thumb =
                            "👍"

                        note words =
                            (Review.markOf 11 (apply [ Review.Note 11 words ])).note

                        comment words =
                            (apply [ Review.Comment words ]).comment
                    in
                    Expect.all
                        [ \_ -> String.length thumb |> Expect.equal 2
                        , \_ -> note (String.repeat 499 "n" ++ thumb ++ thumb) |> Expect.equal (String.repeat 499 "n" ++ thumb)
                        , \_ -> note (String.repeat 500 thumb) |> Expect.equal (String.repeat 500 thumb)
                        , \_ -> note (String.repeat 501 thumb) |> Expect.equal (String.repeat 500 thumb)
                        , \_ -> note (String.repeat 600 "n") |> Expect.equal (String.repeat 500 "n")
                        , \_ -> comment (String.repeat 1999 "c" ++ thumb ++ thumb) |> Expect.equal (String.repeat 1999 "c" ++ thumb)
                        , \_ -> comment (String.repeat 2001 thumb) |> Expect.equal (String.repeat 2000 thumb)
                        , \_ -> Review.cut 3 ("a" ++ thumb ++ "b" ++ thumb) |> Expect.equal ("a" ++ thumb ++ "b")
                        , \_ -> Review.cut 0 thumb |> Expect.equal ""

                        -- And a kept draft read back is cut the same way.
                        , \_ ->
                            Review.decodeDraft (E.encode 0 (E.object [ ( "v", E.int 1 ), ( "marks", E.list identity [] ), ( "comment", E.string (String.repeat 1999 "c" ++ thumb ++ thumb) ) ]))
                                |> Maybe.map .comment
                                |> Expect.equal (Just (String.repeat 1999 "c" ++ thumb))
                        ]
                        ()
            , test "a comment alone sends no items" <|
                \_ ->
                    let
                        draft =
                            apply [ Review.Comment "Neither." ]
                    in
                    Review.encodeBody (marks draft) draft |> E.encode 0 |> Expect.equal """{"items":[],"comment":"Neither."}"""
            ]
        , describe "this browser's copy"
            [ test "a draft comes back as it was written (but never as being sent, never with an error)" <|
                \_ ->
                    let
                        draft =
                            Review.update (Review.Comment "Calm, overall.") some
                    in
                    Review.decodeDraft (Review.encodeDraft { draft | sending = True, error = Just "No." }) |> Expect.equal (Just draft)
            , test "its id is kept with it; one that is no id (an older copy's none, another program's) is none" <|
                \_ ->
                    Expect.all
                        [ \_ -> Review.decodeDraft (Review.encodeDraft (Review.withId "abcdefgh-1" some)) |> Expect.equal (Just (Review.withId "abcdefgh-1" some))
                        , \_ -> Review.decodeDraft """{"v":1,"marks":[],"comment":"x"}""" |> Maybe.map .id |> Expect.equal (Just "")
                        , \_ -> Review.decodeDraft """{"v":1,"marks":[],"comment":"x","id":"no"}""" |> Maybe.map .id |> Expect.equal (Just "")
                        , \_ -> Review.decodeDraft """{"v":1,"marks":[],"comment":"x","id":"<script>alert(1)</script>"}""" |> Maybe.map .id |> Expect.equal (Just "")
                        ]
                        ()
            , test "it is kept per account and per grid message" <|
                \_ ->
                    Expect.all
                        [ \_ -> Review.stashKey "u-ann" 40 |> Expect.equal "av-review-u-ann-40"
                        , \_ -> Review.stashGrid "u-ann" "av-review-u-ann-40" |> Expect.equal (Just 40)
                        , \_ -> Review.stashGrid "u-bo" "av-review-u-ann-40" |> Expect.equal Nothing
                        , \_ -> Review.stashGrid "u-ann" "av-form-u-ann-40" |> Expect.equal Nothing
                        , \_ -> Review.stashGrid "u-ann" "av-review-u-ann-x" |> Expect.equal Nothing
                        , \_ -> Review.stashGrid "" "av-review--40" |> Expect.equal Nothing
                        ]
                        ()
            , test "an old shape, another program's value, a string cut short: no draft, never a crash" <|
                \_ ->
                    [ ""
                    , "null"
                    , "nope"
                    , "[]"
                    , "{}"
                    , """{"step":0,"picks":[]}"""
                    , """{"v":2,"marks":[],"comment":""}"""
                    , """{"v":"1","marks":[],"comment":""}"""
                    , """{"v":1,"marks":{"11":true},"comment":""}"""
                    , """{"v":1,"marks":[{"image":11,"picked":true,"note":"cut sh"""
                    , """{"v":1,"comment":"no marks"}"""
                    ]
                        |> List.map Review.decodeDraft
                        |> List.filter ((/=) Nothing)
                        |> Expect.equal []
            , test "a mark that is not one is left out and the rest kept; a missing comment is none" <|
                \_ ->
                    Review.decodeDraft """{"v":1,"marks":[{"image":11,"picked":true,"note":"ok"},{"image":"12"},7,{"image":13,"picked":false,"note":""},{"image":-4,"picked":true,"note":""},{"image":14,"picked":true,"note":"x","more":1}]}"""
                        |> Maybe.map (\d -> ( Dict.toList d.marks, d.comment ))
                        |> Expect.equal (Just ( [ ( 11, { picked = True, note = "ok" } ), ( 14, { picked = True, note = "x" } ) ], "" ))
            , test "what is read is held to the bounds of what is written: 24 cells, 500 and 2,000 characters, one line" <|
                \_ ->
                    let
                        big =
                            E.encode 0
                                (E.object
                                    [ ( "v", E.int 1 )
                                    , ( "marks", E.list (\n -> E.object [ ( "image", E.int n ), ( "picked", E.bool True ), ( "note", E.string (String.repeat 600 "n" ++ "\n") ) ]) (List.range 1 40) )
                                    , ( "comment", E.string (String.repeat 3000 "c") )
                                    ]
                                )
                    in
                    Review.decodeDraft big
                        |> Maybe.map (\d -> ( Dict.size d.marks, d.marks |> Dict.values |> List.map (.note >> String.length) |> List.maximum, String.length d.comment ))
                        |> Expect.equal (Just ( 24, Just 500, 2000 ))
            ]
        , describe "the keys"
            [ test "on an image that is no grid's cell the viewer is as it was: Escape closes, the arrows move, P is nothing" <|
                \_ ->
                    Expect.all
                        [ \_ -> key False False "Escape" "DIV" |> Expect.equal Review.CloseViewer
                        , \_ -> key False False "ArrowLeft" "BUTTON" |> Expect.equal (Review.Move -1 0)
                        , \_ -> key False False "ArrowRight" "DIV" |> Expect.equal (Review.Move 1 0)
                        , \_ -> key False False "ArrowUp" "DIV" |> Expect.equal (Review.Move 0 -1)
                        , \_ -> key False False "ArrowDown" "DIV" |> Expect.equal (Review.Move 0 1)
                        , \_ -> key False False "p" "DIV" |> Expect.equal Review.NoKey
                        , \_ -> key False False "Enter" "BUTTON" |> Expect.equal Review.NoKey
                        ]
                        ()
            , test "and there the arrows move with Ctrl, Alt or the command key held too, as they always did; on a grid under review they do not" <|
                \_ ->
                    let
                        held reviewing pressed =
                            Review.key { reviewing = reviewing, tray = False, picks = True } { key = pressed, tag = "DIV", id = "", held = True, shift = False, composing = False, repeat = False }
                    in
                    Expect.all
                        [ \_ -> held False "ArrowLeft" |> Expect.equal (Review.Move -1 0)
                        , \_ -> held False "ArrowRight" |> Expect.equal (Review.Move 1 0)
                        , \_ -> held False "ArrowUp" |> Expect.equal (Review.Move 0 -1)
                        , \_ -> held False "ArrowDown" |> Expect.equal (Review.Move 0 1)
                        , \_ -> held False "Escape" |> Expect.equal Review.CloseViewer
                        , \_ -> held False "p" |> Expect.equal Review.NoKey
                        , \_ -> List.map (held True) [ "ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown" ] |> Expect.equal (List.repeat 4 Review.NoKey)
                        ]
                        ()
            , test "while an input method composes in a field, Enter does not leave it and no key is the viewer's" <|
                \_ ->
                    let
                        event fields =
                            E.object (( "target", E.object [ ( "tagName", E.string "TEXTAREA" ), ( "id", E.string Review.noteId ) ] ) :: fields)

                        read fields =
                            D.decodeValue Review.pressedDecoder (event fields)
                                |> Result.map (Review.key { reviewing = True, tray = False, picks = True })

                        leaves fields =
                            D.decodeValue Review.enterLeaves (event fields) |> Result.toMaybe
                    in
                    Expect.all
                        [ -- A plain Enter leaves, and its line break is prevented.
                          \_ -> read [ ( "key", E.string "Enter" ), ( "isComposing", E.bool False ), ( "keyCode", E.int 13 ) ] |> Expect.equal (Ok Review.LeaveField)
                        , \_ -> leaves [ ( "key", E.string "Enter" ), ( "isComposing", E.bool False ), ( "keyCode", E.int 13 ) ] |> Expect.equal (Just ())
                        , \_ -> leaves [ ( "key", E.string "Enter" ) ] |> Expect.equal (Just ())

                        -- Composing (`isComposing`), or the key code 229 a browser gives in its place: the input method's Enter.
                        , \_ -> read [ ( "key", E.string "Enter" ), ( "isComposing", E.bool True ), ( "keyCode", E.int 13 ) ] |> Expect.equal (Ok Review.NoKey)
                        , \_ -> read [ ( "key", E.string "Enter" ), ( "isComposing", E.bool False ), ( "keyCode", E.int 229 ) ] |> Expect.equal (Ok Review.NoKey)
                        , \_ -> read [ ( "key", E.string "Enter" ), ( "keyCode", E.int 229 ) ] |> Expect.equal (Ok Review.NoKey)
                        , \_ -> leaves [ ( "key", E.string "Enter" ), ( "isComposing", E.bool True ) ] |> Expect.equal Nothing
                        , \_ -> leaves [ ( "key", E.string "Enter" ), ( "keyCode", E.int 229 ) ] |> Expect.equal Nothing
                        , \_ -> leaves [ ( "key", E.string "Process" ), ( "keyCode", E.int 229 ) ] |> Expect.equal Nothing
                        , \_ -> leaves [ ( "key", E.string "a" ) ] |> Expect.equal Nothing

                        -- Escape and the arrows are the input method's too.
                        , \_ -> read [ ( "key", E.string "Escape" ), ( "isComposing", E.bool True ) ] |> Expect.equal (Ok Review.NoKey)
                        , \_ -> read [ ( "key", E.string "ArrowLeft" ), ( "isComposing", E.bool True ) ] |> Expect.equal (Ok Review.NoKey)
                        , \_ -> read [ ( "key", E.string "Escape" ), ( "isComposing", E.bool False ) ] |> Expect.equal (Ok Review.LeaveField)

                        -- What the decoder reads: the tag, the id, the keys held, a held key's repeat.
                        , \_ ->
                            D.decodeValue Review.pressedDecoder (E.object [ ( "key", E.string "p" ), ( "repeat", E.bool True ) ])
                                |> Result.map (\p -> ( p, Review.key { reviewing = True, tray = False, picks = True } p ))
                                |> Expect.equal (Ok ( { key = "p", tag = "", id = "", held = False, shift = False, composing = False, repeat = True }, Review.NoKey ))
                        , \_ ->
                            D.decodeValue Review.pressedDecoder (event [ ( "key", E.string "p" ), ( "metaKey", E.bool True ), ( "shiftKey", E.bool True ) ])
                                |> Expect.equal (Ok { key = "p", tag = "TEXTAREA", id = Review.noteId, held = True, shift = True, composing = False, repeat = False })
                        , \_ ->
                            D.decodeValue Review.pressedDecoder (E.object [ ( "key", E.string "ArrowUp" ) ])
                                |> Expect.equal (Ok { key = "ArrowUp", tag = "", id = "", held = False, shift = False, composing = False, repeat = False })
                        ]
                        ()
            , test "P picks the variant, Shift and P just the page, from the viewer or a button of it; the letter's case (Caps Lock) is nothing" <|
                \_ ->
                    let
                        pressed shift letter tag tray =
                            Review.key { reviewing = True, tray = tray, picks = True } { key = letter, tag = tag, id = "", held = False, shift = shift, composing = False, repeat = False }
                    in
                    Expect.all
                        [ \_ -> pressed False "p" "DIV" False |> Expect.equal Review.PickWhole
                        , \_ -> pressed False "P" "BUTTON" False |> Expect.equal Review.PickWhole
                        , \_ -> pressed True "P" "DIV" False |> Expect.equal Review.TogglePick
                        , \_ -> pressed True "p" "BUTTON" False |> Expect.equal Review.TogglePick

                        -- Held down, it is one press; the arrows still repeat.
                        , \_ ->
                            [ ( False, "p" ), ( True, "P" ) ]
                                |> List.map (\( shift, letter ) -> Review.key { reviewing = True, tray = False, picks = True } { key = letter, tag = "DIV", id = "", held = False, shift = shift, composing = False, repeat = True })
                                |> Expect.equal [ Review.NoKey, Review.NoKey ]
                        , \_ -> Review.key { reviewing = True, tray = False, picks = True } { key = "ArrowDown", tag = "DIV", id = "", held = False, shift = False, composing = False, repeat = True } |> Expect.equal (Review.Move 0 1)

                        -- Never while typing, nor under the tray.
                        , \_ -> pressed True "P" "TEXTAREA" False |> Expect.equal Review.NoKey
                        , \_ -> pressed True "P" "INPUT" False |> Expect.equal Review.NoKey
                        , \_ -> pressed False "p" "TEXTAREA" False |> Expect.equal Review.NoKey
                        , \_ -> pressed True "P" "DIV" True |> Expect.equal Review.NoKey
                        , \_ -> Review.key { reviewing = True, tray = False, picks = True } { key = "p", tag = "DIV", id = "", held = True, shift = False, composing = False, repeat = False } |> Expect.equal Review.NoKey
                        ]
                        ()
            , test "a text field keeps its keys: P is a letter, the arrows move the caret; Escape (and Enter in the note) leaves the field, the words kept" <|
                \_ ->
                    Expect.all
                        [ \_ -> key True False "p" "INPUT" |> Expect.equal Review.NoKey
                        , \_ -> key True False "ArrowLeft" "INPUT" |> Expect.equal Review.NoKey
                        , \_ -> key True False "ArrowUp" "TEXTAREA" |> Expect.equal Review.NoKey
                        , \_ -> key True False "Escape" "INPUT" |> Expect.equal Review.LeaveField
                        , \_ -> key True True "Escape" "TEXTAREA" |> Expect.equal Review.LeaveField
                        , \_ -> key True False "Enter" "INPUT" |> Expect.equal Review.LeaveField

                        -- The note field is one line though it is drawn as a text area; the comment's Enter is a line break.
                        , \_ -> Review.key { reviewing = True, tray = False, picks = True } { key = "Enter", tag = "TEXTAREA", id = Review.noteId, held = False, shift = False, composing = False, repeat = False } |> Expect.equal Review.LeaveField
                        , \_ -> Review.key { reviewing = True, tray = True, picks = True } { key = "Enter", tag = "TEXTAREA", id = "av-tray-comment", held = False, shift = False, composing = False, repeat = False } |> Expect.equal Review.NoKey
                        , \_ -> key True True "Enter" "TEXTAREA" |> Expect.equal Review.NoKey
                        ]
                        ()
            , test "with the tray open: Escape closes the tray, not the viewer, and the grid does not move under it" <|
                \_ ->
                    Expect.all
                        [ \_ -> key True True "Escape" "SECTION" |> Expect.equal Review.CloseTray
                        , \_ -> key True True "Escape" "BUTTON" |> Expect.equal Review.CloseTray
                        , \_ -> key True True "ArrowRight" "BUTTON" |> Expect.equal Review.NoKey
                        , \_ -> key True True "p" "BUTTON" |> Expect.equal Review.NoKey
                        ]
                        ()
            , test "Tab walks the viewer's controls then the dock's; with the tray open, the tray's alone (a disabled one takes no focus)" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            Viewer.tabIds { own = Viewer.gridControlIds (cell holed 0 1), dock = Review.dockIds (cell holed 0 1) Review.empty, toggles = False, scrolls = False, tray = Nothing }
                                |> Expect.equal [ "av-viewer-orig", "av-viewer-x", "av-viewer-next", "av-viewer-up", "av-viewer-down", "av-viewer-whole", "av-viewer-pick", "av-viewer-note", "av-viewer-tray" ]

                        -- The one page of its variant: one pick, and nowhere up or down.
                        , \_ ->
                            Viewer.gridControlIds (cell holed 1 1)
                                ++ Review.dockIds (cell holed 1 1) Review.empty
                                |> Expect.equal [ "av-viewer-orig", "av-viewer-x", "av-viewer-prev", "av-viewer-next", "av-viewer-whole", "av-viewer-note", "av-viewer-tray" ]
                        , \_ -> Review.trayIds [] Review.empty |> Expect.equal [ "av-tray-x", "av-tray-comment" ]
                        , \_ ->
                            Review.trayIds (Review.trayRows grid (apply [ Review.Pick 12 ])) (apply [ Review.Pick 12 ])
                                |> Expect.equal [ "av-tray-x", "av-tray-row-12", "av-tray-clear-12", "av-tray-comment", "av-tray-discard", "av-tray-send" ]
                        , \_ ->
                            Review.trayIds (Review.trayRows grid (apply [ Review.pickAll grid 1 ])) (apply [ Review.pickAll grid 1 ])
                                |> List.take 3
                                |> Expect.equal [ "av-tray-x", "av-tray-row-all-1", "av-tray-clear-all-1" ]
                        , \_ -> Review.trayIds (Review.trayRows grid some) { some | sending = True } |> List.filter (\i -> i == "av-tray-send" || i == "av-tray-discard") |> Expect.equal []
                        ]
                        ()
            ]
        , describe "in the viewer"
            [ test "the dock's large pick: the variant's name, how many pages, how many of them are picked; a press picks the variant" <|
                \_ ->
                    let
                        large g imageId msgs =
                            viewerOf g imageId False (apply msgs) |> Query.find [ id "av-viewer-whole" ]

                        pressedIs value =
                            attribute (Html.Attributes.attribute "aria-pressed" value)
                    in
                    Expect.all
                        [ \_ -> large holed 101 [] |> Query.has [ text "Wide", text "all 3 pages", pressedIs "false", attribute (Html.Attributes.attribute "aria-label" "Pick Wide, all 3 pages"), attribute (Html.Attributes.attribute "aria-keyshortcuts" "P") ]
                        , \_ -> large holed 101 [ Review.Pick 100 ] |> Query.has [ text "1 of 3 pages picked", pressedIs "mixed", class "is-some" ]
                        , \_ -> large holed 101 [ Review.pickAll holed 0 ] |> Query.has [ text "Wide", text "\u{00A0}picked", text "all 3 pages", pressedIs "true", class "is-on", class "is-all" ]
                        , \_ -> large holed 111 [] |> Query.has [ text "Once", text "1 page", attribute (Html.Attributes.attribute "data-tip" "Pick 1 page (P)") ]
                        , \_ -> large holed 122 [] |> Event.simulate Event.click |> Event.expect (Did (Review.PickAll [ 120, 122 ]))
                        ]
                        ()
            , test "never two buttons that do the same: one page of a variant keeps the small one's room, empty; a grid of one page has none" <|
                \_ ->
                    Expect.all
                        [ \_ -> viewerOf holed 101 False Review.empty |> Query.find [ id "av-viewer-pick" ] |> Query.hasNot [ class "is-spare" ]
                        , \_ -> viewerOf holed 111 False Review.empty |> Query.find [ id "av-viewer-pick" ] |> Query.has [ class "is-spare", attribute (Html.Attributes.attribute "aria-disabled" "true"), attribute (Html.Attributes.tabindex -1) ]
                        , \_ -> viewerOf holed 111 False Review.empty |> Query.find [ id "av-viewer-pick" ] |> Event.simulate Event.click |> Event.toResult |> Expect.err
                        , \_ -> viewerOf onePage 11 False Review.empty |> Query.findAll [ id "av-viewer-pick" ] |> Query.count (Expect.equal 0)
                        , \_ -> viewerOf onePage 11 False Review.empty |> Query.findAll [ id "av-viewer-whole" ] |> Query.count (Expect.equal 1)
                        ]
                        ()
            , test "the mini-map draws a whole variant as one bar, from its first page; a part of one is not" <|
                \_ ->
                    Expect.all
                        [ Query.findAll [ class "is-whole" ] >> Query.count (Expect.equal 2)
                        , Query.findAll [ class "is-whole", class "is-first" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ class "is-picked" ] >> Query.count (Expect.equal 3)
                        ]
                        (viewerOf holed 101 False (apply [ Review.pickAll holed 2, Review.Pick 100 ]))
            , test "the dock: the page's pick says its state (pressed or not) in one box, the note holds this cell's words, the tray's button counts" <|
                \_ ->
                    Expect.all
                        [ \_ -> viewer 11 False some |> Query.find [ id "av-viewer-pick" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-pressed" "true"), attribute (Html.Attributes.attribute "aria-label" "Pick just this page, Calm · Home"), attribute (Html.Attributes.attribute "aria-keyshortcuts" "Shift+P"), text "This page", class "is-on" ]
                        , \_ -> viewer 12 False some |> Query.find [ id "av-viewer-pick" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-pressed" "false"), text "Just this page" ]
                        , \_ -> viewer 12 False some |> Query.find [ id "av-viewer-pick" ] |> Query.hasNot [ class "is-on" ]
                        , \_ -> viewer 12 False some |> Query.find [ id "av-viewer-note" ] |> Query.has [ attribute (Html.Attributes.value "Too loud"), attribute (Html.Attributes.attribute "aria-label" "Note on Bold · Home") ]
                        , \_ -> viewer 13 False some |> Query.find [ id "av-viewer-note" ] |> Query.has [ attribute (Html.Attributes.value "") ]
                        , \_ -> viewer 11 False some |> Query.find [ id "av-viewer-tray" ] |> Query.has [ text "3", attribute (Html.Attributes.attribute "aria-label" "Your review: 2 pages picked, 2 notes"), attribute (Html.Attributes.attribute "aria-expanded" "false") ]
                        , \_ -> viewer 11 False Review.empty |> Query.find [ id "av-viewer-tray" ] |> Query.has [ text "0", attribute (Html.Attributes.attribute "aria-label" "Your review: nothing marked yet") ]
                        ]
                        ()
            , test "its controls send the open cell's messages" <|
                \_ ->
                    Expect.all
                        [ \_ -> viewer 12 False some |> Query.find [ id "av-viewer-pick" ] |> Event.simulate Event.click |> Event.expect (Did (Review.Pick 12))
                        , \_ -> viewer 13 False some |> Query.find [ id "av-viewer-note" ] |> Event.simulate (Event.input "Fine") |> Event.expect (Did (Review.Note 13 "Fine"))
                        , \_ -> viewer 13 False some |> Query.find [ id "av-viewer-tray" ] |> Event.simulate Event.click |> Event.expect (Tray True)
                        ]
                        ()
            , test "the note being written: the field says when it takes and loses the focus; the viewer is marked; Done and Cancel are named for the cell and keep the field's focus as they are pressed" <|
                \_ ->
                    let
                        note =
                            Query.find [ id "av-viewer-note" ]
                    in
                    Expect.all
                        [ \_ -> viewer 12 False some |> note |> Event.simulate (Event.custom "focus" (E.object [ ( "target", E.object [ ( "avCompact", E.bool True ) ] ) ])) |> Event.expect (Noted True)
                        , \_ -> viewer 12 False some |> note |> Event.simulate (Event.custom "focus" (E.object [ ( "target", E.object [ ( "avCompact", E.bool False ) ] ) ])) |> Event.expect (Noted False)

                        -- A script that says nothing (an old one): not a phone.
                        , \_ -> viewer 12 False some |> note |> Event.simulate Event.focus |> Event.expect (Noted False)
                        , \_ -> viewer 12 False some |> note |> Event.simulate Event.blur |> Event.expect NoteLeft
                        , \_ -> viewer 12 False some |> Query.hasNot [ class "is-noting" ]
                        , \_ -> viewerWith True grid 12 False some |> Query.has [ id Viewer.dialogId, class "is-noting" ]
                        , \_ -> viewerWith True grid 12 False some |> Query.find [ class "av-review-noting" ] |> Query.has [ text "Bold · Home", text "Cancel", text "Done" ]
                        , \_ -> viewerWith True grid 12 False some |> Query.find [ id "av-viewer-note-done" ] |> Event.simulate Event.click |> Event.expect NoteDone
                        , \_ -> viewerWith True grid 12 False some |> Query.find [ id "av-viewer-note-cancel" ] |> Event.simulate Event.click |> Event.expect NoteCancel
                        , \_ -> viewerWith True grid 12 False some |> Query.find [ id "av-viewer-note-done" ] |> Event.simulate Event.mouseDown |> Event.expectPreventDefault
                        , \_ -> viewerWith True grid 12 False some |> Query.find [ id "av-viewer-note-cancel" ] |> Event.simulate Event.mouseDown |> Event.expectPreventDefault

                        -- At the most a note holds, the row says so in place of the cell's name.
                        , \_ ->
                            viewerWith True grid 13 False (apply [ Review.Note 13 (String.repeat Review.maxNote "a") ])
                                |> Query.find [ class "av-review-noting-on" ]
                                |> Query.has [ class "is-full", text "500 characters: a note holds no more" ]
                        , \_ -> viewerWith True grid 12 False some |> Query.find [ class "av-review-noting-on" ] |> Query.hasNot [ class "is-full" ]

                        -- Read back: the note's words over the field, for the phone's one line.
                        , \_ -> viewer 12 False some |> Query.find [ class "av-review-note-read" ] |> Query.has [ text "Too loud" ]
                        , \_ -> viewer 13 False some |> Query.find [ class "av-review-note-read" ] |> Query.has [ text "" ]

                        -- The field is the same element written in or not: the row over it is always there.
                        , \_ -> viewer 12 False some |> Query.findAll [ class "av-review-noting" ] |> Query.count (Expect.equal 1)

                        -- What the field sends is what it sent: one line, cut to its length.
                        , \_ -> viewerWith True grid 13 False some |> note |> Event.simulate (Event.input "Fine") |> Event.expect (Did (Review.Note 13 "Fine"))
                        ]
                        ()
            , test "a note cancelled is the note as it was when the field took the focus: its words, or none" <|
                \_ ->
                    let
                        cancelled imageId typed =
                            Review.update (Review.cancelNote (Review.noting True imageId some)) (Review.update (Review.Note imageId typed) some)
                    in
                    Expect.all
                        [ \_ -> Review.noting True 12 some |> Expect.equal { image = 12, before = "Too loud", compact = True }
                        , \_ -> Review.noting False 13 some |> Expect.equal { image = 13, before = "", compact = False }
                        , \_ -> cancelled 12 "Too loud, and too wide" |> Expect.equal some
                        , \_ -> cancelled 12 "" |> Expect.equal some
                        , \_ -> cancelled 13 "Never mind" |> Expect.equal some

                        -- A pick made meanwhile is kept: only the note goes back.
                        , \_ ->
                            some
                                |> Review.update (Review.Note 12 "x")
                                |> Review.update (Review.Pick 12)
                                |> Review.update (Review.cancelNote (Review.noting True 12 some))
                                |> Review.markOf 12
                                |> Expect.equal { picked = True, note = "Too loud" }
                        ]
                        ()
            , test "the mini-map marks picked cells and noted cells, two marks, and says both in the cell's name" <|
                \_ ->
                    Expect.all
                        [ Query.findAll [ class "av-viewer-map-cell", class "is-picked" ] >> Query.count (Expect.equal 2)
                        , Query.findAll [ class "av-viewer-map-cell", class "has-note" ] >> Query.count (Expect.equal 2)
                        , Query.findAll [ class "av-viewer-map-cell", class "is-picked", class "has-note" ] >> Query.count (Expect.equal 1)
                        , Query.find [ class "av-viewer-map-cell", class "is-on" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Calm, Settings") ]
                        , Query.findAll [ attribute (Html.Attributes.attribute "aria-label" "Calm, Home, picked, has a note") ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ attribute (Html.Attributes.attribute "aria-label" "Bold, Home, has a note") ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ attribute (Html.Attributes.attribute "aria-label" "Bold, Settings, picked") ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ class "av-viewer-map-pick" ] >> Query.count (Expect.equal 4)
                        ]
                        (viewer 13 False some)
            , test "the tray is there only when open, and the viewer says so (nothing else of it changes)" <|
                \_ ->
                    Expect.all
                        [ \_ -> viewer 11 False some |> Query.findAll [ id "av-review-tray" ] |> Query.count (Expect.equal 0)
                        , \_ -> viewer 11 True some |> Query.findAll [ id "av-review-tray" ] |> Query.count (Expect.equal 1)
                        , \_ -> viewer 11 True some |> Query.has [ classes [ "av-viewer", "has-review", "is-tray" ] ]
                        , \_ -> viewer 11 True some |> Query.findAll [ id "av-viewer-pick" ] |> Query.count (Expect.equal 1)
                        ]
                        ()
            , test "the tray lists each marked cell: thumbnail, names, picked or not, the note; a row goes to its cell, its cross clears it" <|
                \_ ->
                    Expect.all
                        [ Query.findAll [ class "av-review-row" ] >> Query.count (Expect.equal 3)
                        , Query.find [ id "av-tray-row-11" ] >> Query.has [ text "Calm · Home", text "Picked", text "Love the header", tag "img", attribute (Html.Attributes.src "/i/11") ]
                        , Query.find [ id "av-tray-row-12" ] >> Query.has [ text "Bold · Home", text "Too loud" ]
                        , Query.find [ id "av-tray-row-12" ] >> Query.hasNot [ text "Picked" ]
                        , Query.find [ id "av-tray-row-14" ] >> Event.simulate Event.click >> Event.expect (Go 14)
                        , Query.find [ id "av-tray-clear-12" ] >> Event.simulate Event.click >> Event.expect (Did (Review.Clear (Review.Page 12)))
                        , Query.find [ id "av-tray-clear-12" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Remove Bold · Home from your review") ]
                        , Query.find [ id "av-tray-comment" ] >> Event.simulate (Event.input "Calm.") >> Event.expect (Did (Review.Comment "Calm."))
                        , Query.find [ id "av-tray-x" ] >> Event.simulate Event.click >> Event.expect (Tray False)
                        , Query.find [ id "av-tray-discard" ] >> Event.simulate Event.click >> Event.expect (Did Review.Discard)
                        , Query.find [ id "av-tray-send" ] >> Event.simulate Event.click >> Event.expect (Did Review.Send)
                        , Query.find [ id "av-tray-send" ] >> Query.has [ text "Send review", attribute (Html.Attributes.disabled False) ]
                        ]
                        (viewer 13 True some)
            , test "with nothing marked and no comment, Send and Discard are disabled and the list says how to start" <|
                \_ ->
                    Expect.all
                        [ Query.find [ id "av-tray-send" ] >> Query.has [ attribute (Html.Attributes.disabled True) ]
                        , Query.find [ id "av-tray-discard" ] >> Query.has [ attribute (Html.Attributes.disabled True) ]
                        , Query.has [ text "Pick a variant or a page, or write a note on one, and it is listed here.", text "Nothing marked yet" ]
                        ]
                        (viewer 11 True Review.empty)
            , test "a comment alone is enough to send; while sending nothing is sent twice; a refusal is said in the tray" <|
                \_ ->
                    Expect.all
                        [ \_ -> viewer 11 True (apply [ Review.Comment "Neither." ]) |> Query.find [ id "av-tray-send" ] |> Query.has [ attribute (Html.Attributes.disabled False) ]
                        , \_ -> viewer 11 True { some | sending = True } |> Query.find [ id "av-tray-send" ] |> Query.has [ attribute (Html.Attributes.disabled True), text "Sending" ]
                        , \_ -> viewer 11 True { some | error = Just "A review marks 24 mocks at most." } |> Query.find [ class "av-review-error" ] |> Query.has [ text "A review marks 24 mocks at most." ]
                        , \_ -> viewer 11 True some |> Query.findAll [ class "av-review-error" ] |> Query.count (Expect.equal 1)
                        ]
                        ()
            , test "without a review to write (an image's own viewer, a reader who cannot) there is no dock" <|
                \_ ->
                    Viewer.view
                        { shown = shown, at = 0, loaded = Set.empty, failed = Set.empty, stages = Viewer.noStages, chosen = Nothing, stagedMsg = \_ _ -> Other, setMode = \_ -> Other, close = Other, step = \_ _ -> Other, loadedMsg = \_ -> Other, failedMsg = \_ -> Other, tab = \_ -> Other, move = \_ _ _ -> Other, jump = Go, mapOpen = False, openMap = \_ -> Other, review = Nothing }
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.findAll [ class "av-viewer-dock" ] >> Query.count (Expect.equal 0)
                            , Query.hasNot [ class "has-review" ]
                            ]
            ]
        , describe "in the thread"
            [ test "under a grid, one line whose room is always kept: the way in, or the draft so far" <|
                \_ ->
                    Expect.all
                        [ \_ -> Review.line { open = Tray False, resume = Tray True } W.AsksPick 40 Nothing |> Query.fromHtml |> Query.has [ id "av-review-line-40", text "Pick one here, or open a mock to leave a note" ]
                        , \_ -> Review.line { open = Tray False, resume = Tray True } W.AsksPick 40 Nothing |> Query.fromHtml |> Event.simulate Event.click |> Event.expect (Tray False)
                        , \_ -> Review.line { open = Tray False, resume = Tray True } W.AsksPick 40 (Just "2 picked, 1 note") |> Query.fromHtml |> Query.has [ id "av-review-line-40", class "is-draft", text "Review in progress: 2 picked, 1 note" ]
                        , \_ -> Review.line { open = Tray False, resume = Tray True } W.AsksPick 40 (Just "2 picked, 1 note") |> Query.fromHtml |> Event.simulate Event.click |> Event.expect (Tray True)
                        ]
                        ()
            , test "a sent review: the comment, then each item as a row with its names, the Picked chip and its note" <|
                \_ ->
                    Expect.all
                        [ Query.has [ text "Review of the mocks", text "Calm, **overall**." ]
                        , Query.findAll [ class "av-review-row" ] >> Query.count (Expect.equal 3)
                        , Query.find [ id "item-0" ] >> Query.has [ text "Calm · Home", text "Picked", tag "img", attribute (Html.Attributes.src "/i/11") ]
                        , Query.find [ id "item-1" ] >> Query.has [ text "Bold · Home", text "Too loud" ]
                        , Query.find [ id "item-1" ] >> Query.hasNot [ text "Picked" ]
                        ]
                        sent
            , test "a note and a comment are text, whatever they hold: never Markdown, never HTML" <|
                \_ ->
                    Expect.all
                        [ Query.has [ text "Love the <b>header</b>", text "Calm, **overall**." ]
                        , Query.findAll [ tag "b" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ tag "strong" ] >> Query.count (Expect.equal 0)
                        ]
                        sent
            , test "a variant picked whole is one row where its grid is on the page, first; its noted page is under it; without the grid, every page" <|
                \_ ->
                    let
                        of_ v p picked note =
                            { variant = v, page = p, variantName = "V" ++ String.fromInt v, pageName = "P" ++ String.fromInt p, image = Just (image (10 * v + p)), picked = picked, note = note }

                        said =
                            { gridMessageId = Just 40, comment = Nothing, items = [ of_ 1 1 True Nothing, of_ 0 0 True Nothing, of_ 0 1 True (Just "Nice"), of_ 0 2 True Nothing ], ask = W.AsksPick }

                        rowsOf on =
                            sentOn on said |> Query.findAll [ class "av-review-row" ]

                        gone =
                            { said | items = said.items |> List.map (\i -> { i | image = Nothing }) }
                    in
                    Expect.all
                        [ \_ -> rowsOf (Just holed) |> Query.count (Expect.equal 3)
                        , \_ -> rowsOf (Just holed) |> Query.index 0 |> Query.has [ id "item-all-0", text "V0, all 3 pages", text "Picked", attribute (Html.Attributes.src "/i/0") ]
                        , \_ -> rowsOf (Just holed) |> Query.index 1 |> Query.has [ id "item-0", text "V1 · P1", text "Picked" ]
                        , \_ -> rowsOf (Just holed) |> Query.index 2 |> Query.has [ id "item-2", text "V0 · P1", text "Nice" ]
                        , \_ -> rowsOf (Just holed) |> Query.index 2 |> Query.hasNot [ text "Picked" ]
                        , \_ -> rowsOf Nothing |> Query.count (Expect.equal 4)

                        -- One page of it not picked: no row says all.
                        , \_ -> sentOn (Just holed) { said | items = List.take 3 said.items } |> Query.hasNot [ text "V0, all 3 pages" ]
                        , \_ -> sentOn (Just holed) gone |> Query.find [ id "item-all-0" ] |> Query.has [ text "The image is gone." ]
                        ]
                        ()
            , test "a row opens the viewer on its cell; a cell not on the page is a link to the image" <|
                \_ ->
                    Expect.all
                        [ Query.find [ id "item-0" ] >> Event.simulate Event.click >> Event.expect (Go 11)
                        , Query.find [ id "item-0" ] >> Query.has [ tag "button", attribute (Html.Attributes.attribute "aria-label" "View Calm · Home") ]
                        , Query.find [ id "item-1" ] >> Query.has [ tag "a", attribute (Html.Attributes.href "/i/99"), attribute (Html.Attributes.target "_blank") ]
                        ]
                        sent
            , test "an image that is gone: the row keeps its names and its pick, says so, and is no control" <|
                \_ ->
                    Expect.all
                        [ Query.find [ id "item-2" ] >> Query.has [ tag "div", class "is-gone", text "Bold · Settings", text "Picked", text "The image is gone." ]
                        , Query.find [ id "item-2" ] >> Query.findAll [ tag "img" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ text "The image is gone." ] >> Query.count (Expect.equal 1)
                        ]
                        sent
            , test "a review with a comment alone draws no list; one whose grid is gone still draws" <|
                \_ ->
                    Review.message { open = \_ _ -> Nothing, itemId = identity } (Just grid) { gridMessageId = Nothing, comment = Just "Neither.", items = [], ask = W.AsksPick }
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ text "Neither." ]
                            , Query.findAll [ class "av-review-rows" ] >> Query.count (Expect.equal 0)
                            ]
            ]
        , describe "the wire"
            [ test "a review's message decodes: its items, a gone image, a gone grid" <|
                \_ ->
                    D.decodeString W.messageDecoder (reviewMessage """{"grid_message_id":null,"comment":"Calm.","items":[{"variant":0,"page":1,"variant_name":"Calm","page_name":"Settings","image":{"id":13,"url":"/i/13","type":"image/png","size":9,"width":4,"height":8},"picked":true,"note":null},{"variant":1,"page":0,"variant_name":"Bold","page_name":"Home","image":null,"picked":false,"note":"Too loud"}]}""")
                        |> Result.map .review
                        |> Expect.equal
                            (Ok
                                (Just
                                    { gridMessageId = Nothing
                                    , comment = Just "Calm."
                                    , items =
                                        [ { variant = 0, page = 1, variantName = "Calm", pageName = "Settings", image = Just { id = 13, url = "/i/13", width = 4, height = 8 }, picked = True, note = Nothing }
                                        , { variant = 1, page = 0, variantName = "Bold", pageName = "Home", image = Nothing, picked = False, note = Just "Too loud" }
                                        ]
                                    , ask = W.AsksPick
                                    }
                                )
                            )
            , test "a message with no review, a null one, or one this client cannot read keeps its words" <|
                \_ ->
                    [ """null""", """{"items":"soon"}""", """7""" ]
                        |> List.map (\r -> D.decodeString W.messageDecoder (reviewMessage r) |> Result.map (\m -> ( m.body, m.review )))
                        |> Expect.equal (List.repeat 3 (Ok ( "Review of the mocks in message 40", Nothing )))
            ]
        , describe "the page"
            [ test "a thread's load asks this browser for each grid's draft, under the reader's account" <|
                \_ ->
                    Expect.all
                        [ \_ -> Page.draftKeys (page "u-ann") [ message 40, message 41 ] |> Expect.equal [ "av-review-u-ann-40", "av-review-u-ann-41" ]
                        , \_ -> Page.draftKeys (page "u-ann" |> after [ Page.ReviewMsg 40 (Review.Pick 11) ]) [ message 40 ] |> Expect.equal []
                        ]
                        ()
            , test "a kept draft read back shows the grid's line in progress; garbage leaves the way in; another account's key is not read" <|
                \_ ->
                    let
                        line model =
                            Page.view model |> Query.fromHtml |> Query.find [ id "av-review-line-40" ]
                    in
                    Expect.all
                        [ \_ -> line (page "u-ann") |> Query.has [ text "Pick one here, or open a mock to leave a note" ]
                        , \_ -> line (page "u-ann" |> after [ stashed 40 (Review.encodeDraft some) ]) |> Query.has [ text "Review in progress: 2 pages picked, 2 notes" ]
                        , \_ -> line (page "u-ann" |> after [ stashed 40 "{{{" ]) |> Query.has [ text "Pick one here, or open a mock to leave a note" ]
                        , \_ -> line (page "u-bo" |> after [ stashed 40 (Review.encodeDraft some) ]) |> Query.has [ text "Pick one here, or open a mock to leave a note" ]
                        , \_ -> line (page "u-ann" |> after [ Page.ReviewMsg 40 (Review.Pick 12), stashed 40 (Review.encodeDraft some) ]) |> Query.has [ text "Review in progress: 1 page picked" ]
                        ]
                        ()
            , test "a draft takes this browser's fresh id as it starts and keeps it; the next draft takes the next" <|
                \_ ->
                    let
                        idOf model =
                            Dict.get 40 model.reviewDrafts |> Maybe.map .id

                        started =
                            page "u-ann" |> after [ fresh 40 "aaaaaaaaaaaaaaaa", Page.ReviewMsg 40 (Review.Pick 11) ]

                        posted =
                            { id = 41, threadId = 7, kind = "text", author = W.Agent W.deployer, body = "Review", replies = [], card = Nothing, images = [], at = 2000, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }
                    in
                    Expect.all
                        [ \_ -> idOf started |> Expect.equal (Just "aaaaaaaaaaaaaaaa")

                        -- A later answer does not change a draft that has one.
                        , \_ -> idOf (started |> after [ fresh 40 "bbbbbbbbbbbbbbbb", Page.ReviewMsg 40 (Review.Note 11 "x") ]) |> Expect.equal (Just "aaaaaaaaaaaaaaaa")

                        -- A kept draft comes back with its own (another tab's is the same draft).
                        , \_ -> idOf (page "u-ann" |> after [ stashedWith 40 (Review.encodeDraft (Review.withId "kept-kept-kept" some)) "cccccccccccccccc" ]) |> Expect.equal (Just "kept-kept-kept")

                        -- One kept before drafts had ids takes the fresh one.
                        , \_ -> idOf (page "u-ann" |> after [ stashedWith 40 (Review.encodeDraft some) "cccccccccccccccc" ]) |> Expect.equal (Just "cccccccccccccccc")

                        -- Sent: the id is spent; with no new one yet the next draft has none, never the old one.
                        , \_ -> idOf (started |> after [ Page.ReviewSent 40 (Ok posted), Page.ReviewMsg 40 (Review.Pick 11) ]) |> Expect.equal (Just "")
                        , \_ -> idOf (started |> after [ Page.ReviewSent 40 (Ok posted), fresh 40 "dddddddddddddddd", Page.ReviewMsg 40 (Review.Pick 11) ]) |> Expect.equal (Just "dddddddddddddddd")

                        -- Discarded: the next draft is another one.
                        , \_ -> idOf (started |> after [ Page.ReviewMsg 40 Review.Discard, fresh 40 "eeeeeeeeeeeeeeee", Page.ReviewMsg 40 (Review.Pick 11) ]) |> Expect.equal (Just "eeeeeeeeeeeeeeee")

                        -- A failed send keeps the draft and its id: the retry is the same review.
                        , \_ -> idOf (started |> after [ Page.ReviewMsg 40 Review.Send, Page.ReviewSent 40 (Err Http.NetworkError) ]) |> Expect.equal (Just "aaaaaaaaaaaaaaaa")

                        -- No browser answer (storage off, an old script): a draft without an id, sent as before.
                        , \_ -> idOf (page "u-ann" |> after [ Page.ReviewMsg 40 (Review.Pick 11) ]) |> Expect.equal (Just "")
                        , \_ -> idOf (page "u-ann" |> after [ fresh 40 "no", Page.ReviewMsg 40 (Review.Pick 11) ]) |> Expect.equal (Just "")

                        -- A draft begun before any answer (its grid came live) takes the answer's id when it comes, once.
                        , \_ -> idOf (page "u-ann" |> after [ Page.ReviewMsg 40 (Review.Pick 11), fresh 40 "ffffffffffffffff" ]) |> Expect.equal (Just "ffffffffffffffff")
                        , \_ -> idOf (page "u-ann" |> after [ Page.ReviewMsg 40 (Review.Pick 11), fresh 40 "ffffffffffffffff", fresh 40 "gggggggggggggggg" ]) |> Expect.equal (Just "ffffffffffffffff")
                        ]
                        ()
            , test "a send whose answer was lost, then an edit: the server's 409 keeps the draft as it is, gives it a fresh id and says so" <|
                \_ ->
                    let
                        draftOf model =
                            Dict.get 40 model.reviewDrafts

                        refusal =
                            Page.ReviewSent 40 (Err (Http.ApiError { code = "draft_sent", message = "That draft was already sent: send this as a new review." }))

                        -- Sent (the answer never came), a note added, sent again: refused.
                        edited =
                            page "u-ann"
                                |> after
                                    [ fresh 40 "aaaaaaaaaaaaaaaa"
                                    , Page.ReviewMsg 40 (Review.Pick 11)
                                    , Page.ReviewMsg 40 Review.Send
                                    , Page.ReviewSent 40 (Err Http.NetworkError)
                                    , Page.ReviewMsg 40 (Review.Note 12 "Added since")
                                    , Page.ReviewMsg 40 Review.Send
                                    ]

                        refused =
                            edited |> after [ refusal ]

                        said =
                            "An earlier version of this review was already sent. Send review sends this one as a new review."
                    in
                    Expect.all
                        [ \_ -> draftOf edited |> Maybe.map (\d -> ( d.id, d.sending )) |> Expect.equal (Just ( "aaaaaaaaaaaaaaaa", True ))

                        -- Every mark kept, the spent id gone, not sending, the line shown.
                        , \_ -> draftOf refused |> Maybe.map .marks |> Expect.equal (draftOf edited |> Maybe.map .marks)
                        , \_ -> draftOf refused |> Maybe.map (\d -> ( d.id, d.sending, d.error )) |> Expect.equal (Just ( "", False, Just said ))

                        -- This browser's answer names it anew; the old id never comes back.
                        , \_ -> draftOf (refused |> after [ fresh 40 "bbbbbbbbbbbbbbbb" ]) |> Maybe.map (\d -> ( d.id, d.error )) |> Expect.equal (Just ( "bbbbbbbbbbbbbbbb", Just said ))

                        -- Send review is still there, and the line is in the tray.
                        , \_ ->
                            draftOf refused
                                |> Maybe.map (\d -> Review.canSend (Review.rows grid d) d)
                                |> Expect.equal (Just True)
                        , \_ -> draftOf refused |> Maybe.map (\d -> viewer 11 True d |> Query.find [ class "av-review-error" ] |> Query.has [ text said ]) |> Maybe.withDefault (Expect.fail "no draft")

                        -- Any other refusal keeps the draft and its id, as before.
                        , \_ ->
                            draftOf (edited |> after [ Page.ReviewSent 40 (Err (Http.ApiError { code = "validation_failed", message = "No." })) ])
                                |> Maybe.map (\d -> ( d.id, d.sending, d.error ))
                                |> Expect.equal (Just ( "aaaaaaaaaaaaaaaa", False, Just "No." ))
                        ]
                        ()
            , test "two tabs: a draft sent or discarded in the other is dropped here; one being written here is kept, renamed, and says so" <|
                \_ ->
                    let
                        draftOf model =
                            Dict.get 40 model.reviewDrafts

                        changed value =
                            Page.Incoming (E.object [ ( "type", E.string "stash_changed" ), ( "payload", E.object [ ( "key", E.string "av-review-u-ann-40" ), ( "value", value ) ] ) ])

                        started =
                            page "u-ann" |> after [ fresh 40 "aaaaaaaaaaaaaaaa", Page.ReviewMsg 40 (Review.Pick 11) ]

                        other =
                            Review.withId "other-tab-0001" (apply [ Review.Note 12 "From the other tab" ])

                        open =
                            started |> after [ Page.ReviewOpen 40 False ]
                    in
                    Expect.all
                        [ -- The viewer shut: gone there is gone here; edited there is seen here.
                          \_ -> draftOf (started |> after [ changed E.null ]) |> Expect.equal Nothing
                        , \_ -> draftOf (started |> after [ changed (E.string (Review.encodeDraft other)) ]) |> Expect.equal (Just other)
                        , \_ -> draftOf (page "u-ann" |> after [ changed (E.string (Review.encodeDraft other)) ]) |> Expect.equal (Just other)
                        , \_ -> draftOf (started |> after [ changed (E.string "{{{") ]) |> Expect.equal Nothing

                        -- After it went, the next draft never takes the id the sent one had.
                        , \_ -> draftOf (started |> after [ changed E.null, Page.ReviewMsg 40 (Review.Pick 12) ]) |> Maybe.map .id |> Expect.equal (Just "")

                        -- The viewer open on that grid: an edit there changes nothing here.
                        , \_ -> draftOf (open |> after [ changed (E.string (Review.encodeDraft other)) ]) |> Expect.equal (draftOf open)

                        -- Gone there: kept here as it is, without the spent id, with the line; then named anew.
                        , \_ ->
                            draftOf (open |> after [ changed E.null ])
                                |> Maybe.map (\d -> ( d.marks, d.id, d.error ))
                                |> Expect.equal (Just ( Dict.fromList [ ( 11, { picked = True, note = "" } ) ], "", Just "This review was sent or discarded in another tab. Send review sends what is here as a new review." ))
                        , \_ -> draftOf (open |> after [ changed E.null, fresh 40 "cccccccccccccccc" ]) |> Maybe.map .id |> Expect.equal (Just "cccccccccccccccc")

                        -- Another account's key, another grid's: nothing.
                        , \_ ->
                            draftOf (started |> after [ Page.Incoming (E.object [ ( "type", E.string "stash_changed" ), ( "payload", E.object [ ( "key", E.string "av-review-u-bo-40" ), ( "value", E.null ) ] ) ]) ])
                                |> Expect.equal (draftOf started)
                        ]
                        ()
            , test "a tab in a comment is a space (the server takes none)" <|
                \_ -> (apply [ Review.Comment "a\tb\nc" ]).comment |> Expect.equal "a b\nc"
            , test "the page knows the note is being written from its focus to its blur; Cancel puts the note back; closing the viewer forgets it" <|
                \_ ->
                    let
                        opened =
                            page "u-ann" |> after [ Page.OpenImage 12, Page.ReviewMsg 40 (Review.Note 12 "Too loud") ]

                        writing =
                            opened |> after [ Page.ReviewNoting True, Page.ReviewMsg 40 (Review.Note 12 "Too loud, and wide") ]

                        noteOf imageId model =
                            Dict.get 40 model.reviewDrafts |> Maybe.map (Review.markOf imageId >> .note)

                        marked model expected =
                            Page.view model |> Query.fromHtml |> Query.findAll [ id Viewer.dialogId, class "is-noting" ] |> Query.count expected
                    in
                    Expect.all
                        [ \_ -> opened.reviewNoting |> Expect.equal Nothing
                        , \_ -> writing.reviewNoting |> Expect.equal (Just { image = 12, before = "Too loud", compact = True })
                        , \_ -> marked writing (Expect.equal 1)

                        -- Not on a phone: the note is being written, and the viewer is as it was.
                        , \_ -> opened |> after [ Page.ReviewNoting False ] |> (\m -> m.reviewNoting |> Maybe.map .compact) |> Expect.equal (Just False)
                        , \_ -> marked (opened |> after [ Page.ReviewNoting False ]) (Expect.equal 0)

                        -- A second focus said (a press on Done or Cancel says one) changes nothing.
                        , \_ -> writing |> after [ Page.ReviewNoting False ] |> .reviewNoting |> Expect.equal (Just { image = 12, before = "Too loud", compact = True })
                        , \_ -> writing |> after [ Page.ReviewNoteLeft ] |> (\m -> ( m.reviewNoting, noteOf 12 m )) |> Expect.equal ( Nothing, Just "Too loud, and wide" )
                        , \_ -> writing |> after [ Page.ReviewNoteDone ] |> noteOf 12 |> Expect.equal (Just "Too loud, and wide")
                        , \_ -> writing |> after [ Page.ReviewNoteCancel ] |> noteOf 12 |> Expect.equal (Just "Too loud")

                        -- A note begun and cancelled on a cell with none leaves no draft at all.
                        , \_ ->
                            page "u-ann"
                                |> after [ Page.OpenImage 13, Page.ReviewNoting True, Page.ReviewMsg 40 (Review.Note 13 "Never mind"), Page.ReviewNoteCancel ]
                                |> .reviewDrafts
                                |> Expect.equal Dict.empty

                        -- The viewer moved under the field: Cancel is about the cell written on.
                        , \_ ->
                            writing
                                |> after [ Page.ViewerMove -1 0 Nothing, Page.ReviewMsg 40 (Review.Note 11 "Header"), Page.ReviewNoteCancel ]
                                |> (\m -> ( noteOf 11 m, noteOf 12 m ))
                                |> Expect.equal ( Just "", Just "Too loud, and wide" )
                        , \_ -> writing |> after [ Page.CloseImage ] |> .reviewNoting |> Expect.equal Nothing

                        -- No cell open: nothing is being written.
                        , \_ -> page "u-ann" |> after [ Page.ReviewNoting True ] |> .reviewNoting |> Expect.equal Nothing
                        ]
                        ()
            , test "moving between cells keeps what was entered; closing the viewer keeps the draft and shuts the tray" <|
                \_ ->
                    let
                        walked =
                            page "u-ann"
                                |> after
                                    [ Page.OpenImage 11
                                    , Page.ReviewMsg 40 (Review.Pick 11)
                                    , Page.ViewerMove 1 0 Nothing
                                    , Page.ReviewMsg 40 (Review.Note 12 "Too loud")
                                    , Page.ViewerMove -1 0 Nothing
                                    ]
                    in
                    Expect.all
                        [ \_ -> walked.viewer |> Expect.equal (Just 11)
                        , \_ -> Page.view walked |> Query.fromHtml |> Query.find [ id "av-viewer-pick" ] |> Query.has [ text "This page" ]
                        , \_ -> walked |> after [ Page.ViewerKey Review.TogglePick ] |> Page.view |> Query.fromHtml |> Query.find [ id "av-viewer-pick" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-pressed" "false") ]
                        , \_ -> walked |> after [ Page.ViewerKey Review.PickWhole ] |> (\m -> Dict.get 40 m.reviewDrafts |> Maybe.map (\d -> ( Review.wholeOf grid d 0, Review.wholeOf grid d 1 ))) |> Expect.equal (Just ( Review.AllOf, Review.NoneOf ))
                        , \_ -> page "u-ann" |> after [ Page.ViewerKey Review.PickWhole ] |> .reviewDrafts |> Expect.equal Dict.empty
                        , \_ -> walked |> after [ Page.ReviewTray True ] |> .reviewTray |> Expect.equal True
                        , \_ -> walked |> after [ Page.ReviewTray True, Page.ViewerKey Review.CloseTray ] |> (\m -> ( m.reviewTray, m.viewer )) |> Expect.equal ( False, Just 11 )
                        , \_ -> walked |> after [ Page.ReviewTray True, Page.CloseImage ] |> (\m -> ( m.reviewTray, m.viewer )) |> Expect.equal ( False, Nothing )
                        , \_ -> walked |> after [ Page.CloseImage ] |> Page.view |> Query.fromHtml |> Query.find [ id "av-review-line-40" ] |> Query.has [ text "Review in progress: 1 page picked, 1 note" ]
                        , \_ -> walked |> after [ Page.ReviewTray True, Page.ReviewGo 14 ] |> (\m -> ( m.reviewTray, m.viewer )) |> Expect.equal ( False, Just 14 )
                        ]
                        ()
            , test "in the thread: over each variant its name and its pick; a press there picks it all, marks its thumbnails and starts the review" <|
                \_ ->
                    let
                        button model =
                            Page.view model |> Query.fromHtml |> Query.find [ id "av-grid-pick-40-1" ]

                        picked =
                            page "u-ann" |> after [ Page.ReviewMsg 40 (Review.pickAll grid 1) ]

                        whole m =
                            Page.view m |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> button (page "u-ann") |> Query.has [ text "Pick all 2", attribute (Html.Attributes.attribute "aria-label" "Pick Bold, all 2 pages"), attribute (Html.Attributes.attribute "aria-pressed" "false") ]
                        , \_ -> button (page "u-ann") |> Event.simulate Event.click |> Event.expect (Page.ReviewMsg 40 (Review.PickAll [ 12, 14 ]))
                        , \_ -> button (page "u-ann" |> after [ Page.ReviewMsg 40 (Review.Pick 12) ]) |> Query.has [ text "1 of 2", attribute (Html.Attributes.attribute "aria-pressed" "mixed") ]
                        , \_ -> button picked |> Query.has [ text "Picked", attribute (Html.Attributes.attribute "aria-pressed" "true") ]
                        , \_ -> whole picked |> Query.find [ id "av-review-line-40" ] |> Query.has [ text "Review in progress: 1 variant picked" ]
                        , \_ -> whole picked |> Query.findAll [ class "av-grid-thumb", class "is-picked" ] |> Query.count (Expect.equal 2)
                        , \_ -> whole picked |> Query.find [ id "av-thumb-12" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-label" "View Bold, Home, picked") ]

                        -- Who may not review reads the names alone.
                        , \_ -> whole (page "") |> Query.findAll [ class "av-grid-pick" ] |> Query.count (Expect.equal 0)
                        , \_ -> whole (page "") |> Query.findAll [ class "av-grid-name" ] |> Query.count (Expect.equal 2)
                        ]
                        ()
            , test "a variant with no page at all offers no pick, its room kept" <|
                \_ ->
                    let
                        bare =
                            { grid | variants = grid.variants ++ [ "Nothing yet" ] }

                        at v =
                            Html.div [] [ Review.gridPick identity 40 bare Review.empty v ] |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> at 2 |> Query.hasNot [ tag "button" ]
                        , \_ -> at 2 |> Query.hasNot [ text "Pick all 0" ]
                        , \_ -> at 2 |> Query.has [ class "is-none", attribute (Html.Attributes.attribute "aria-hidden" "true") ]
                        , \_ -> at 1 |> Query.has [ tag "button", text "Pick all 2" ]
                        ]
                        ()
            , test "on a phone the mini-map opens by a tap, and a cell tapped (or the viewer closed) puts it back" <|
                \_ ->
                    let
                        opened =
                            page "u-ann" |> after [ Page.OpenImage 11, Page.ViewerMap True ]
                    in
                    Expect.all
                        [ \_ -> Page.view opened |> Query.fromHtml |> Query.find [ id "av-viewer-map" ] |> Query.has [ class "is-open" ]
                        , \_ -> opened |> after [ Page.ViewerMap False ] |> .viewerMap |> Expect.equal False
                        , \_ -> opened |> after [ Page.ViewerJump 14 ] |> (\m -> ( m.viewerMap, m.viewer )) |> Expect.equal ( False, Just 14 )
                        , \_ -> opened |> after [ Page.CloseImage ] |> .viewerMap |> Expect.equal False
                        , \_ -> opened |> after [ Page.ReviewTray True ] |> .viewerMap |> Expect.equal False
                        ]
                        ()
            , test "the grid's line opens the viewer: on the first cell with no draft, on the first marked cell with the tray on one" <|
                \_ ->
                    Expect.all
                        [ \_ -> page "u-ann" |> after [ Page.ReviewOpen 40 False ] |> (\m -> ( m.viewer, m.reviewTray )) |> Expect.equal ( Just 11, False )
                        , \_ -> page "u-ann" |> after [ Page.ReviewMsg 40 (Review.Pick 14), Page.ReviewOpen 40 True ] |> (\m -> ( m.viewer, m.reviewTray )) |> Expect.equal ( Just 14, True )
                        , \_ -> page "u-ann" |> after [ Page.ReviewOpen 999 True ] |> .viewer |> Expect.equal Nothing
                        ]
                        ()
            , test "discard forgets the draft and shuts the tray; a refusal keeps the draft and says why; sent, it is forgotten and the viewer closes" <|
                \_ ->
                    let
                        drafted =
                            page "u-ann" |> after [ Page.OpenImage 11, Page.ReviewMsg 40 (Review.Pick 11), Page.ReviewTray True ]

                        posted =
                            let
                                m =
                                    message 50
                            in
                            { m | author = W.Person { id = "u-ann", name = "Ann", role = Just "member" }, images = [], grid = Nothing, review = Just { gridMessageId = Just 40, comment = Nothing, items = [], ask = W.AsksPick } }
                    in
                    Expect.all
                        [ \_ -> drafted |> after [ Page.ReviewMsg 40 Review.Discard ] |> (\m -> ( Dict.member 40 m.reviewDrafts, m.reviewTray, m.viewer )) |> Expect.equal ( False, False, Just 11 )
                        , \_ -> drafted |> after [ Page.ReviewMsg 40 Review.Send ] |> (\m -> Dict.get 40 m.reviewDrafts |> Maybe.map .sending) |> Expect.equal (Just True)
                        , \_ -> page "u-ann" |> after [ Page.OpenImage 11, Page.ReviewMsg 40 Review.Send ] |> (\m -> Dict.get 40 m.reviewDrafts) |> Expect.equal Nothing
                        , \_ -> drafted |> after [ Page.ReviewMsg 40 Review.Send, Page.ReviewSent 40 (Ok posted) ] |> (\m -> ( Dict.member 40 m.reviewDrafts, m.viewer, m.current |> Maybe.map (.messages >> List.map .id) )) |> Expect.equal ( False, Nothing, Just [ 40, 50 ] )
                        ]
                        ()
            ]
        ]


reviewMessage : String -> String
reviewMessage reviewJson =
    """{"id":50,"thread_id":7,"kind":"text","author":{"kind":"user","id":"u-ann","name":"Ann","role":"member"},"body":"Review of the mocks in message 40","replies":[],"card":null,"images":[],"at_ms":1000,"client_ref":null,"aside":false,"tags":[],"reactions":[],"refs":[],"handover_ref":null,"links":[],"form":null,"answers_to":null,"grid":null,"review":""" ++ reviewJson ++ "}"
