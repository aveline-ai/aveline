module NewsTest exposing (suite)

{-| What there is to read in the reader's other workspaces (`News`): when
it is asked for, what an answer changes, what a row and the switcher say.
-}

import Expect
import Fuzz
import News exposing (Effect(..), Event(..), News)
import Test exposing (Test, describe, fuzz, test)


at : Maybe String -> News.Where
at here =
    { who = Just "ann", here = here, others = True }


run : List Event -> News -> ( News, Effect )
run events news =
    List.foldl (\event ( next, _ ) -> News.step event next) ( news, NoEffect ) events


after : List Event -> ( News, Effect )
after events =
    run events (News.start { hidden = False })


effect : List Event -> Effect
effect =
    after >> Tuple.second


{-| In "here", asked once and answered: "oskol" has 3, "quiet" none.
-}
told : List Event
told =
    [ At (at (Just "here")), Due 1, Answered 2 (counted 5 3 0) ]


{-| An answer that counted all three.
-}
counted : Int -> Int -> Int -> Maybe (List ( String, Maybe Int ))
counted here oskol quiet =
    Just [ ( "here", Just here ), ( "oskol", Just oskol ), ( "quiet", Just quiet ) ]


says : List Event -> List Int
says events =
    let
        ( news, _ ) =
            after events
    in
    List.map (News.unread news) [ "here", "oskol", "quiet" ]


asks : Effect -> Bool
asks e =
    case e of
        Ask _ ->
            True

        _ ->
            False


waits : Effect -> Maybe Int
waits e =
    case e of
        Wait _ ms ->
            Just ms

        _ ->
            Nothing


{-| How many asks a tab left alone for so many ms makes, each answered so.
-}
alone : Maybe (List ( String, Maybe Int )) -> Int -> Int
alone answer ms =
    let
        go ( news, next ) left n =
            case next of
                Wait timer wait ->
                    if wait > left then
                        n

                    else
                        go (News.step (Due timer) news) (left - wait) n

                Ask number ->
                    go (News.step (Answered number answer) news) left (n + 1)

                NoEffect ->
                    n
    in
    go (after [ At (at (Just "here")) ]) ms 0


