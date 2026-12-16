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
    [ At (at (Just "here")), Due 1, Answered 2 (Just [ ( "here", 5 ), ( "oskol", 3 ), ( "quiet", 0 ) ]) ]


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
alone : Maybe (List ( String, Int )) -> Int -> Int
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
            , test "an answer asked for before the switch does not undo what the bell said" <|
                \_ ->
                    says (told ++ [ MenuOpened, Left "here" 0, At (at (Just "oskol")), Answered 3 (Just [ ( "here", 5 ), ( "oskol", 3 ), ( "quiet", 1 ) ]) ])
                        |> Expect.equal [ 0, 0, 1 ]
            , test "nor puts off the ask of the new page" <|
                \_ ->
                    let
                        ( _, landed ) =
                            after (told ++ [ MenuOpened, At (at (Just "oskol")), Answered 3 (Just []) ])
                    in
                    landed |> Expect.equal NoEffect
            , test "one asked for after it is the newer" <|
                \_ -> says (told ++ [ Left "here" 2, At (at (Just "oskol")), MenuOpened, Answered 4 (Just [ ( "here", 1 ) ]) ]) |> Expect.equal [ 1, 0, 0 ]
            , test "two answers, the older one last" <|
                \_ ->
                    says (told ++ [ MenuOpened, At (at (Just "quiet")), MenuOpened, Answered 4 (Just [ ( "oskol", 1 ) ]), Answered 3 (Just [ ( "oskol", 9 ) ]) ])
                        |> Expect.equal [ 5, 1, 0 ]
            , test "a workspace that could not be counted, and an ask that failed, change nothing" <|
                \_ ->
                    [ told ++ [ MenuOpened, Answered 3 (Just [ ( "quiet", 1 ) ]) ], told ++ [ MenuOpened, Answered 3 Nothing ] ]
                        |> List.map says
                        |> Expect.equal [ [ 0, 3, 1 ], [ 0, 3, 0 ] ]
            , test "somebody else signs in: nothing of the one before, nor of their ask still on its way" <|
                \_ ->
                    let
                        bo =
                            { who = Just "bo", here = Just "x", others = True }
                    in
                    [ told ++ [ At bo ], told ++ [ MenuOpened, At bo, Answered 3 (Just [ ( "oskol", 9 ) ]) ] ]
                        |> List.map says
                        |> Expect.equal [ [ 0, 0, 0 ], [ 0, 0, 0 ] ]
            ]
        , fuzz moves "whatever comes first, the last ask's answer is what is shown" <|
            \events ->
                let
                    -- Every answer but the last says 99.
                    play event ( news, sent ) =
                        case event of
                            Land n ->
                                case List.drop (modBy (max 1 (List.length sent)) n) sent |> List.head of
                                    Just number ->
                                        ( News.step (Answered number (Just [ ( "a", 99 ), ( "b", 99 ) ])) news |> Tuple.first, List.filter ((/=) number) sent )

                                    Nothing ->
                                        ( news, sent )

                            Do it ->
                                case News.step it news of
                                    ( next, Ask number ) ->
                                        ( next, sent ++ [ number ] )

                                    ( next, _ ) ->
                                        ( next, sent )

                    ( mixed, pending ) =
                        List.foldl play (after [ At (at (Just "c")) ] |> (\( news, _ ) -> ( news, [] ))) events

                    ( ready, last ) =
                        -- (the page moved, so nothing of before is waited for)
                        run [ Looked False, At (at (Just "d")), Looked True ] mixed
                in
                case last of
                    Ask number ->
                        List.foldl (\old news -> News.step (Answered old (Just [ ( "a", 99 ), ( "b", 99 ) ])) news |> Tuple.first)
                            (News.step (Answered number (Just [ ( "a", 1 ), ( "b", 2 ) ])) ready |> Tuple.first)
                            pending
                            |> (\news -> List.map (News.unread news) [ "a", "b" ])
                            |> Expect.equal [ 1, 2 ]

                    _ ->
                        Expect.fail "asks as the tab is seen again"
        ]


type Move
    = Do Event
    | Land Int


moves : Fuzz.Fuzzer (List Move)
moves =
    Fuzz.listOfLengthBetween 0
        25
        (Fuzz.oneOf
            [ Fuzz.map Land (Fuzz.intRange 0 5)
            , Fuzz.constant (Do MenuOpened)
            , Fuzz.map (Looked >> Do) Fuzz.bool
            , Fuzz.map (Due >> Do) (Fuzz.intRange 1 12)
            , Fuzz.map (\here -> Do (At (at here))) (Fuzz.oneOfValues [ Just "a", Just "b", Just "c", Nothing ])
            , Fuzz.map2 (\slug n -> Do (Left slug n)) (Fuzz.oneOfValues [ "a", "b" ]) (Fuzz.intRange 0 3)
            ]
        )
