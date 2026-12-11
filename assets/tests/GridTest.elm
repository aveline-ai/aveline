module GridTest exposing (suite)

{-| Mock grids (docs/client.md, "Mock grids"): a table of variants by
pages in the thread, a missing cell empty; the viewer moves across the
variants and down the pages, steps over a missing cell, stops at an edge,
and says where it is; a tab on the last release's decoders reads a grid's
message as its images.
-}

import Expect
import Html.Attributes
import Json.Decode as D
import OldApi
import Set
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, text)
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
    { variants = variants, pages = pages, cells = cells, variant = v, page = p }


image : Int -> W.Image
image n =
    { id = n, url = "/i/" ++ String.fromInt n, width = 400, height = 800 }


shown : List Viewer.Shown
shown =
    List.map (\c -> { image = image c.imageId, who = "Agent", words = "Mocks", grid = Just (at c.variant c.page) }) cells


viewAt : Int -> Query.Single ()
viewAt imageId =
    Viewer.view
        { shown = shown
        , at = Viewer.indexOf imageId shown |> Maybe.withDefault 0
        , loaded = Set.empty
        , failed = Set.empty
        , close = ()
        , step = \_ _ -> ()
        , loadedMsg = \_ -> ()
        , failedMsg = \_ -> ()
        , tab = \_ -> ()
        , move = \_ _ _ -> ()
        , jump = \_ -> ()
        }
        |> Query.fromHtml


suite : Test
suite =
    describe "Mock grids"
        [ test "moves: across the variants on a page, down the pages in a variant, over a missing cell, never past an edge" <|
            \_ ->
                Expect.all
                    [ \_ -> Viewer.gridTarget (at 0 1) 1 0 |> Expect.equal (Just 111)
                    , \_ -> Viewer.gridTarget (at 0 1) 0 1 |> Expect.equal (Just 102)
                    , \_ -> Viewer.gridTarget (at 1 3) 1 0 |> Expect.equal Nothing
                    , \_ -> Viewer.gridTarget (at 2 2) 0 1 |> Expect.equal Nothing
                    , \_ -> Viewer.gridTarget (at 0 0) -1 0 |> Expect.equal Nothing
                    , \_ -> Viewer.gridTarget (at 0 0) 0 -1 |> Expect.equal Nothing
                    ]
                    ()
        , test "the viewer says where it is, marks the cell on the mini-map, and disables what leads nowhere" <|
            \_ ->
                viewAt 111
                    |> Expect.all
                        [ Query.find [ id "av-viewer-count" ] >> Query.has [ text "Arcade · Pip counter", text "variant 2 of 3 · page 2 of 4" ]
                        , Query.findAll [ class "av-viewer-map-cell" ] >> Query.count (Expect.equal 12)
                        , Query.findAll [ class "is-missing" ] >> Query.count (Expect.equal 1)
                        , Query.find [ id "av-viewer-up" ] >> Query.has [ attribute (Html.Attributes.disabled False) ]
                        ]
        , test "at an edge: no next page" <|
            \_ ->
                viewAt 103
                    |> Query.find [ id "av-viewer-down" ]
                    |> Query.has [ attribute (Html.Attributes.disabled True) ]
        , test "the last release's decoders read a grid's message: its images, the grid skipped" <|
            \_ ->
                D.decodeString OldApi.messageDecoder gridMessage
                    |> Result.map (.images >> List.length)
                    |> Expect.equal (Ok 2)
        , test "the new decoder reads the grid" <|
            \_ ->
                D.decodeString W.messageDecoder gridMessage
                    |> Result.map (.grid >> Maybe.map .variants)
                    |> Expect.equal (Ok (Just [ "A", "B" ]))
        ]


gridMessage : String
gridMessage =
    """{"id":1,"thread_id":7,"kind":"text","author":{"kind":"agent","agent_id":null,"name":"Agent"},"body":"Mocks","replies":[],"card":null,"images":[{"id":5,"url":"/i/5","width":10,"height":10},{"id":6,"url":"/i/6","width":10,"height":10}],"at_ms":1000,"client_ref":null,"aside":false,"tags":[],"reactions":[],"refs":[],"handover_ref":null,"links":[],"form":null,"answers_to":null,"grid":{"variants":["A","B"],"pages":["P"],"cells":[{"variant":0,"page":0,"image_id":5},{"variant":1,"page":0,"image_id":6}]}}"""
