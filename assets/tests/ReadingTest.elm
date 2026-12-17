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
        ([ ( "at the bottom, what comes is read as it comes", bottom, ( [ theirs, answer ], Ended 0 [ "smooth", "smooth" ] [ theirs, answer ] ) )
         , ( "scrolled up, it is counted, and read at the bottom", up, ( [ theirs, theirs, answer, Scrolled True ], Ended 0 [] [ Scrolled True ] ) )
         , ( "or by the press that goes there", up, ( [ theirs, Jumped ], Ended 0 [ "smooth" ] [ Jumped ] ) )
         , ( "behind another tab nothing is read and the pane stays", bottom, ( [ Looked False, theirs, theirs, answer, Noted ], Ended 2 [] [] ) )
         , ( "looked at again: read if it is all on the screen", bottom, ( [ Looked False, theirs, theirs, Looked True, Scrolled True ], Ended 0 [ "return" ] [ Scrolled True ] ) )
         , ( "more than that: counted still, until the bottom", bottom, ( [ Looked False, theirs, theirs, Looked True, Scrolled False, theirs ], Ended 3 [ "return" ] [] ) )
         , ( "one that comes before the pane has said which is counted", bottom, ( [ Looked False, theirs, Looked True, theirs, Scrolled True ], Ended 0 [ "return" ] [ Scrolled True ] ) )
         , ( "left scrolled up, it is where it was", up, ( [ Looked False, theirs, Landed (Just 2), Looked True ], Ended 3 [] [] ) )
         , ( "read again after a drop behind another tab: what was missed is counted, and the pane stays", bottom, ( [ Looked False, theirs, Landed (Just 2), Scrolled True, Looked True ], Ended 0 [ "return" ] [ Looked True ] ) )
         , ( "the same with nothing missed", bottom, ( [ Looked False, Landed (Just 0), Looked True ], Ended 0 [ "return" ] [ Looked True ] ) )
         , ( "so much was missed that nothing is left of what was seen: the bottom", bottom, ( [ Looked False, Landed Nothing, Looked True ], Ended 0 [ "bottom", "return" ] [ Looked True ] ) )
         , ( "opened behind another tab: read once looked at", { bottom | visible = False }, ( [ Landed Nothing, Looked True ], Ended 0 [ "bottom", "return" ] [ Looked True ] ) )
         , ( "read again on the screen: the bottom, as ever", up, ( [ Landed (Just 3), theirs ], Ended 0 [ "bottom", "smooth" ] [ Landed (Just 3), theirs ] ) )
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
