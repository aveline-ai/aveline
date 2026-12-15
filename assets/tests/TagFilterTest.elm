module TagFilterTest exposing (suite)

{-| What filters the docs, as plain functions (`Workspace.TagFilter`):
a tag picked, what the tags on ask, the list's groups, the line that says how many, a menu's
keys, and the counts as the server answers them.
-}

import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)
import Workspace.TagFilter as T exposing (Key(..))


suite : Test
suite =
    describe "TagFilter"
        [ table "a tag picked: off when on, else last, others of its scope staying"
            (\( tag, on ) -> T.toggle tag on)
            [ ( ( "decision", [] ), [ "decision" ] )
            , ( ( "decision", [ "decision" ] ), [] )
            , ( ( "status:done", [ "status:open", "decision" ] ), [ "status:open", "decision", "status:done" ] )
            , ( ( "status:open", [ "status:open", "status:done" ] ), [ "status:done" ] )
            ]
        , table "a tag put on a doc: off when on, in the place of another of its scope, else last"
            (\( tag, on ) -> T.wear tag on)
            [ ( ( "decision", [] ), [ "decision" ] )
            , ( ( "decision", [ "decision" ] ), [] )
            , ( ( "runbook", [ "decision" ] ), [ "decision", "runbook" ] )
            , ( ( "status:done", [ "status:open", "decision" ] ), [ "status:done", "decision" ] )
            , ( ( "area:web", [ "status:open" ] ), [ "status:open", "area:web" ] )
            , ( ( "status:done", [ "status:open", "decision", "status:blocked" ] ), [ "status:done", "decision" ] )
            , ( ( "status", [ "status:open" ] ), [ "status:open", "status" ] )
            ]
        , table "what the tags on ask: any of a scope's, and every scope and every tag without one"
            (T.asked >> List.map (\a -> ( a.scope, a.tags )))
            [ ( [], [] )
            , ( [ "decision", "runbook" ], [ ( Nothing, [ "decision" ] ), ( Nothing, [ "runbook" ] ) ] )
            , ( [ "status:open", "status:done" ], [ ( Just "status", [ "status:open", "status:done" ] ) ] )
            , ( [ "status:open", "decision", "area:api", "status:done" ], [ ( Just "status", [ "status:open", "status:done" ] ), ( Nothing, [ "decision" ] ), ( Just "area", [ "area:api" ] ) ] )
            , ( [ "status", "status:open" ], [ ( Nothing, [ "status" ] ), ( Just "status", [ "status:open" ] ) ] )
            , ( [ "status:open", "status:open" ], [ ( Just "status", [ "status:open" ] ) ] )
            ]
        , table "a view's tags and those added, as one list: of a scope in both, the tags in both; none, no list"
            (\( own, added ) -> T.both own added)
            [ ( ( [], [ "area:api", "area:web" ] ), Just [ "area:api", "area:web" ] )
            , ( ( [ "area:api" ], [ "decision" ] ), Just [ "area:api", "decision" ] )
            , ( ( [ "area:api", "decision" ], [ "decision", "status:open", "status:done" ] ), Just [ "area:api", "decision", "status:open", "status:done" ] )
            , ( ( [ "area:api", "area:web" ], [ "area:web", "area:ops" ] ), Just [ "area:web" ] )
            , ( ( [ "area:api" ], [ "area:web" ] ), Nothing )
            , ( ( [ "area:api", "status:open" ], [ "status:open", "area:web" ] ), Nothing )
            ]
        , test "that one list finds what the two do, on every doc there can be, for every pair of them" <|
            \_ ->
                let
                    matches on doc =
                        List.all (\a -> List.any (\t -> List.member t doc) a.tags) (T.asked on)

                    lists =
                        List.foldl (\t all -> all ++ List.map (\l -> l ++ [ t ]) all) [ [] ] [ "a:1", "a:2", "b:1", "b:2", "c" ]

                    docs =
                        List.concatMap (\a -> List.concatMap (\b -> List.map (\c -> a ++ b ++ c) [ [], [ "c" ] ]) [ [], [ "b:1" ], [ "b:2" ] ]) [ [], [ "a:1" ], [ "a:2" ], [ "a:3" ] ]

                    wrong own added =
                        let
                            found =
                                List.filter (\d -> matches own d && matches added d) docs
                        in
                        case T.both own added of
                            Just one ->
                                List.filter (matches one) docs /= found

                            Nothing ->
                                found /= []
                in
                List.concatMap (\own -> List.filter (wrong own) lists |> List.map (Tuple.pair own)) lists |> Expect.equal []
        , table "the groups: what was on first, a group a scope, Other last; words keep what holds them"
            (\( pinned, find ) -> T.groups { pinned = pinned, find = find } tags |> List.map (\g -> ( g.label, List.map .slug g.tags )))
            [ ( ( [], "" ), [ ( "area", [ "area:api", "area:web" ] ), ( "status", [ "status:open" ] ), ( "Other", [ "decision", "runbook" ] ) ] )
            , ( ( [ "decision", "area:web" ], "" ), [ ( "On", [ "decision", "area:web" ] ), ( "area", [ "area:api" ] ), ( "status", [ "status:open" ] ), ( "Other", [ "runbook" ] ) ] )
            , ( ( [ "decision" ], " DECI " ), [ ( "Other", [ "decision" ] ) ] )
            , ( ( [], "area" ), [ ( "area", [ "area:api", "area:web" ] ) ] )
            , ( ( [], "zzz" ), [] )
            ]
        , table "the line: how many of how many"
            (\( narrowed, best, ( count, total ) ) -> T.line { narrowed = narrowed, best = best } { count = count, total = total })
            [ ( ( True, Nothing, ( 5, 30 ) ), "5 of 30 docs" )
            , ( ( True, Nothing, ( 1, 1 ) ), "1 of 1 doc" )
            , ( ( False, Nothing, ( 6, 6 ) ), "6 docs" )
            , ( ( False, Nothing, ( 1, 1 ) ), "1 doc" )
            , ( ( True, Just 20, ( 60, 121 ) ), "Best 20 of 60 docs" )
            ]
        , table "the arrow keys go round the ends"
            (\( key, n, at ) -> T.move key n at)
            [ ( ( Down, 3, Nothing ), Just 0 )
            , ( ( Up, 3, Nothing ), Just 2 )
            , ( ( Down, 3, Just 2 ), Just 0 )
            , ( ( Up, 3, Just 0 ), Just 2 )
            , ( ( Home, 3, Just 1 ), Just 0 )
            , ( ( End, 3, Just 1 ), Just 2 )
            , ( ( Down, 0, Nothing ), Nothing )
            , ( ( Press, 3, Just 1 ), Just 1 )
            ]
        , table "a letter goes to the next row that starts with it"
            (\( letter, at ) -> T.startingWith letter [ "All docs", "Metrics", "Runbooks", "Mobile" ] at)
            [ ( ( "m", 0 ), 1 )
            , ( ( "M", 1 ), 3 )
            , ( ( "m", 3 ), 1 )
            , ( ( "z", 2 ), 2 )
            ]
        , table "the counts: absent from an older server, whole when there, never half"
            (D.decodeString T.tallyDecoder >> Result.toMaybe)
            [ ( "{\"docs\":[]}", Just Nothing )
            , ( "{\"count\":4}", Just Nothing )
            , ( "{\"count\":4,\"total\":9}", Just (Just { count = 4, total = 9 }) )
            , ( "{\"total\":9}", Nothing )
            ]
        ]


tags : List { slug : String }
tags =
    List.map (\s -> { slug = s }) [ "area:api", "status:open", "decision", "area:web", "runbook" ]


table : String -> (a -> b) -> List ( a, b ) -> Test
table name f rows =
    describe name
        (List.indexedMap (\i ( given, expected ) -> test (String.fromInt (i + 1) ++ ": " ++ Debug.toString given) (\_ -> f given |> Expect.equal expected)) rows)
