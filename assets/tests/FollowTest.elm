module FollowTest exposing (suite)

{-| When a board that follows others is asked for again (docs/client.md, "A
board follows"): each row is what happens, in order, and when it asks.
-}

import Expect
import Test exposing (Test, describe, test)
import Workspace.Follow as Follow exposing (Follow, Heard(..))


type Event
    = Hear Heard
    | Own String Int
    | Look Bool
      -- The wait is over.
    | Due


suite : Test
suite =
    describe "Follow" <|
        (List.map row
            [ ( "one write: gathered, asked once", [ Hear (Doc "a" 2), Due, Due ], [ "wait", "ask, wait", "" ] )
            , ( "a burst: one ask", List.map (\n -> Hear (Doc ("d" ++ String.fromInt n) 1)) (List.range 1 20) ++ [ Due, Due ], "wait" :: List.repeat 19 "" ++ [ "ask, wait", "" ] )
            , ( "a burst that goes on after the ask: one more, after the rest", [ Hear (Doc "a" 2), Due, Hear (Doc "b" 1), Hear (Doc "c" 1), Due, Due ], [ "wait", "ask, wait", "", "", "ask, wait", "" ] )
            , ( "a tag, a view, or a drop", [ Hear Other, Due, Due ], [ "wait", "ask, wait", "" ] )
            , ( "one's own move, answered first: nothing", [ Own "a" 2, Hear (Doc "a" 2), Due ], [ "", "wait", "" ] )
            , ( "one's own move, heard first: nothing", [ Hear (Doc "a" 2), Own "a" 2, Due ], [ "wait", "", "" ] )
            , ( "one's own, and somebody's after it", [ Own "a" 2, Hear (Doc "a" 2), Hear (Doc "a" 3), Due ], [ "", "wait", "", "ask, wait" ] )
            , ( "one's own, and somebody's other doc", [ Own "a" 2, Hear (Doc "a" 2), Hear (Doc "b" 2), Due ], [ "", "wait", "", "ask, wait" ] )
            , ( "said out of order, the newest counts", [ Own "a" 2, Hear (Doc "a" 3), Hear (Doc "a" 2), Due ], [ "", "wait", "", "ask, wait" ] )
            , ( "nobody looking: nothing until somebody is", [ Look False, Hear (Doc "a" 2), Hear Other, Look True, Due ], [ "", "", "", "wait", "ask, wait" ] )
            , ( "hidden while it waits", [ Hear (Doc "a" 2), Look False, Due, Look True, Due ], [ "wait", "", "", "wait", "ask, wait" ] )
            , ( "looked at again with nothing written", [ Look False, Look True ], [ "", "" ] )
            , ( "looked at again while it waits: one wait", [ Hear (Doc "a" 2), Look False, Look True, Due ], [ "wait", "", "", "ask, wait" ] )
            ]
            ++ [ test "the first ask is under a second after, and not everyone's at once; then once in three seconds at most" <|
                    \_ ->
                        let
                            first reader =
                                Follow.hear reader Other Follow.start |> Tuple.second |> Maybe.withDefault 0

                            firsts =
                                List.map first [ "ann", "bo", "cy", "dee", "" ]
                        in
                        Expect.all
                            [ \_ -> firsts |> List.all (\ms -> ms >= 250 && ms < 750) |> Expect.equal True
                            , \_ -> List.maximum firsts |> Expect.notEqual (List.minimum firsts)
                            , \_ -> Follow.hear "ann" Other Follow.start |> Tuple.first |> Follow.due |> (\( _, _, wait ) -> wait) |> Expect.equal (Just 3000)
                            ]
                            ()
               ]
        )


row : ( String, List Event, List String ) -> Test
row ( name, events, expected ) =
    test name <|
        \_ ->
            List.foldl (\event ( f, said ) -> happens event f |> Tuple.mapSecond (\s -> s :: said)) ( Follow.start, [] ) events
                |> Tuple.second
                |> List.reverse
                |> Expect.equal expected


happens : Event -> Follow -> ( Follow, String )
happens event f =
    let
        waits ( next, wait ) =
            ( next, words False wait )
    in
    case event of
        Hear what ->
            waits (Follow.hear "ann" what f)

        Look seen ->
            waits (Follow.look "ann" seen f)

        Own slug version ->
            ( Follow.own slug version f, "" )

        Due ->
            let
                ( next, ask, wait ) =
                    Follow.due f
            in
            ( next, words ask wait )


words : Bool -> Maybe Float -> String
words ask wait =
    List.filterMap identity
        [ if ask then
            Just "ask"

          else
            Nothing
        , Maybe.map (always "wait") wait
        ]
        |> String.join ", "
