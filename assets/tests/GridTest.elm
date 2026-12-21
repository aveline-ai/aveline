module GridTest exposing (suite)

{-| Mock grids (docs/client.md, "Mock grids"): a table of variants by
pages in the thread, a missing cell empty; the viewer moves across the
variants (to the nearest page of one that lacks this one) and down the
pages, stops at an edge, and says where it is, the variant's name first; a tab on the last release's decoders reads a grid's
message as its images.
-}

import Expect
import Html.Attributes
import Json.Decode as D
import Set
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, classes, id, text)
import Workspace.Api as W
import Workspace.Viewer as Viewer


variants : List String
variants =
    [ "Calm modern", "Arcade", "Paper" ]


pages : List String
pages =
    [ "Start", "Pip counter", "Win", "Settings" ]



-- Every cell but Paper · Settings; image ids 100 + variant * 10 + page.


cells : List { variant : Int, page : Int, imageId : Int }
cells =
    List.concatMap
        (\v ->
            List.filterMap
                (\p ->
                    if v == 2 && p == 3 then
                        Nothing

                    else
                        Just { variant = v, page = p, imageId = 100 + v * 10 + p }
                )
                (List.range 0 3)
        )
        (List.range 0 2)


at : Int -> Int -> Viewer.GridAt
at v p =
    { messageId = 40, variants = variants, pages = pages, cells = cells, ask = W.AsksPick, variant = v, page = p }


image : Int -> W.Image
image n =
    { id = n, url = "/i/" ++ String.fromInt n, width = 400, height = 800 }


shown : List Viewer.Shown
shown =
    List.map (\c -> { image = image c.imageId, who = "Agent", words = "Mocks", grid = Just (at c.variant c.page) }) cells


viewAt : Int -> Query.Single ()
viewAt imageId =
    viewOf (List.drop (Viewer.indexOf imageId shown |> Maybe.withDefault 0) shown)


viewOf : List Viewer.Shown -> Query.Single ()
viewOf images =
    Viewer.view
        { shown = images
        , at = 0
        , loaded = Set.empty
        , failed = Set.empty
        , stages = Viewer.noStages
        , chosen = Nothing
        , stagedMsg = \_ _ -> ()
        , setMode = \_ -> ()
        , close = ()
        , step = \_ _ -> ()
        , loadedMsg = \_ -> ()
        , failedMsg = \_ -> ()
        , tab = \_ -> ()
        , move = \_ _ _ -> ()
        , jump = \_ -> ()
        , mapOpen = False
        , openMap = \_ -> ()
        , review = Nothing
        }
        |> Query.fromHtml


