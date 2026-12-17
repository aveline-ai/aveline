module PersonHoverTest exposing (suite)

{-| When a person's card opens under a mouse, where it stands, and when the
reader's time zone is said (docs/client.md, "A person's card").
-}

import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)
import Workspace.PersonCard as Card
import Workspace.PersonHover as Hover exposing (Said(..))
import Zone


suite : Test
suite =
    describe "A person under the mouse" [ hover, words, placed, zone ]


spot : Float -> Float -> Hover.Spot
spot x y =
    { x = x, y = y, w = 90, h = 24, left = x, right = x + 90, vw = 1280, vh = 800, floor = 800 }


maya : Hover.Target
maya =
    { id = "maya", name = "maya", spot = spot 300 200 }


tomas : Hover.Target
tomas =
    { id = "tomas", name = "tomas", spot = spot 300 400 }


type Step
    = Say Said
      -- the wait that is running ends
    | Wait


{-| The steps in turn: who is shown after each, and the last wait asked.
-}
play : List Step -> { shown : List (Maybe String), waits : List Float, model : Hover.Model }
play =
    List.foldl
        (\step acc ->
            let
                ( next, wait ) =
                    case step of
                        Say said ->
                            Hover.heard said acc.model

                        Wait ->
                            ( Hover.due acc.turn acc.model, Nothing )
            in
            { model = next
            , turn = wait |> Maybe.map .turn |> Maybe.withDefault acc.turn
            , shown = acc.shown ++ [ Hover.shown next |> Maybe.map .id ]
            , waits = acc.waits ++ (wait |> Maybe.map (.after >> List.singleton) |> Maybe.withDefault [])
            }
        )
        { model = Hover.init, turn = 0, shown = [], waits = [] }
        >> (\end -> { shown = end.shown, waits = end.waits, model = end.model })


shows : List Step -> Maybe String -> Expect.Expectation
shows steps who =
    (play steps).model |> Hover.shown |> Maybe.map .id |> Expect.equal who


opened : List Step
opened =
    [ Say (Over maya), Wait ]


