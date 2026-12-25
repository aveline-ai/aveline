module NewsTest exposing (suite)

{-| What there is to read in the reader's other workspaces (`News`): when
it is asked for, what an answer changes, what a row and the switcher say.
-}

import Expect
import Fuzz
import News exposing (Effect(..), Event(..), News)
import Test exposing (Test, describe, fuzz, fuzz2, fuzz3, test)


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
        Ask _ _ ->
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

                Ask number _ ->
                    go (News.step (Answered number answer) news) left (n + 1)

                NoEffect ->
                    n
    in
    go (after [ At (at (Just "here")) ]) ms 0


{-| The asks a page makes in so many ms, each with its moment and the
workspaces it names, as these events come at theirs: an answer takes a tenth
of a second and is what the server says to the ask sent at that moment.
-}
asked : Int -> (Int -> List String -> Maybe (List ( String, Maybe Int ))) -> List ( Int, Event ) -> ( List ( Int, List String ), News )
asked =
    askedBy "ann"


askedBy : String -> Int -> (Int -> List String -> Maybe (List ( String, Maybe Int ))) -> List ( Int, Event ) -> ( List ( Int, List String ), News )
askedBy who until server events =
    let
        go now news timer flight coming sent =
            let
                at_ =
                    List.filterMap identity [ Maybe.map Tuple.first timer, Maybe.map Tuple.first flight, List.head coming |> Maybe.map Tuple.first ]
                        |> List.minimum
                        |> Maybe.withDefault (until + 1)

                after_ event timer_ flight_ coming_ =
                    case News.step event news of
                        ( next, Wait n ms ) ->
                            go at_ next (Just ( at_ + ms, n )) flight_ coming_ sent

                        ( next, Ask n names ) ->
                            go at_ next timer_ (Just ( at_ + 100, ( n, server at_ names ) )) coming_ (( at_, names ) :: sent)

                        ( next, NoEffect ) ->
                            go at_ next timer_ flight_ coming_ sent
            in
            if at_ > until then
                ( List.reverse sent, news )

            else
                case ( coming, flight, timer ) of
                    ( ( t, event ) :: rest, _, _ ) ->
                        if t == at_ then
                            after_ event timer flight rest

                        else
                            later at_ after_ timer flight coming

                    _ ->
                        later at_ after_ timer flight coming

        later at_ after_ timer flight coming =
            case ( flight, timer ) of
                ( Just ( t, ( n, answer ) ), _ ) ->
                    if t == at_ then
                        after_ (Answered n answer) timer Nothing coming

                    else
                        Maybe.map (\( _, n_ ) -> after_ (Due n_) Nothing flight coming) timer |> Maybe.withDefault ( [], News.start { hidden = False } )

                ( Nothing, Just ( _, n ) ) ->
                    after_ (Due n) Nothing Nothing coming

                ( Nothing, Nothing ) ->
                    ( [], News.start { hidden = False } )
    in
    go 0 (News.start { hidden = False }) Nothing Nothing (( 0, At { who = Just who, here = Just "here", others = True } ) :: events) []


{-| A server that counts whatever it is asked to: the number is how many of
these nudges had come by then, all of "oskol".
-}
counts : List Int -> Int -> List String -> Maybe (List ( String, Maybe Int ))
counts nudges now names =
    [ ( "here", Just 0 ), ( "oskol", Just (List.length (List.filter (\t -> t <= now) nudges)) ), ( "quiet", Just 0 ) ]
        |> List.filter (\( slug, _ ) -> List.isEmpty names || List.member slug names)
        |> Just


