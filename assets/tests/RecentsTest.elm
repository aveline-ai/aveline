module RecentsTest exposing (suite)

import Expect
import Recents
import Test exposing (Test, describe, test)


place : String -> { id : String, name : String }
place id =
    { id = id, name = "W " ++ id }


places : List { id : String, name : String }
places =
    List.map place [ "a", "b", "c", "d" ]


ids : List { a | id : String } -> List String
ids =
    List.map .id


suite : Test
suite =
    describe "Recents: the workspaces opened on this device, and the bar's buttons"
        [ describe "opened"
            [ test "the newest is first; one opened again is there once, at its new time" <|
                \_ ->
                    []
                        |> Recents.opened "a" 10
                        |> Recents.opened "b" 20
                        |> Recents.opened "a" 30
                        |> Expect.equal [ { id = "a", at = 30 }, { id = "b", at = 20 } ]
            , test "what is opened now goes first, even at an older time than what is kept" <|
                \_ -> [ { id = "b", at = 50 } ] |> Recents.opened "a" 40 |> ids |> Expect.equal [ "a", "b" ]
            , test "twelve are kept: the thirteenth drops the oldest" <|
                \_ ->
                    List.range 1 13
                        |> List.foldl (\n kept -> Recents.opened (String.fromInt n) n kept) []
                        |> Expect.all [ List.length >> Expect.equal Recents.most, ids >> List.head >> Expect.equal (Just "13"), ids >> List.member "1" >> Expect.equal False ]
            ]
        , describe "buttons"
            [ test "every state: none opened, one, two, three; the one on screen is never a button; two at most, newest first" <|
                \_ ->
                    let
                        kept n =
                            List.take n [ { id = "a", at = 40 }, { id = "b", at = 30 }, { id = "c", at = 20 }, { id = "d", at = 10 } ]

                        on here n =
                            Recents.buttons { here = here, places = places, kept = kept n } |> ids
                    in
                    [ on "a" 0, on "a" 1, on "a" 2, on "a" 3, on "a" 4, on "b" 4, on "d" 4, on "c" 1, on "x" 4 ]
                        |> Expect.equal [ [], [], [ "b" ], [ "b", "c" ], [ "b", "c" ], [ "a", "c" ], [ "a", "b" ], [ "a" ], [ "a", "b" ] ]
            , test "a person in one workspace has none, whatever was kept" <|
                \_ -> Recents.buttons { here = "a", places = [ place "a" ], kept = [ { id = "a", at = 2 }, { id = "b", at = 1 } ] } |> Expect.equal []
            , test "a workspace left or gone is no button, and the one before it takes its place" <|
                \_ ->
                    Recents.buttons { here = "a", places = [ place "a", place "c", place "d" ], kept = [ { id = "a", at = 4 }, { id = "b", at = 3 }, { id = "c", at = 2 }, { id = "d", at = 1 } ] }
                        |> ids
                        |> Expect.equal [ "c", "d" ]
            , test "the order is the times', however the list was kept; a workspace kept twice is one button" <|
                \_ ->
                    Recents.buttons { here = "a", places = places, kept = [ { id = "c", at = 1 }, { id = "b", at = 9 }, { id = "c", at = 5 }, { id = "d", at = 7 } ] }
                        |> ids
                        |> Expect.equal [ "b", "d" ]
            , test "the place comes back whole, as the session has it" <|
                \_ -> Recents.buttons { here = "a", places = places, kept = [ { id = "b", at = 1 } ] } |> Expect.equal [ place "b" ]
            ]
        , describe "a clock that was once ahead"
            [ test "a workspace opened now is the newest, though one kept says a later moment" <|
                \_ ->
                    [ { id = "a", at = 9000 }, { id = "b", at = 50 } ]
                        |> Recents.opened "c" 100
                        |> Expect.equal [ { id = "c", at = 9001 }, { id = "a", at = 9000 }, { id = "b", at = 50 } ]
            , test "and so are the ones after it, in the order they were opened" <|
                \_ ->
                    [ { id = "a", at = 9000 } ]
                        |> Recents.opened "b" 100
                        |> Recents.opened "a" 101
                        |> Recents.opened "c" 102
                        |> ids
                        |> Expect.equal [ "c", "a", "b" ]
            , test "a clock that is right stamps its own moment" <|
                \_ -> Recents.opened "b" 500 [ { id = "a", at = 100 } ] |> Expect.equal [ { id = "b", at = 500 }, { id = "a", at = 100 } ]
            ]
        , describe "a double tap is one switch"
            [ test "at rest the buttons take a tap; tapped, they are held" <|
                \_ -> ( Recents.rest.held, Recents.tapped Recents.rest |> Maybe.map .held ) |> Expect.equal ( False, Just True )
            , test "held, a tap is not taken" <|
                \_ -> Recents.tapped Recents.rest |> Maybe.andThen Recents.tapped |> Expect.equal Nothing
            , test "the tap's own timer frees them, about 400 ms on" <|
                \_ ->
                    let
                        held =
                            Recents.tapped Recents.rest |> Maybe.withDefault Recents.rest
                    in
                    ( (Recents.freed held.taps held).held, Recents.holdFor ) |> Expect.equal ( False, 400 )
            , test "an earlier tap's timer does not: a second tap holds for its own time" <|
                \_ ->
                    let
                        first =
                            Recents.tapped Recents.rest |> Maybe.withDefault Recents.rest

                        second =
                            Recents.tapped (Recents.freed first.taps first) |> Maybe.withDefault Recents.rest
                    in
                    ( (Recents.freed first.taps second).held, (Recents.freed second.taps second).held ) |> Expect.equal ( True, False )
            ]
        , describe "known"
            [ test "only the workspaces still the person's are kept" <|
                \_ -> Recents.known [ "a", "c" ] [ { id = "a", at = 3 }, { id = "b", at = 2 }, { id = "c", at = 1 } ] |> ids |> Expect.equal [ "a", "c" ]
            ]
        , describe "kept in the browser"
            [ test "written and read back the same" <|
                \_ ->
                    let
                        kept =
                            [ { id = "6b0e07a4-213a", at = 1766600000000 }, { id = "c69461d3", at = 1766500000000 } ]
                    in
                    kept |> Recents.encode |> Recents.decode |> Expect.equal kept
            , test "what cannot be read is nothing; an entry that is not one is left out" <|
                \_ ->
                    [ "", "null", "{}", "[1,2]", "not json", "[{\"id\":\"a\"}]", "[{\"id\":\"a\",\"at\":\"x\"}]", "[{\"id\":\"\",\"at\":1}]", "[{\"id\":\"a\",\"at\":2},7,{\"id\":\"b\",\"at\":3}]" ]
                        |> List.map (Recents.decode >> ids)
                        |> Expect.equal [ [], [], [], [], [], [], [], [], [ "b", "a" ] ]
            , test "the key is the person's id; no id, or one that is no id, has none" <|
                \_ ->
                    [ "aaed5a92-2e5a-44b2", "", "a b", "../x", String.repeat 65 "a" ]
                        |> List.map Recents.key
                        |> Expect.equal [ Just "av-opened-aaed5a92-2e5a-44b2", Nothing, Nothing, Nothing, Nothing ]
            ]
        ]