hover : Test
hover =
    describe "opens and closes"
        [ test "a rest opens it, not before its time" <|
            \_ -> play opened |> (\p -> Expect.equal ( [ Nothing, Just "maya" ], [ Hover.times.rest ] ) ( p.shown, p.waits ))
        , test "passing over opens nothing: gone before the rest is over, and its wait says nothing" <|
            \_ -> shows [ Say (Over maya), Say Off, Wait ] Nothing
        , test "passing from one to another, the rest begins again; only the one rested on opens" <|
            \_ ->
                let
                    ( first, wait ) =
                        Hover.heard (Over maya) Hover.init

                    ( second, _ ) =
                        Hover.heard (Over tomas) first

                    old =
                        wait |> Maybe.map .turn |> Maybe.withDefault -1
                in
                Expect.all
                    [ \_ -> Hover.due old second |> Hover.shown |> Expect.equal Nothing
                    , \_ -> shows [ Say (Over maya), Say (Over tomas), Wait ] (Just "tomas")
                    ]
                    ()
        , test "left, it stays a moment, then goes" <|
            \_ ->
                play (opened ++ [ Say Off, Wait ])
                    |> (\p -> Expect.equal ( [ Nothing, Just "maya", Just "maya", Nothing ], [ Hover.times.rest, Hover.times.grace ] ) ( p.shown, p.waits ))
        , test "the pointer travels into it: it stays, however long; and goes after it leaves that" <|
            \_ ->
                Expect.all
                    [ \_ -> shows (opened ++ [ Say Off, Say OnCard, Wait ]) (Just "maya")
                    , \_ -> shows (opened ++ [ Say Off, Say OnCard, Say Off, Wait ]) Nothing
                    , \_ -> shows (opened ++ [ Say Off, Say (Over maya), Wait ]) (Just "maya")
                    ]
                    ()
        , test "said twice that it is off them, the wait is the first one's" <|
            \_ -> play (opened ++ [ Say Off, Say Off ]) |> .waits |> Expect.equal [ Hover.times.rest, Hover.times.grace ]
        , test "a rest on someone else swaps it, sooner than a first one opens, the old one up until then" <|
            \_ ->
                play (opened ++ [ Say (Over tomas), Wait ])
                    |> Expect.all
                        [ .shown >> Expect.equal [ Nothing, Just "maya", Just "maya", Just "tomas" ]
                        , .waits >> Expect.equal [ Hover.times.rest, Hover.times.swap ]
                        , \_ -> Expect.lessThan Hover.times.rest Hover.times.swap
                        ]
        , test "someone else only passed on the way to the card does not swap it" <|
            \_ ->
                Expect.all
                    [ \_ -> shows (opened ++ [ Say (Over tomas), Say OnCard, Wait ]) (Just "maya")
                    , \_ -> shows (opened ++ [ Say (Over tomas), Say (Over maya), Wait ]) (Just "maya")
                    , \_ -> shows (opened ++ [ Say (Over tomas), Say Off, Wait ]) Nothing
                    ]
                    ()
        , test "the same person further down is another place to show it" <|
            \_ ->
                play (opened ++ [ Say (Over { maya | spot = spot 300 600 }), Wait ])
                    |> .model
                    |> Hover.shown
                    |> Maybe.map (.spot >> .y)
                    |> Expect.equal (Just 600)
        , test "a scroll, a key or a press puts it away at once, and what was waiting with it" <|
            \_ ->
                Expect.all
                    [ \_ -> shows (opened ++ [ Say Gone ]) Nothing
                    , \_ -> shows [ Say (Over maya), Say Gone, Wait ] Nothing
                    , \_ -> shows (opened ++ [ Say Off, Say Gone, Wait ]) Nothing
                    , \_ -> shows (opened ++ [ Say (Over tomas), Say Gone, Wait ]) Nothing
                    ]
                    ()
        , test "with nothing open, the card, nobody and a scroll say nothing" <|
            \_ -> play [ Say OnCard, Say Off, Say Gone, Wait ] |> .shown |> Expect.equal [ Nothing, Nothing, Nothing, Nothing ]
        ]


words : Test
words =
    test "what the page says of the mouse is read, and nothing else" <|
        \_ ->
            [ """{"on":"person","id":"maya","name":"maya","spot":{"x":300,"y":200,"w":90,"h":24,"left":300,"right":390,"vw":1280,"vh":800,"floor":800}}"""
            , """{"on":"card"}"""
            , """{"on":"nobody"}"""
            , """{"on":"gone"}"""
            , """{"on":"finger"}"""
            ]
                |> List.map (D.decodeString Hover.decoder >> Result.toMaybe)
                |> Expect.equal [ Just (Over maya), Just OnCard, Just Off, Just Gone, Nothing ]