suite : Test
suite =
    describe "News"
        [ describe "going back and forth between workspaces"
            (let
                hops n =
                    List.range 1 n
                        |> List.map
                            (\i ->
                                At
                                    (at
                                        (Just
                                            (if modBy 2 i == 1 then
                                                "oskol"

                                             else
                                                "here"
                                            )
                                        )
                                    )
                            )

                asksIn events =
                    List.foldl (\event ( news, n ) -> News.step event news |> Tuple.mapSecond (\said -> n + boolToInt (asks said))) ( News.start { hidden = False }, 0 ) events
                        |> Tuple.second

                boolToInt b =
                    if b then
                        1

                    else
                        0
             in
             [ test "a hop while the last answer is cooling asks nothing, and starts no timer: the one that runs is kept" <|
                \_ -> effect (told ++ hops 1) |> Expect.equal NoEffect
             , test "twenty-five hops in the pause ask nothing; the pause over, all are asked about, once" <|
                \_ ->
                    ( asksIn (told ++ hops 25), effect (told ++ hops 25 ++ [ Due 3 ]) )
                        |> Expect.equal ( 1, Ask 28 [] )
             , test "a minute of hops, an answer after each ask: seven asks at the most, not one a hop" <|
                \_ ->
                    -- Each round: the pause ends (its timer), all are asked
                    -- about and answered, and twenty-five more hops.
                    let
                        round ( news, n ) =
                            let
                                ( due, said ) =
                                    News.step (Due news.timer) news

                                ( answered, _ ) =
                                    case said of
                                        Ask number _ ->
                                            News.step (Answered number (counted 0 3 0)) due

                                        _ ->
                                            ( due, NoEffect )

                                hopped =
                                    List.foldl (\event ( next, more ) -> News.step event next |> Tuple.mapSecond (\e -> more + boolToInt (asks e))) ( answered, 0 ) (hops 25)
                            in
                            ( Tuple.first hopped, n + boolToInt (asks said) + Tuple.second hopped )
                    in
                    List.foldl (\_ -> round) ( after (told ++ hops 25) |> Tuple.first, 0 ) (List.range 1 6)
                        |> Tuple.second
                        |> Expect.equal 6
             , test "the hop is still known: the workspace come to says nothing of itself, the one left says what its bell did" <|
                \_ -> says (told ++ [ Left "here" 5, At (at (Just "oskol")) ]) |> Expect.equal [ 5, 0, 0 ]
             , test "a nudge between hops is asked about after a moment, by name or with the rest" <|
                \_ ->
                    case effect (told ++ hops 3 ++ [ Nudged [ "quiet" ] ]) of
                        Wait _ ms ->
                            ms |> Expect.equal (News.settle (Just "ann"))

                        other ->
                            Expect.fail (Debug.toString other)
             , test "a hop when nothing is cooling (the long wait): asked a second after, as a page come to is" <|
                \_ ->
                    case effect (told ++ [ Due 3, At (at (Just "oskol")) ]) of
                        Wait _ ms ->
                            ms |> Expect.equal News.soon

                        other ->
                            Expect.fail (Debug.toString other)
             , test "a hop goes through a moment at no workspace (the page is changed): the pause's timer still runs, and is kept" <|
                \_ -> effect (told ++ [ At (at Nothing), At (at (Just "oskol")) ]) |> Expect.equal NoEffect
             , test "and its ask comes when the pause is over" <|
                \_ -> effect (told ++ [ At (at Nothing), At (at (Just "oskol")), Due 3 ]) |> asks |> Expect.equal True
             , test "the pause over while at none (home), nothing was asked: come to a workspace, it is asked a second after" <|
                \_ ->
                    case effect (told ++ [ At (at Nothing), Due 3, At (at (Just "oskol")) ]) of
                        Wait _ ms ->
                            ms |> Expect.equal News.soon

                        other ->
                            Expect.fail (Debug.toString other)
             , test "another reader is asked about a second after, whatever was cooling" <|
                \_ ->
                    case effect (told ++ [ At { who = Just "bo", here = Just "here", others = True } ]) of
                        Wait _ ms ->
                            ms |> Expect.equal News.soon

                        other ->
                            Expect.fail (Debug.toString other)
             ]
            )
        , describe "an ask refused as one too many in the minute (429)"
            [ test "it is not a failure: the wait is the minute it names, not the one that doubles" <|
                \_ ->
                    let
                        ( news, said ) =
                            after (told ++ [ At (at (Just "oskol")), Due 3, Limited 5 ])
                    in
                    ( news.failed, said ) |> Expect.equal ( 0, Wait news.timer (News.limitedFor (Just "ann")) )
            , test "five in a row leave the next ask a minute away, not half an hour" <|
                \_ ->
                    let
                        refused ( news, _ ) =
                            let
                                ( due, said ) =
                                    News.step (Due news.timer) news
                            in
                            case said of
                                Ask number _ ->
                                    News.step (Limited number) due

                                _ ->
                                    ( due, said )

                        ( last, effectOfLast ) =
                            List.foldl (\_ -> refused) (after (told ++ [ At (at (Just "oskol")) ])) (List.range 1 5)
                    in
                    ( last.failed, effectOfLast ) |> Expect.equal ( 0, Wait last.timer (News.limitedFor (Just "ann")) )
            , test "the minute over, all are asked about; answered, the ordinary pause follows" <|
                \_ ->
                    let
                        ( limited, _ ) =
                            after (told ++ [ At (at (Just "oskol")), Due 3, Limited 5 ])

                        ( asking, said ) =
                            News.step (Due limited.timer) limited
                    in
                    case said of
                        Ask number names ->
                            ( names, News.step (Answered number (counted 0 3 0)) asking |> Tuple.second )
                                |> Expect.equal ( [], Wait (asking.timer + 1) (News.gap { who = Just "ann", failed = 0 }) )

                        other ->
                            Expect.fail (Debug.toString other)
            , test "a nudge met by a refusal is not lost: it is in the ask after the minute" <|
                \_ ->
                    let
                        ( limited, _ ) =
                            after (told ++ [ Nudged [ "quiet" ], Due 4, Limited 6 ])
                    in
                    News.step (Due limited.timer) limited |> Tuple.second |> asks |> Expect.equal True
            , test "hops during the minute do not cut it short" <|
                \_ -> effect (told ++ [ At (at (Just "oskol")), Due 3, Limited 5, At (at (Just "here")), At (at (Just "oskol")) ]) |> Expect.equal NoEffect
            ]
        , describe "who the reader is, asked again for a workspace missed"
            [ test "answered: what was missed stays so, and is not asked for again" <|
                \_ -> News.reasked True [ "quay" ] |> Expect.equal [ "quay" ]
            , test "not answered: nothing is missed, so the next answer without the workspace finds it anew" <|
                \_ ->
                    News.reasked False [ "quay" ]
                        |> Expect.all [ Expect.equal [], News.missed [] [ "acme" ] [ "acme", "quay" ] >> Expect.equal [ "quay" ] ]
            ]
        , describe "a workspace left elsewhere"
            [ test "an answer about them all that leaves one out: it is missing" <|
                \_ -> News.missing [] [ "acme", "oskol" ] [ "acme", "oskol", "quay" ] |> Expect.equal [ "quay" ]
            , test "an answer about some says nothing of the others" <|
                \_ -> News.missing [ "oskol" ] [ "oskol" ] [ "acme", "oskol", "quay" ] |> Expect.equal []
            , test "one asked about by name and left out is missing" <|
                \_ -> News.missing [ "oskol", "quay" ] [ "oskol" ] [ "acme", "oskol", "quay" ] |> Expect.equal [ "quay" ]
            , test "an answer about some others leaves one missed before as missed: the next about them all does not find it anew" <|
                \_ ->
                    [ "quay" ]
                        |> News.missed [ "oskol" ] [ "oskol" ] [ "acme", "oskol", "quay" ]
                        |> Expect.all [ Expect.equal [ "quay" ], News.missed [] [ "acme", "oskol" ] [ "acme", "oskol", "quay" ] >> Expect.equal [ "quay" ] ]
            , test "one missed before and answered now is missed no longer; one no longer the reader's is dropped" <|
                \_ ->
                    ( News.missed [ "quay" ] [ "quay" ] [ "acme", "quay" ] [ "quay" ], News.missed [ "acme" ] [ "acme" ] [ "acme" ] [ "quay" ] )
                        |> Expect.equal ( [], [] )
            , test "the socket begins to listen after the first ask has gone: all are asked about once more (what came between was not heard), and a nudge after that asks by name" <|
                \_ ->
                    let
                        asksOf events =
                            List.foldl (\event ( news, effects ) -> News.step event news |> Tuple.mapSecond (\said -> effects ++ [ said ])) ( News.start { hidden = False }, [] ) events
                                |> Tuple.second
                                |> List.filterMap
                                    (\said ->
                                        case said of
                                            News.Ask _ slugs ->
                                                Just slugs

                                            _ ->
                                                Nothing
                                    )

                        arrived =
                            News.At { who = Just "bo", here = Just "own", others = True }
                    in
                    ( asksOf [ arrived, News.Nudged [], News.Due 1, News.Answered 2 (Just [ ( "own", Just 0 ), ( "team", Just 0 ) ]), News.Nudged [ "team" ], News.Due 4 ]
                    , asksOf [ arrived, News.Due 1, News.Answered 2 (Just [ ( "own", Just 0 ), ( "team", Just 0 ) ]), News.Nudged [], News.Due 4, News.Answered 5 (Just [ ( "own", Just 0 ), ( "team", Just 0 ) ]), News.Nudged [ "team" ], News.Due 7 ]
                    )
                        |> Expect.equal ( [ [], [ "team" ] ], [ [], [], [ "team" ] ] )
            , test "all named: none missing" <|
                \_ -> News.missing [] [ "acme", "oskol" ] [ "acme", "oskol" ] |> Expect.equal []
            ]
        , describe "when it is asked for"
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
            , test "every workspace uncounted: asked again in some eight seconds, then seldomer; some counted, at the usual time" <|
                \_ ->
                    let
                        busy _ _ =
                            Just [ ( "here", Nothing ), ( "oskol", Nothing ) ]

                        ( sent, _ ) =
                            asked 85000 busy []
                    in
                    Expect.all
                        [ \_ -> List.map2 (\( a, _ ) ( b, _ ) -> (b - a) // 8000) sent (List.drop 1 sent) |> Expect.equal [ 1, 2, 4 ]
                        , \_ -> List.all (Tuple.second >> List.isEmpty) sent |> Expect.equal True
                        , \_ -> asked 59000 (\_ _ -> Just [ ( "here", Just 1 ), ( "oskol", Nothing ) ]) [] |> Tuple.first |> List.length |> Expect.equal 1
                        ]
                        ()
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
        , describe "the server says where to look"
            [ test "asked within three seconds: after a quiet while for all, just after an answer for that workspace alone" <|
                \_ ->
                    let
                        sent t =
                            asked (t + 5000) (counts [ t ]) [ ( t, Nudged [ "oskol" ] ) ]
                                |> Tuple.mapBoth (List.drop 1 >> List.map (Tuple.mapFirst (\at_ -> at_ > t && at_ <= t + 3000))) (\news -> News.unread news "oskol")
                    in
                    ( sent 30000, sent 3000 ) |> Expect.equal ( ( [ ( True, [] ) ], 1 ), ( [ ( True, [ "oskol" ] ) ], 1 ) )
            , test "one a second for ten minutes: ten asks a minute at most and then eight, the last after the last, every sixth for all" <|
                \_ ->
                    let
                        times =
                            List.range 1 600 |> List.map ((*) 1000)

                        ( sent, news ) =
                            asked 620000 (counts times) (List.map (\t -> ( t, Nudged [ "oskol" ] )) times)

                        inMinute m =
                            List.filter (\( t, _ ) -> t // 60000 == m) sent |> List.length
                    in
                    Expect.all
                        [ \_ -> inMinute 0 |> Expect.atMost 10
                        , \_ -> List.range 1 10 |> List.map inMinute |> List.maximum |> Maybe.withDefault 0 |> Expect.atMost 8
                        , \_ -> News.unread news "oskol" |> Expect.equal 600
                        , \_ -> List.filter (Tuple.second >> List.isEmpty) sent |> List.length |> Expect.atLeast 11
                        ]
                        ()
            , test "one come while the ask is on its way is asked about after it" <|
                \_ ->
                    asked 45000 (counts [ 30000, 33050 ]) [ ( 30000, Nudged [ "oskol" ] ), ( 30000 + News.settle (Just "ann") + 50, Nudged [ "oskol" ] ) ]
                        |> Tuple.first
                        |> List.length
                        |> Expect.equal 3
            , test "the workspace on screen: its bell says it, nothing is asked; left, its nudges are no more" <|
                \_ -> asked 50000 (counts []) [ ( 30000, Nudged [ "here" ] ) ] |> Tuple.first |> Expect.equal [ ( 1000, [] ) ]
            , test "hidden: nothing is asked; seen again, all at once, and that answers the nudge" <|
                \_ ->
                    asked 50000 (counts [ 20000 ]) [ ( 10000, Looked False ), ( 20000, Nudged [ "oskol" ] ), ( 40000, Looked True ) ]
                        |> Tuple.mapSecond (\news -> News.unread news "oskol")
                        |> Expect.equal ( [ ( 1000, [] ), ( 40000, [] ) ], 1 )
            , test "it began to listen only now: all are asked about, or the page's first ask is that" <|
                \_ ->
                    [ asked 35000 (counts []) [ ( 30000, Nudged [] ) ], asked 20000 (counts []) [ ( 300, Nudged [] ) ] ]
                        |> List.map (Tuple.first >> List.map Tuple.second)
                        |> Expect.equal [ [ [], [] ], [ [] ] ]
            , test "so it is just after an answer: at once, not a minute later" <|
                \_ -> asked 20000 (counts []) [ ( 3000, Nudged [] ) ] |> Tuple.first |> List.map Tuple.second |> Expect.equal [ [], [] ]
            , test "and while an ask is on its way: all are asked about after it" <|
                \_ -> asked 20000 (counts []) [ ( 1050, Nudged [] ) ] |> Tuple.first |> List.map Tuple.second |> Expect.equal [ [], [] ]
            , test "news just after an answer, and read at once: both within three seconds; a third waits; after a quiet minute as before" <|
                \_ ->
                    let
                        times =
                            [ 3000, 8000, 13000, 120000, 125000 ]

                        sent =
                            asked 135000 (counts times) (List.map (\t -> ( t, Nudged [ "oskol" ] )) times) |> Tuple.first

                        prompt t =
                            List.any (\( at_, _ ) -> at_ > t && at_ <= t + 3000) sent
                    in
                    List.map prompt times |> Expect.equal [ True, True, False, True, True ]
            , test "one nudge, not counted the first time: that workspace is asked about again after the pause" <|
                \_ ->
                    let
                        server now names =
                            if now > 3000 && now < 8000 then
                                Just [ ( "oskol", Nothing ) ]

                            else
                                counts [ 3000 ] now names
                    in
                    asked 20000 server [ ( 3000, Nudged [ "oskol" ] ) ]
                        |> Tuple.mapBoth (List.map Tuple.second) (\news -> News.unread news "oskol")
                        |> Expect.equal ( [ [], [ "oskol" ], [ "oskol" ] ], 1 )
            , fuzz3 (Fuzz.listOfLengthBetween 0 60 (Fuzz.intRange 500 75000)) (Fuzz.intRange 0 400000) Fuzz.string "a change whose hint was missed is shown within a minute and a half, whatever other workspaces say" <|
                \gaps missed who ->
                    let
                        nudges =
                            List.foldl (\ms times -> (ms + (List.head times |> Maybe.withDefault 0)) :: times) [] gaps |> List.reverse

                        server now names =
                            [ ( "here", Just 0 )
                            , ( "oskol", Just 1 )
                            , ( "quiet"
                              , Just
                                    (if now >= missed then
                                        1

                                     else
                                        0
                                    )
                              )
                            ]
                                |> List.filter (\( slug, _ ) -> List.isEmpty names || List.member slug names)
                                |> Just
                    in
                    askedBy who (missed + 90000) server (List.map (\t -> ( t, Nudged [ "oskol" ] )) nudges)
                        |> Tuple.second
                        |> (\news -> News.unread news "quiet")
                        |> Expect.equal 1
            , fuzz2 (Fuzz.listOfLengthBetween 0 80 (Fuzz.intRange 100 30000)) Fuzz.string "ten asks in a minute at most, whatever is said: two pages stay under the door's twenty" <|
                \gaps who ->
                    let
                        nudges =
                            List.foldl (\ms times -> (ms + (List.head times |> Maybe.withDefault 0)) :: times) [] gaps |> List.reverse

                        sent =
                            askedBy who 600000 (counts nudges) (List.map (\t -> ( t, Nudged [ "oskol" ] )) nudges) |> Tuple.first |> List.map Tuple.first
                    in
                    List.map (\t -> List.filter (\other -> other >= t && other < t + 60000) sent |> List.length) sent
                        |> List.maximum
                        |> Maybe.withDefault 0
                        |> Expect.atMost 10
            , test "the longest a missed hint takes, at the slowest reader's pause: one to eight asks as late as they can be, then quiet" <|
                \_ ->
                    let
                        -- The most a reader's own moment adds is 2499 ms.
                        who =
                            "vag"

                        pause =
                            10499

                        -- Just before the pause ends, so each of the two
                        -- quick ones waits the reader's moment as well; the
                        -- rest are asked about as it ends.
                        nudges =
                            [ 1100 + pause - 1, 1200 + 2 * pause + News.settle (Just who) - 2 ]
                                ++ List.map (\n -> 1310 + 2 * News.settle (Just who) + 2 * pause + n * (pause + 100)) (List.range 0 5)

                        server now names =
                            [ ( "oskol", Just 0 )
                            , ( "quiet"
                              , Just
                                    (if now > 1000 then
                                        1

                                     else
                                        0
                                    )
                              )
                            ]
                                |> List.filter (\( slug, _ ) -> List.isEmpty names || List.member slug names)
                                |> Just

                        shown many =
                            askedBy who 91001 server (List.take many nudges |> List.map (\t -> ( t, Nudged [ "oskol" ] )))
                                |> Tuple.second
                                |> (\news -> News.unread news "quiet")
                    in
                    ( News.settle (Just who), List.map shown (List.range 1 8) ) |> Expect.equal ( 2999, List.repeat 8 1 )
            , test "an ask for all that failed is made good by the next, whatever it was for" <|
                \_ ->
                    let
                        server now names =
                            if now == 1000 then
                                Nothing

                            else
                                counts [] now names
                    in
                    [ 1050, 5000 ]
                        |> List.map (\t -> asked 15000 server [ ( t, Nudged [ "oskol" ] ) ] |> Tuple.first |> List.map Tuple.second)
                        |> Expect.equal [ [ [], [] ], [ [], [] ] ]
            , test "an answer to some leaves the others as they were, and drops one the reader is no longer in" <|
                \_ ->
                    let
                        nudged =
                            told ++ [ Nudged [ "oskol" ], Due 4 ]
                    in
                    [ nudged ++ [ Answered 4 (Just [ ( "oskol", Just 7 ) ]) ]
                    , told ++ [ Nudged [ "quiet" ], Due 4, Answered 4 (Just [ ( "quiet", Just 1 ) ]) ]
                    , nudged ++ [ Answered 4 (Just []) ]
                    ]
                        |> List.map says
                        |> Expect.equal [ [ 0, 7, 0 ], [ 0, 3, 1 ], [ 0, 0, 0 ] ]
            , test "refused or not counted in a busy stretch: the nudge stands, the pauses grow to about a minute, and it is fetched" <|
                \_ ->
                    let
                        times =
                            List.range 1 300 |> List.map ((*) 1000)

                        well now names =
                            if now > 5000 && now < 200000 then
                                if modBy 2 (now // 10000) == 0 then
                                    Nothing

                                else
                                    counts times now names |> Maybe.map (List.map (Tuple.mapSecond (always Nothing)))

                            else
                                counts times now names

                        ( sent, news ) =
                            asked 400000 well (List.map (\t -> ( t, Nudged [ "oskol" ] )) times)

                        during =
                            List.filter (\( t, _ ) -> t > 5000 && t < 200000) sent |> List.length
                    in
                    Expect.all [ \_ -> Expect.atMost 7 during, \_ -> News.unread news "oskol" |> Expect.equal 300 ] ()
            , fuzz (Fuzz.listOfLengthBetween 0 40 (Fuzz.pair (Fuzz.intRange 0 120000) (Fuzz.oneOfValues [ Nudged [ "oskol" ], Nudged [], MenuOpened, Looked False, Looked True, Nudged [ "here" ] ])))
                "whatever comes when, the number in the end is the last nudge's"
              <|
                \random ->
                    let
                        events =
                            List.sortBy Tuple.first random ++ [ ( 120001, Looked True ) ]

                        nudges =
                            List.filterMap
                                (\( t, event ) ->
                                    if event == Nudged [ "oskol" ] then
                                        Just t

                                    else
                                        Nothing
                                )
                                events
                    in
                    asked 135000 (counts nudges) events |> Tuple.second |> (\news -> News.unread news "oskol") |> Expect.equal (List.length nudges)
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
                                    ( next, Ask number _ ) ->
                                        ( next, sent ++ [ number ], max most (List.length sent + 1) )

                                    ( next, _ ) ->
                                        ( next, sent, most )

                    ( mixed, pending, atOnce ) =
                        List.foldl play (after [ At (at (Just "c")) ] |> (\( news, _ ) -> ( news, [], 0 ))) (events ++ [ Land ])

                    ( ready, last ) =
                        run [ Looked False, At (at (Just "d")), Looked True ] mixed
                in
                case ( pending, last ) of
                    ( [], Ask number _ ) ->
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
            , Fuzz.map (Nudged >> Do) (Fuzz.oneOfValues [ [], [ "a" ], [ "a", "b" ], [ "gone" ] ])
            , Fuzz.map2 (\slug n -> Do (Left slug n)) (Fuzz.oneOfValues [ "a", "b", "gone" ]) (Fuzz.intRange 0 3)
            ]
        )
