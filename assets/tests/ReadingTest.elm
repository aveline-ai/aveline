module ReadingTest exposing (suite)

{-| What of the open thread is read, and where its pane goes
(`Workspace.Reading`): nothing is read while nobody looks, and the first that
was missed is where the pane was left.
-}

import Expect
import Test exposing (Test, describe, test)
import Workspace.Reading as Reading exposing (What(..))


type alias Pane =
    Reading.Pane {}


bottom : Pane
bottom =
    { visible = True, atBottom = True, below = 0, unseen = False }


up : Pane
up =
    { bottom | atBottom = False }


theirs : What
theirs =
    Came { mine = False, quiet = False }


answer : What
answer =
    Came { mine = False, quiet = True }


own : What
own =
    Came { mine = True, quiet = False }


{-| How many are counted in the end, where the pane was told to go, and at
what it was marked read.
-}
type alias Ended =
    { below : Int, scrolls : List String, marks : List What }


run : Pane -> List What -> Ended
run from whats =
    let
        go what ( pane, scrolls, marks ) =
            let
                next =
                    Reading.step what pane
            in
            ( next.pane
            , scrolls ++ (Maybe.map List.singleton next.scroll |> Maybe.withDefault [])
            , if next.mark then
                marks ++ [ what ]

              else
                marks
            )

        ( end, scrolled, marked ) =
            List.foldl go ( from, [], [] ) whats
    in
    { below = end.below, scrolls = scrolled, marks = marked }


suite : Test
suite =
    describe "What is read"
        ([ joined ]
            ++ ([ ( "at the bottom, what comes is read as it comes", bottom, ( [ theirs, answer ], Ended 0 [ "smooth", "smooth" ] [ theirs, answer ] ) )
                , ( "scrolled up, it is counted, and read at the bottom", up, ( [ theirs, theirs, answer, Scrolled True ], Ended 0 [] [ Scrolled True ] ) )
                , ( "or by the press that goes there", up, ( [ theirs, Jumped ], Ended 0 [ "smooth" ] [ Jumped ] ) )
                , ( "opened at a message a search found: what is unread is counted, not read, and the pane is not sent to the newest", bottom, ( [ Sought 3 ], Ended 3 [] [] ) )
                , ( "and what comes meanwhile is counted with it", bottom, ( [ Sought 3, Scrolled False, theirs ], Ended 4 [] [] ) )
                , ( "looked at again there, it is unread still", bottom, ( [ Sought 3, Looked False, Looked True ], Ended 3 [] [] ) )
                , ( "read once its end is reached", bottom, ( [ Sought 3, Scrolled False, Scrolled True ], Ended 0 [] [ Scrolled True ] ) )
                , ( "behind another tab nothing is read and the pane stays", bottom, ( [ Looked False, theirs, theirs, answer, Noted ], Ended 2 [] [] ) )
                , ( "looked at again: read if it is all on the screen", bottom, ( [ Looked False, theirs, theirs, Looked True, Scrolled True ], Ended 0 [ "return" ] [ Scrolled True ] ) )
                , ( "more than that: counted still, until the bottom", bottom, ( [ Looked False, theirs, theirs, Looked True, Scrolled False, theirs ], Ended 3 [ "return" ] [] ) )
                , ( "one that comes before the pane has said which is counted", bottom, ( [ Looked False, theirs, Looked True, theirs, Scrolled True ], Ended 0 [ "return" ] [ Scrolled True ] ) )
                , ( "left scrolled up, it is where it was", up, ( [ Looked False, theirs, Landed (Just 2), Looked True ], Ended 3 [] [] ) )
                , ( "read again after a drop behind another tab: what was missed is counted, and the pane stays", bottom, ( [ Looked False, theirs, Landed (Just 2), Scrolled True, Looked True ], Ended 0 [ "return" ] [ Looked True ] ) )
                , ( "the same with nothing missed", bottom, ( [ Looked False, Landed (Just 0), Looked True ], Ended 0 [ "return" ] [ Looked True ] ) )
                , ( "so much was missed that nothing is left of what was seen: the bottom", bottom, ( [ Looked False, Landed Nothing, Looked True ], Ended 0 [ "bottom", "return" ] [ Looked True ] ) )
                , ( "opened behind another tab: read once looked at", { bottom | visible = False }, ( [ Landed Nothing, Looked True ], Ended 0 [ "bottom", "return" ] [ Looked True ] ) )
                , ( "looked at before its socket is back: what was missed is read if it is all on the screen", bottom, ( [ Looked False, Looked True, Scrolled True, Landed (Just 2), Scrolled True ], Ended 0 [ "return", "return" ] [ Scrolled True ] ) )
                , ( "more than that: counted, until the bottom", bottom, ( [ Looked False, theirs, Looked True, Landed (Just 2), Scrolled False ], Ended 3 [ "return", "return" ] [] ) )
                , ( "and counted on where the pane had stayed already", bottom, ( [ Looked False, theirs, Looked True, Scrolled False, Landed (Just 2), Landed (Just 0) ], Ended 3 [ "return", "keep", "keep" ] [] ) )
                , ( "a socket that blinks under a reader at the bottom: the same", bottom, ( [ Landed (Just 1), Scrolled True, theirs ], Ended 0 [ "return", "smooth" ] [ Scrolled True, theirs ] ) )
                , ( "with nothing missed, the bottom", bottom, ( [ Landed (Just 0), theirs ], Ended 0 [ "bottom", "smooth" ] [ Landed (Just 0), theirs ] ) )
                , ( "under one scrolled up: they stay, and it is counted", up, ( [ theirs, Landed (Just 3) ], Ended 4 [ "keep" ] [] ) )
                , ( "so much was missed on the screen too: the bottom", up, ( [ Landed Nothing, theirs ], Ended 0 [ "bottom", "smooth" ] [ Landed Nothing, theirs ] ) )
                , ( "an answer, or a reaction to one's own words, behind another tab: read once looked at", bottom, ( [ Looked False, answer, Looked True, Looked False, Noted, Looked True ], Ended 0 [ "return", "return" ] [ Looked True, Looked True ] ) )
                , ( "one's own, sent from elsewhere: the server read it, and what is before it", bottom, ( [ Looked False, theirs, own, Looked True ], Ended 0 [ "smooth", "return" ] [] ) )
                , ( "left and come back to with nothing come", bottom, ( [ Looked False, Looked True, Looked True ], Ended 0 [ "return" ] [] ) )
                ]
                    |> List.map
                        (\( name, from, ( whats, ended ) ) ->
                            test name <|
                                \_ -> run from whats |> Expect.equal ended
                        )
               )
        )


