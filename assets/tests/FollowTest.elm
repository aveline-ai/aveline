module FollowTest exposing (suite)

{-| When a board that follows others is asked for again (docs/client.md, "A
board follows"): each row is what happens, in order, and when it asks.
-}

import Expect
import Test exposing (Test, describe, test)
import Workspace.Follow as Follow exposing (At, Follow, Heard(..))


type Event
    = Hear Heard
    | Own String Int
      -- Somebody sees a board, or nobody does.
    | See Bool
      -- A board is being asked for, or is not.
    | Asking Bool
    | Fail
      -- The wait is over; or one that another took the place of.
    | Due
    | Late


suite : Test
suite =
    describe "Follow" <|
        (List.map row
            [ ( "one write: gathered, asked once", [ Hear (Doc "a" 2), Due, Due ], [ "wait", "ask, rest 3", "" ] )
            , ( "a burst: one ask", List.map (\n -> Hear (Doc ("d" ++ String.fromInt n) 1)) (List.range 1 20) ++ [ Due, Due ], "wait" :: List.repeat 19 "" ++ [ "ask, rest 3", "" ] )
            , ( "a burst that goes on after the ask: one more, after the rest", [ Hear (Doc "a" 2), Due, Hear (Doc "b" 1), Hear (Doc "c" 1), Due, Due ], [ "wait", "ask, rest 3", "", "", "ask, rest 3", "" ] )
            , ( "a tag, a view, or a drop", [ Hear Other, Due, Due, Hear Joined, Due ], [ "wait", "ask, rest 3", "", "wait", "ask, rest 3" ] )
            , ( "joined for the first time, once the reads are in", [ Hear Opened, Due, Due ], [ "wait", "ask, rest 3", "" ] )
            , ( "joined while the board is on its way: that board alone once more, once it is here", [ Asking True, Hear Overtaken, Due, Asking False, Due, Due ], [ "", "wait", "rest 3", "", "ask, rest 3", "" ] )
            , ( "one's own move, answered first: nothing", [ Own "a" 2, Hear (Doc "a" 2), Due ], [ "", "wait", "" ] )
            , ( "one's own move, heard first: nothing", [ Hear (Doc "a" 2), Own "a" 2, Due ], [ "wait", "", "" ] )
            , ( "one's own, and somebody's after it", [ Own "a" 2, Hear (Doc "a" 2), Hear (Doc "a" 3), Due ], [ "", "wait", "", "ask, rest 3" ] )
            , ( "one's own, and somebody's other doc", [ Own "a" 2, Hear (Doc "a" 2), Hear (Doc "b" 2), Due ], [ "", "wait", "", "ask, rest 3" ] )
            , ( "said out of order, the newest counts", [ Own "a" 2, Hear (Doc "a" 3), Hear (Doc "a" 2), Due ], [ "", "wait", "", "ask, rest 3" ] )
            , ( "nobody looking: nothing until somebody is", [ See False, Hear (Doc "a" 2), Hear Other, See True, Due ], [ "", "", "", "wait", "ask, rest 3" ] )
            , ( "hidden while it waits", [ Hear (Doc "a" 2), See False, Due, See True, Due ], [ "wait", "", "", "wait", "ask, rest 3" ] )
            , ( "looked at again with nothing written", [ See False, See True ], [ "", "" ] )
            , ( "looked at again while it waits: one wait", [ Hear (Doc "a" 2), See False, See True, Due ], [ "wait", "", "", "ask, rest 3" ] )
            , ( "heard while it is asked for: after that", [ Hear Other, Due, Asking True, Hear Other, Due, Asking False, Due, Due ], [ "wait", "ask, rest 3", "", "", "rest 3", "", "ask, rest 3", "" ] )
            , ( "it fails, and fails: longer each time, a minute at most; then it is over"
              , Hear Other :: Due :: List.concat (List.repeat 6 [ Fail, Due ]) ++ [ Due ]
              , [ "wait", "ask, rest 3", "", "ask, rest 6", "", "ask, rest 12", "", "ask, rest 24", "", "ask, rest 48", "", "ask, rest 60", "", "ask, rest 60", "" ]
              )
            , ( "one that worked ends the count", [ Hear Other, Due, Fail, Due, Hear Other, Due, Fail, Due ], [ "wait", "ask, rest 3", "", "ask, rest 6", "", "ask, rest 3", "", "ask, rest 6" ] )
            , ( "the first board failed, with nothing heard", [ Fail, Due ], [ "rest 3", "ask, rest 6" ] )
            , ( "it fails late, the rest over", [ Hear Other, Due, Due, Fail, Due ], [ "wait", "ask, rest 3", "", "rest 3", "ask, rest 6" ] )
            , ( "it fails with nobody looking: asked when somebody is", [ Hear Other, Due, See False, Fail, Due, See True, Due ], [ "wait", "ask, rest 3", "", "", "", "wait", "ask, rest 6" ] )
            , ( "the lobby is back while it waits out a failure: soon, and the old wait is nothing", [ Hear Other, Due, Fail, Hear Joined, Late, Due, Due ], [ "wait", "ask, rest 3", "", "wait", "", "ask, rest 3", "" ] )
            , ( "the lobby is back while it rests: after the rest", [ Hear Other, Due, Hear Joined, Due ], [ "wait", "ask, rest 3", "", "ask, rest 3" ] )
            ]
            ++ [ test "the first join: nothing before the board is asked for, the board alone while it is on its way, all of it after" <|
                    \_ ->
                        [ Follow.ViewsOut, Follow.BoardOut, Follow.NothingOut ]
                            |> List.map Follow.opened
                            |> Expect.equal [ Nothing, Just Overtaken, Just Opened ]
               , test "the first ask is under a second after, and not everyone's at once; nor is one after a failure" <|
                    \_ ->
                        let
                            as_ reader =
                                { reader = reader, seen = True, asking = False }

                            first reader =
                                Follow.hear (as_ reader) Other Follow.start |> Tuple.second |> Maybe.withDefault 0

                            second reader =
                                Follow.failed (as_ reader) Follow.start |> Tuple.first |> Follow.due (as_ reader) 1 |> (\( _, _, wait ) -> Maybe.withDefault 0 wait)

                            readers =
                                [ "ann", "bo", "cy", "dee", "" ]

                            within least most of_ =
                                Expect.all
                                    [ List.all (\ms -> ms >= least && ms < most) >> Expect.equal True
                                    , \all -> List.maximum all |> Expect.notEqual (List.minimum all)
                                    ]
                                    (List.map of_ readers)
                        in
                        Expect.all [ \_ -> within 250 750 first, \_ -> within 6000 7500 second ] ()
               ]
        )


row : ( String, List Event, List String ) -> Test
row ( name, events, expected ) =
    test name <|
        \_ ->
            List.foldl (\event ( state, said ) -> happens event state |> Tuple.mapSecond (\s -> s :: said)) ( ( at, Follow.start ), [] ) events
                |> Tuple.second
                |> List.reverse
                |> Expect.equal expected


at : At
at =
    { reader = "ann", seen = True, asking = False }


happens : Event -> ( At, Follow ) -> ( ( At, Follow ), String )
happens event ( on, f ) =
    let
        waits ( next, wait ) =
            ( ( on, next ), words False wait next )

        due turn =
            let
                ( next, ask, wait ) =
                    Follow.due on turn f
            in
            ( ( on, next ), words ask wait next )
    in
    case event of
        Hear what ->
            waits (Follow.hear on what f)

        See seen ->
            let
                now =
                    { on | seen = seen }
            in
            Follow.wake now f |> (\( next, wait ) -> ( ( now, next ), words False wait next ))

        Asking asking ->
            ( ( { on | asking = asking }, f ), "" )

        Own slug version ->
            ( ( on, Follow.own slug version f ), "" )

        Fail ->
            waits (Follow.failed on f)

        Due ->
            due f.turn

        Late ->
            due (f.turn - 1)


{-| A rest in seconds, the reader's own share of it left out.
-}
words : Bool -> Maybe Float -> Follow -> String
words ask wait f =
    List.filterMap identity
        [ if ask then
            Just "ask"

          else
            Nothing
        , Maybe.map
            (\ms ->
                if f.phase == Follow.Resting then
                    "rest " ++ String.fromInt (List.filter (\s -> toFloat s * 1000 <= ms) [ 3, 6, 12, 24, 48, 60 ] |> List.maximum |> Maybe.withDefault 0)

                else
                    "wait"
            )
            wait
        ]
        |> String.join ", "