suite : Test
suite =
    describe "Mock grids"
        [ test "moves: across the variants on a page, down the pages in a variant, never past an edge" <|
            \_ ->
                Expect.all
                    [ \_ -> Viewer.gridTarget (at 0 1) 1 0 |> Expect.equal (Just 111)
                    , \_ -> Viewer.gridTarget (at 0 1) 0 1 |> Expect.equal (Just 102)
                    , \_ -> Viewer.gridTarget (at 2 2) 0 1 |> Expect.equal Nothing
                    , \_ -> Viewer.gridTarget (at 2 2) 1 0 |> Expect.equal Nothing
                    , \_ -> Viewer.gridTarget (at 0 0) -1 0 |> Expect.equal Nothing
                    , \_ -> Viewer.gridTarget (at 0 0) 0 -1 |> Expect.equal Nothing
                    ]
                    ()
        , test "across to a variant that lacks this page: its nearest page, the one above of two as near; a variant with none is stepped over" <|
            \_ ->
                let
                    -- The columns, each by the pages it has.
                    holed columns v p =
                        { messageId = 40
                        , variants = List.map (\_ -> "V") columns
                        , pages = List.map String.fromInt (List.range 0 11)
                        , cells = columns |> List.indexedMap (\i has -> List.map (\n -> { variant = i, page = n, imageId = 100 * i + n }) has) |> List.concat
                        , ask = W.AsksPick
                        , variant = v
                        , page = p
                        }
                in
                [ -- ( the columns, from, the move, where it lands )
                  ( holed [ List.range 0 11, [ 0, 1, 2 ] ] 0 9, ( 1, 0 ), Just 102 )
                , ( holed [ List.range 0 11, [ 0, 1, 2 ] ] 1 2, ( -1, 0 ), Just 2 )
                , ( holed [ [ 5 ], [ 11, 4, 8, 6 ] ] 0 5, ( 1, 0 ), Just 104 )
                , ( holed [ [ 5 ], [ 9, 0 ] ] 0 5, ( 1, 0 ), Just 109 )
                , ( holed [ [ 5 ], [ 5, 4 ] ] 0 5, ( 1, 0 ), Just 105 )
                , ( holed [ [ 5 ], [ 0 ], [ 5 ] ] 0 5, ( 1, 0 ), Just 100 )
                , ( holed [ [ 5 ], [ 0 ], [ 5 ] ] 2 5, ( -1, 0 ), Just 100 )
                , ( holed [ [ 5 ], [], [ 1 ] ] 0 5, ( 1, 0 ), Just 201 )
                , ( holed [ [ 5 ], [] ] 0 5, ( 1, 0 ), Nothing )

                -- Down and up keep to the variant, over what it lacks.
                , ( holed [ [ 0, 7 ], [ 1 ] ] 0 0, ( 0, 1 ), Just 7 )
                , ( holed [ [ 0, 7 ], [ 1 ] ] 0 7, ( 0, -1 ), Just 0 )
                , ( holed [ [ 0 ], [ 1 ] ] 0 0, ( 0, 1 ), Nothing )

                -- One variant, one page.
                , ( holed [ [ 0 ] ] 0 0, ( 1, 0 ), Nothing )
                , ( holed [ [ 0 ] ] 0 0, ( 0, 1 ), Nothing )
                , ( holed [ [ 0 ] ] 0 0, ( 0, 0 ), Nothing )
                ]
                    |> List.map (\( from, ( dx, dy ), to ) -> \_ -> Viewer.gridTarget from dx dy |> Expect.equal to)
                    |> (\all -> Expect.all all ())
        , test "the opened map's rows share the room by the grid's own count of pages, not the most there may be" <|
            \_ ->
                Expect.all
                    [ \_ -> Viewer.mapRows 5 |> String.startsWith "repeat(5, clamp(16px, " |> Expect.equal True
                    , \_ -> Viewer.mapRows 5 |> String.endsWith " - 58px) / 5, 32px))" |> Expect.equal True
                    , \_ -> Viewer.mapRows 12 |> String.endsWith " - 79px) / 12, 32px))" |> Expect.equal True
                    , \_ -> Viewer.mapRows 0 |> Expect.equal (Viewer.mapRows 1)
                    ]
                    ()
        , test "the bar's name has one room for the whole grid, by its longest name; a count of one is not said" <|
            \_ ->
                let
                    named names v =
                        shown |> List.map (\s -> { s | grid = s.grid |> Maybe.map (\g -> { g | variants = names, pages = [ "Only" ], variant = v, page = 0 }) }) |> viewOf
                in
                Expect.all
                    [ \_ -> named [ "Ink", String.repeat 40 "n" ] 0 |> Query.has [ classes [ "av-viewer", "is-named", "has-mid", "has-long" ] ]
                    , \_ -> named [ "Ink", String.repeat 17 "N" ] 0 |> Query.hasNot [ class "has-long" ]
                    , \_ -> named [ "Ink", String.repeat 18 "N" ] 0 |> Query.has [ class "has-long" ]
                    , \_ -> named [ "Ink", "Paper" ] 0 |> Query.hasNot [ class "has-mid" ]
                    , \_ -> named [ "Ink", "Paper" ] 1 |> Query.find [ id "av-viewer-count" ] |> Query.has [ text "Paper", text "2 of 2", text "Only" ]
                    , \_ -> named [ "Ink", "Paper" ] 1 |> Query.hasNot [ text "page 1 of 1" ]
                    , \_ -> named [ "Ink" ] 0 |> Query.hasNot [ text "1 of 1" ]
                    ]
                    ()
        , test "the viewer says where it is, marks the cell on the mini-map, and disables what leads nowhere" <|
            \_ ->
                viewAt 111
                    |> Expect.all
                        [ Query.find [ id "av-viewer-count" ] >> Query.has [ text "Arcade", text "2 of 3", text "Pip counter", text "page 2 of 4" ]
                        , Query.findAll [ class "av-viewer-map-cell" ] >> Query.count (Expect.equal 12)
                        , Query.findAll [ class "is-missing" ] >> Query.count (Expect.equal 1)
                        , Query.find [ id "av-viewer-up" ] >> Query.has [ attribute (Html.Attributes.disabled False) ]
                        ]
        , test "at an edge: no next page" <|
            \_ ->
                viewAt 103
                    |> Query.find [ id "av-viewer-down" ]
                    |> Query.has [ attribute (Html.Attributes.disabled True) ]
        , test "the new decoder reads the grid" <|
            \_ ->
                D.decodeString W.messageDecoder gridMessage
                    |> Result.map (.grid >> Maybe.map .variants)
                    |> Expect.equal (Ok (Just [ "A", "B" ]))
        ]


gridMessage : String
gridMessage =
    """{"id":1,"thread_id":7,"kind":"text","author":{"kind":"agent","agent_id":null,"name":"Agent"},"body":"Mocks","replies":[],"card":null,"images":[{"id":5,"url":"/i/5","width":10,"height":10},{"id":6,"url":"/i/6","width":10,"height":10}],"at_ms":1000,"client_ref":null,"aside":false,"tags":[],"reactions":[],"refs":[],"handover_ref":null,"links":[],"form":null,"answers_to":null,"grid":{"variants":["A","B"],"pages":["P"],"cells":[{"variant":0,"page":0,"image_id":5},{"variant":1,"page":0,"image_id":6}]}}"""