placed : Test
placed =
    let
        at =
            spot 300 200

        covers s =
            -- The card may be as tall as the window, and is 264 wide.
            let
                place =
                    Card.beside s

                across =
                    place.across < s.x + s.w && s.x < place.across + 264

                down =
                    case place.side of
                        Card.Down px ->
                            px < s.y + s.h

                        Card.Up px ->
                            s.vh - px > s.y
            in
            across && down
    in
    describe "stands"
        [ test "at the right of who is pointed at, level with them" <|
            \_ -> Card.beside at |> Expect.equal { across = 398, side = Card.Down 200 }
        , test "beside the whole row of a picture in one, which so stays in sight and in reach" <|
            \_ -> Card.beside { at | left = 16, right = 340 } |> Expect.equal { across = 348, side = Card.Down 200 }
        , test "in the window's lower half up from them, its foot level with theirs: the way down to the composer is free" <|
            \_ ->
                [ Card.beside { at | y = 387 }, Card.beside { at | y = 388 }, Card.beside { at | y = 600, x = 900, left = 880, right = 1260 } ]
                    |> Expect.equal [ { across = 398, side = Card.Down 387 }, { across = 398, side = Card.Up 388 }, { across = 608, side = Card.Up 176 } ]
        , test "at its left where there is no room at its right" <|
            \_ -> Card.beside { at | x = 900, left = 880, right = 1260 } |> Expect.equal { across = 608, side = Card.Down 200 }
        , test "in a narrow window under them, or over them in its lower half" <|
            \_ ->
                [ Card.beside { at | left = 200, right = 480, vw = 700 }
                , Card.beside { at | y = 600, left = 200, right = 480, vw = 700 }
                , Card.beside { at | x = 600, left = 200, right = 700, vw = 700 }
                ]
                    |> Expect.equal [ { across = 300, side = Card.Down 232 }, { across = 300, side = Card.Up 208 }, { across = 424, side = Card.Down 232 } ]
        , test "never over the one pointed at, wherever they are" <|
            \_ ->
                List.concatMap (\vw -> List.concatMap (\x -> List.map (\y -> { at | x = x, y = y, left = x, right = x + 90, vw = vw }) [ 0, 200, 399, 401, 770 ]) [ 0, 12, 200, 300, 420, vw - 90 ]) [ 600, 700, 1024, 1280, 1920 ]
                    |> List.filter covers
                    |> Expect.equal []
        ]


zone : Test
zone =
    let
        page =
            Zone.start { zone = "Europe/Lisbon", at = 1000000000, hidden = False }

        minutes n =
            1000000000 + n * 60000

        said =
            Zone.next >> Maybe.map Tuple.second

        sent model =
            Zone.next model |> Maybe.map Tuple.first |> Maybe.withDefault model
    in
    describe "the reader's time zone"
        [ test "is said where the account has another or none, once it is known" <|
            \_ ->
                [ page
                , page |> Zone.told (Just Nothing)
                , page |> Zone.told (Just (Just "Asia/Tokyo"))
                , page |> Zone.told (Just (Just "Europe/Lisbon"))
                , page |> Zone.told Nothing
                ]
                    |> List.map said
                    |> Expect.equal [ Nothing, Just "Europe/Lisbon", Just "Europe/Lisbon", Nothing, Nothing ]
        , test "once, not again with every message" <|
            \_ -> page |> Zone.told (Just Nothing) |> sent |> said |> Expect.equal Nothing
        , test "not by a tab nobody looks at, nor a browser that says none" <|
            \_ ->
                [ Zone.start { zone = "Europe/Lisbon", at = 0, hidden = True } |> Zone.told (Just Nothing)
                , Zone.start { zone = "", at = 0, hidden = False } |> Zone.told (Just Nothing)
                , Zone.start { zone = "Europe/Lisbon", at = 0, hidden = True } |> Zone.told (Just Nothing) |> Zone.looked { zone = "Europe/Lisbon", at = 5 } Nothing
                ]
                    |> List.map said
                    |> Expect.equal [ Nothing, Nothing, Just "Europe/Lisbon" ]
        , test "again when come back to after another device said its own, or from another place; not within ten minutes" <|
            \_ ->
                let
                    once =
                        page |> Zone.told (Just Nothing) |> sent
                in
                [ once |> Zone.looked { zone = "Europe/Lisbon", at = minutes 9 } (Just (Just "Asia/Tokyo"))
                , once |> Zone.looked { zone = "Europe/Lisbon", at = minutes 10 } (Just (Just "Asia/Tokyo"))
                , once |> Zone.looked { zone = "America/New_York", at = minutes 60 } Nothing
                , once |> Zone.looked { zone = "Europe/Lisbon", at = minutes 60 } (Just (Just "Europe/Lisbon"))
                ]
                    |> List.map said
                    |> Expect.equal [ Nothing, Just "Europe/Lisbon", Just "America/New_York", Nothing ]
        , test "somebody else signed in on it is said at once" <|
            \_ -> page |> Zone.told (Just Nothing) |> sent |> Zone.told Nothing |> Zone.told (Just Nothing) |> said |> Expect.equal (Just "Europe/Lisbon")
        ]
