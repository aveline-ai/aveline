module TagFilterTest exposing (suite)

{-| What filters the docs, as plain functions (`Workspace.TagFilter`):
a tag picked, the list's groups, the line that says how many, a menu's
keys, and the counts as the server answers them.
-}

import Dict
import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)
import Workspace.TagFilter as T exposing (Key(..))


suite : Test
suite =
    describe "TagFilter"
        [ table "a tag picked: off when on, in the place of another of its scope, else last"
            (\( tag, on ) -> T.toggle tag on)
            [ ( ( "decision", [] ), [ "decision" ] )
            , ( ( "decision", [ "decision" ] ), [] )
            , ( ( "runbook", [ "decision" ] ), [ "decision", "runbook" ] )
            , ( ( "status:done", [ "status:open", "decision" ] ), [ "status:done", "decision" ] )
            , ( ( "area:web", [ "status:open" ] ), [ "status:open", "area:web" ] )
            , ( ( "status:done", [ "status:open", "decision", "status:blocked" ] ), [ "status:done", "decision" ] )
            , ( ( "status", [ "status:open" ] ), [ "status:open", "status" ] )
            ]
        , table "the groups: what was on first, a group a scope, Other last; words keep what holds them"
            (\( pinned, find ) -> T.groups { pinned = pinned, find = find } tags |> List.map (\g -> ( g.label, List.map .slug g.tags )))
            [ ( ( [], "" ), [ ( "area", [ "area:api", "area:web" ] ), ( "status", [ "status:open" ] ), ( "Other", [ "decision", "runbook" ] ) ] )
            , ( ( [ "decision", "area:web" ], "" ), [ ( "On", [ "decision", "area:web" ] ), ( "area", [ "area:api" ] ), ( "status", [ "status:open" ] ), ( "Other", [ "runbook" ] ) ] )
            , ( ( [ "decision" ], " DECI " ), [ ( "Other", [ "decision" ] ) ] )
            , ( ( [], "area" ), [ ( "area", [ "area:api", "area:web" ] ) ] )
            , ( ( [], "zzz" ), [] )
            ]
        , table "the line: how many of how many"
            (\( narrowed, best, ( count, total ) ) -> T.line { narrowed = narrowed, best = best } { count = count, total = total, tags = Nothing })
            [ ( ( True, Nothing, ( 5, 30 ) ), "5 of 30 docs" )
            , ( ( True, Nothing, ( 1, 1 ) ), "1 of 1 doc" )
            , ( ( False, Nothing, ( 6, 6 ) ), "6 docs" )
            , ( ( False, Nothing, ( 1, 1 ) ), "1 doc" )
            , ( ( True, Just 20, ( 60, 121 ) ), "Best 20 of 60 docs" )
            ]
        , table "a tag can be picked unless it is the view's own or would leave none; one that is on can always go"
            (\( tag, counted ) ->
                T.pickable
                    { on = [ "runbook" ]
                    , fixed = [ "area:api" ]
                    , tally =
                        if counted then
                            Just { count = 2, total = 9, tags = Just (Dict.fromList [ ( "decision", 1 ), ( "area:api", 2 ) ]) }

                        else
                            Nothing
                    }
                    tag
            )
            [ ( ( "decision", True ), True )
            , ( ( "status:open", True ), False )
            , ( ( "status:open", False ), True )
            , ( ( "runbook", True ), True )
            , ( ( "area:api", True ), False )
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
            , ( "{\"count\":4,\"total\":9,\"tag_counts\":{\"decision\":4}}", Just (Just { count = 4, total = 9, tags = Just (Dict.fromList [ ( "decision", 4 ) ]) }) )
            , ( "{\"count\":4,\"total\":9}", Just (Just { count = 4, total = 9, tags = Nothing }) )
            , ( "{\"total\":9}", Nothing )
            , ( "{\"count\":4,\"total\":9,\"tag_counts\":[]}", Nothing )
            ]
        ]


tags : List { slug : String }
tags =
    List.map (\s -> { slug = s }) [ "area:api", "status:open", "decision", "area:web", "runbook" ]


table : String -> (a -> b) -> List ( a, b ) -> Test
table name f rows =
    describe name
        (List.indexedMap (\i ( given, expected ) -> test (String.fromInt (i + 1) ++ ": " ++ Debug.toString given) (\_ -> f given |> Expect.equal expected)) rows)