joined : Test
joined =
    let
        ids older held found =
            Reading.join older (List.map (\id -> { id = id, from = "held" }) held) (List.map (\id -> { id = id, from = "read" }) found)
                |> List.map (\m -> ( m.id, m.from == "read" ))

        is name older held found expected =
            test name <| \_ -> ids older held found |> Expect.equal expected
    in
    describe "a thread read again, put together with what is held"
        [ is "one that came live after the read stays" False [ 2, 3, 4 ] [ 2, 3 ] [ ( 2, True ), ( 3, True ), ( 4, False ) ]
        , is "older ones go at the bottom" False [ 1, 2, 3 ] [ 2, 3 ] [ ( 2, True ), ( 3, True ) ]
        , is "and stay where the pane keeps its place" True [ 1, 2, 3 ] [ 2, 3, 4 ] [ ( 1, False ), ( 2, True ), ( 3, True ), ( 4, True ) ]
        , test "what came since, those not held, as they count; nothing to say where others are between" <|
            \_ ->
                let
                    missed =
                        missedSure Nothing

                    missedSure sure held found =
                        Reading.missed (\m -> m.id /= 7) sure (List.map (\id -> { id = id }) held) (List.map (\id -> { id = id }) found)
                in
                [ missed [ 1, 2, 3 ] [ 2, 3 ]
                , missed [ 1, 2, 3 ] [ 3, 4, 5 ]
                , missed [ 2, 3 ] [ 1, 2, 3, 7, 8 ]

                -- One came live as the read was on its way.
                , missed [ 1, 2, 3, 9 ] [ 2, 3, 4, 5 ]
                , missed [ 1, 2, 3, 9 ] [ 2, 3, 4, 9 ]
                , missed [ 1, 2, 3 ] [ 4, 5 ]
                , missed [ 1, 2, 3, 9 ] [ 5, 6, 9 ]
                , missed [] [ 1 ]

                -- A drop after 3, its read lost, 9 live, and one more drop.
                , missedSure (Just 3) [ 1, 2, 3, 9 ] [ 9, 10, 11 ]
                , missedSure (Just 3) [ 1, 2, 3, 9 ] [ 3, 4, 9, 10 ]
                ]
                    |> Expect.equal [ Just 0, Just 2, Just 1, Just 2, Just 1, Nothing, Nothing, Nothing, Nothing, Just 2 ]
        , test "a page before 6 read again: as it has them, one that left gone, none older than what is held" <|
            \_ ->
                let
                    again before more held found =
                        Reading.again { before = before, more = more } (List.map (\id -> { id = id, from = "held" }) held) (List.map (\id -> { id = id, from = "read" }) found)
                            |> List.map (\m -> ( m.id, m.from == "read" ))
                in
                [ again 6 True [ 1, 2, 3, 4, 5, 6, 7 ] [ 3, 5 ]
                , again 6 True [ 4, 5, 6 ] [ 2, 3, 4, 5 ]
                , again 6 False [ 1, 2, 5, 6 ] [ 2, 5 ]
                , again 6 False [ 1, 6 ] []
                ]
                    |> Expect.equal
                        [ [ ( 1, False ), ( 2, False ), ( 3, True ), ( 5, True ), ( 6, False ), ( 7, False ) ]
                        , [ ( 4, True ), ( 5, True ), ( 6, False ) ]
                        , [ ( 2, True ), ( 5, True ), ( 6, False ) ]
                        , [ ( 6, False ) ]
                        ]
        , test "it keeps it for what came, and for one scrolled up" <|
            \_ ->
                [ Reading.keeps (Just 0) bottom, Reading.keeps (Just 1) bottom, Reading.keeps (Just 0) up, Reading.keeps (Just 0) { bottom | below = 1 }, Reading.keeps Nothing up ]
                    |> Expect.equal [ False, True, True, True, False ]
        ]