suite : Test
suite =
    describe "News"
        [ describe "when it is asked for"
            [ test "a moment after a workspace is come to, not at once" <|
                \_ -> ( effect [ At (at (Just "here")) ] |> waits, effect [ At (at (Just "here")), Due 1 ] |> asks ) |> Expect.equal ( Just 1000, True )
            , test "never outside a workspace, signed out, or with no other to switch to" <|
                \_ ->
                    [ at Nothing, { who = Nothing, here = Just "here", others = True }, { who = Just "ann", here = Just "here", others = False } ]
                        |> List.concatMap (\w -> List.map (\events -> effect (At w :: events)) [ [], [ Due 1 ], [ MenuOpened ], [ Looked False, Looked True ] ])
                        |> List.filter ((/=) NoEffect)
                        |> Expect.equal []
            , test "as the switcher opens and as the tab is seen again, but not twice at once" <|
                \_ ->
                    [ told ++ [ MenuOpened ], told ++ [ Looked False, Looked True ], told ++ [ MenuOpened, MenuOpened ], told ++ [ MenuOpened, Looked True ] ]
                        |> List.map (effect >> asks)
                        |> Expect.equal [ True, True, False, False ]
            , test "nothing while hidden: the timers stop, an answer begins none, a tab opened behind asks nothing" <|
                \_ ->
                    [ effect (told ++ [ Looked False, Due 2, Due 3 ])
                    , effect (told ++ [ MenuOpened, Looked False, Answered 3 (Just []) ])
                    , News.start { hidden = True } |> run [ At (at (Just "here")), Due 1 ] |> Tuple.second
                    ]
                        |> Expect.equal [ NoEffect, NoEffect, NoEffect ]
            , test "about once a minute" <|
                \_ -> alone (Just []) (60 * 60000) |> Expect.all [ Expect.atMost 60, Expect.atLeast 50 ]
            , test "seldomer while it fails, and as before once it works" <|
                \_ ->
                    Expect.all
                        [ \_ -> alone Nothing (60 * 60000) |> Expect.atMost 7
                        , \_ -> List.map (\failed -> News.wait { who = Nothing, failed = failed } // 60000) [ 0, 1, 2, 3, 4, 5, 50 ] |> Expect.equal [ 1, 2, 4, 8, 16, 30, 30 ]
                        , \_ -> effect (told ++ [ MenuOpened, Answered 3 Nothing, MenuOpened, Answered 4 (Just []) ]) |> waits |> Expect.equal (effect told |> waits)
                        ]
                        ()
            , test "spread between readers, the same for one" <|
                \_ ->
                    List.map (\who -> News.wait { who = Just who, failed = 0 }) [ "ann", "bo", "ann" ]
                        |> (\all ->
                                case all of
                                    [ ann, bo, again ] ->
                                        ( ann /= bo, ann == again, List.all (\n -> n >= 60000 && n < 70000) all ) |> Expect.equal ( True, True, True )

                                    _ ->
                                        Expect.fail "three"
                           )
            , test "a timer of before, its place taken, is nothing" <|
                \_ -> effect (told ++ [ Due 1 ]) |> Expect.equal NoEffect
            , test "switched with an ask on its way: no second one, but the next soon after it lands, also if it failed" <|
                \_ ->
                    let
                        switched =
                            told ++ [ MenuOpened, At (at (Just "oskol")), Due 3, Due 4, MenuOpened, At (at (Just "quiet")), Due 5 ]
                    in
                    [ effect switched, effect (switched ++ [ Answered 3 (counted 5 3 0) ]), effect (switched ++ [ Answered 3 Nothing ]) ]
                        |> List.map waits
                        |> Expect.equal [ Nothing, Just 1000, Just 1000 ]
            ]
        , describe "what is shown"
            [ test "each other workspace's number; none of the one on screen" <|
                \_ -> says told |> Expect.equal [ 0, 3, 0 ]
            , test "the dot, when any other has something" <|
                \_ ->
                    let
                        ( news, _ ) =
                            after told
                    in
                    List.map (News.elsewhere news) [ [ "here", "quiet", "oskol" ], [ "here", "quiet" ], [] ] |> Expect.equal [ True, False, False ]
            , test "switched: the one left has what its bell said, the new one loses its badge" <|
                \_ -> says (told ++ [ Left "here" 2, At (at (Just "oskol")) ]) |> Expect.equal [ 2, 0, 0 ]
            , test "an answer asked for before the switch does not undo what the bell said, named or not" <|
                \_ ->
                    let
                        switch =
                            told ++ [ MenuOpened, Left "here" 2, At (at (Just "oskol")) ]
                    in
                    [ switch ++ [ Answered 3 (counted 5 3 1) ], switch ++ [ Answered 3 (Just [ ( "quiet", Just 1 ) ]) ], switch ++ [ Answered 3 (counted 5 3 1), Due 5, Answered 6 (counted 1 3 1) ] ]
                        |> List.map says
                        |> Expect.equal [ [ 2, 0, 1 ], [ 2, 0, 1 ], [ 1, 0, 1 ] ]
            , test "a workspace the reader is no longer in: its number goes, and the dot" <|
                \_ ->
                    let
                        ( news, _ ) =
                            after (told ++ [ MenuOpened, Answered 3 (Just [ ( "here", Just 5 ), ( "quiet", Just 0 ) ]) ])
                    in
                    ( News.unread news "oskol", News.elsewhere news [ "here", "oskol", "quiet" ] ) |> Expect.equal ( 0, False )
            , test "so does that of one left since, at the first answer asked for after" <|
                \_ ->
                    says (told ++ [ Left "here" 2, At (at (Just "oskol")), MenuOpened, Answered 5 (Just [ ( "oskol", Just 3 ) ]) ])
                        |> Expect.equal [ 0, 0, 0 ]
            , test "one that could not be counted keeps its number, as all do when an ask failed" <|
                \_ ->
                    [ Just [ ( "here", Nothing ), ( "oskol", Nothing ), ( "quiet", Just 1 ) ], Just [ ( "here", Nothing ), ( "oskol", Nothing ), ( "quiet", Nothing ) ], Nothing ]
                        |> List.map (\answer -> says (told ++ [ MenuOpened, Answered 3 answer ]))
                        |> Expect.equal [ [ 0, 3, 1 ], [ 0, 3, 0 ], [ 0, 3, 0 ] ]
            , test "nothing counted is no failure: the next ask is at its usual time" <|
                \_ -> effect (told ++ [ MenuOpened, Answered 3 (Just [ ( "oskol", Nothing ) ]) ]) |> waits |> Expect.equal (effect told |> waits)
            , test "a workspace joined while an ask was on its way is said by the next, a second later" <|
                \_ ->
                    let
                        joined =
                            told ++ [ MenuOpened, At (at (Just "quiet")), Answered 3 (Just [ ( "here", Just 5 ), ( "quiet", Just 0 ) ]) ]
                    in
                    ( effect joined |> waits, says (joined ++ [ Due 5, Answered 5 (counted 5 4 0) ]) ) |> Expect.equal ( Just 1000, [ 5, 4, 0 ] )
            , test "somebody else signs in: nothing of the one before, nor of their ask still on its way" <|
                \_ ->
                    let
                        bo =
                            { who = Just "bo", here = Just "x", others = True }
                    in
                    [ told ++ [ At bo ], told ++ [ MenuOpened, At bo, Answered 3 (counted 5 9 0) ] ]
                        |> List.map says
                        |> Expect.equal [ [ 0, 0, 0 ], [ 0, 0, 0 ] ]
            ]
        , fuzz moves "whatever comes first, one ask at a time, and the last one's answer is what is shown" <|
            \events ->
                let
                    -- Every answer but the last says 99, and names what the last does not.
                    play event ( news, sent, most ) =
                        case ( event, sent ) of
                            ( Land, number :: rest ) ->
                                ( News.step (Answered number (Just [ ( "a", Just 99 ), ( "b", Just 99 ), ( "gone", Just 99 ) ])) news |> Tuple.first, rest, most )

                            ( Land, [] ) ->
                                ( news, sent, most )

                            ( Do it, _ ) ->
                                case News.step it news of
                                    ( next, Ask number ) ->
                                        ( next, sent ++ [ number ], max most (List.length sent + 1) )

                                    ( next, _ ) ->
                                        ( next, sent, most )

                    ( mixed, pending, atOnce ) =
                        List.foldl play (after [ At (at (Just "c")) ] |> (\( news, _ ) -> ( news, [], 0 ))) (events ++ [ Land ])

                    ( ready, last ) =
                        run [ Looked False, At (at (Just "d")), Looked True ] mixed
                in
                case ( pending, last ) of
                    ( [], Ask number ) ->
                        News.step (Answered number (Just [ ( "a", Just 1 ), ( "b", Just 2 ) ])) ready
                            |> Tuple.first
                            |> (\news -> ( List.map (News.unread news) [ "a", "b", "gone" ], atOnce <= 1 ))
                            |> Expect.equal ( [ 1, 2, 0 ], True )

                    _ ->
                        Expect.fail "asks as the tab is seen again, nothing else on its way"
        ]


type Move
    = Do Event
    | Land


moves : Fuzz.Fuzzer (List Move)
moves =
    Fuzz.listOfLengthBetween 0
        25
        (Fuzz.oneOf
            [ Fuzz.constant Land
            , Fuzz.constant (Do MenuOpened)
            , Fuzz.map (Looked >> Do) Fuzz.bool
            , Fuzz.map (Due >> Do) (Fuzz.intRange 1 12)
            , Fuzz.map (\here -> Do (At (at here))) (Fuzz.oneOfValues [ Just "a", Just "b", Just "c", Nothing ])
            , Fuzz.map2 (\slug n -> Do (Left slug n)) (Fuzz.oneOfValues [ "a", "b", "gone" ]) (Fuzz.intRange 0 3)
            ]
        )
