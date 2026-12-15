module BoardTest exposing (suite)

{-| Moving a card on a docs board (docs/client.md, "Moving a card"): the
tags a move leaves, where a card lands, the hand's states, the moves not
answered, pages, the board again, and where the menu hangs.
-}

import Expect
import Fuzz
import Json.Decode as D
import Set
import Test exposing (Test, describe, fuzz, test)
import Workspace.Board as Board exposing (Board, Card, Desk, Hand(..), Rules, Sign(..))


suite : Test
suite =
    describe "Board"
        [ tags, landing, placing, hand, signs, unanswered, answers, outside, pages, again, outsideWrites, place ]


rules : Rules
rules =
    { scope = "ticket", sort = "recent", own = [] }


byTitle : Rules
byTitle =
    { rules | sort = "title" }


card : String -> List String -> Card
card slug on =
    { slug = slug, title = String.toUpper slug, tags = on, by = "Ann" }


{-| a and b to do (c in hand), nothing done.
-}
board : Board
board =
    { slug = "tickets"
    , columns =
        [ { tag = "ticket:todo", count = 2, docs = [ card "a" [ "ticket:todo", "web" ], card "b" [ "web", "ticket:todo" ] ], more = Nothing }
        , { tag = "ticket:doing", count = 1, docs = [ card "c" [ "ticket:doing" ] ], more = Nothing }
        , { tag = "ticket:done", count = 0, docs = [], more = Nothing }
        , { tag = "none", count = 1, docs = [ card "d" [ "web" ] ], more = Nothing }
        ]
    , inScope = 3
    }


{-| A board as its columns' counts and cards.
-}
layout : Board -> List String
layout b =
    List.map (\c -> String.fromInt c.count ++ " " ++ String.join "," (List.map .slug c.docs)) b.columns


move : String -> String -> Board -> Desk -> Desk
move slug to on d =
    Board.queue rules False (Board.shown rules d on) slug to d


sent : Desk -> Desk
sent d =
    { d | moves = Board.sendable d.moves |> Tuple.second }


each : List a -> (a -> Expect.Expectation) -> Expect.Expectation
each rows check =
    Expect.all (List.map (\row () -> check row) rows) ()


tags : Test
tags =
    test "a move replaces the scope's tag where it stood, adds it at the end, or takes it off; the others stay" <|
        \_ ->
            each
                [ ( "ticket:doing", [ "ticket:todo", "web" ], [ "ticket:doing", "web" ] )
                , ( "ticket:doing", [ "web", "ticket:todo", "area:ci" ], [ "web", "ticket:doing", "area:ci" ] )
                , ( "ticket:doing", [ "web" ], [ "web", "ticket:doing" ] )
                , ( "ticket:doing", [], [ "ticket:doing" ] )
                , ( "none", [ "web", "ticket:todo" ], [ "web" ] )
                , ( "none", [ "web" ], [ "web" ] )

                -- Another scope's, and a word alone, are not the scope's.
                , ( "ticket:doing", [ "tickets:todo", "ticket" ], [ "tickets:todo", "ticket", "ticket:doing" ] )
                ]
                (\( to, before, after ) -> Board.tagsAfter "ticket" to before |> Expect.equal after)


landing : Test
landing =
    test "a card lands on top by newest change, at the bottom by oldest, and among the titles by title" <|
        \_ ->
            each
                [ ( rules, "m", "m,b,p" )
                , ( { rules | sort = "oldest" }, "m", "b,p,m" )
                , ( byTitle, "a", "a,b,p" )
                , ( byTitle, "m", "b,m,p" )
                , ( byTitle, "z", "b,p,z" )
                ]
                (\( r, slug, order ) ->
                    Board.add r (card slug []) [ card "b" [], card "p" [] ]
                        |> List.map .slug
                        |> String.join ","
                        |> Expect.equal order
                )


placing : Test
placing =
    test "a move takes the card and its count along; made already, it changes nothing" <|
        \_ ->
            let
                once =
                    move "a" "ticket:doing" board Board.desk

                without =
                    { board | slug = "another", columns = List.map (\c -> { c | docs = List.filter (\d -> d.slug /= "a") c.docs }) board.columns }
            in
            Expect.all
                [ \_ -> Board.shown rules once board |> layout |> Expect.equal [ "1 b", "2 a,c", "0 ", "1 d" ]
                , \_ -> Board.shown rules once (Board.shown rules once board) |> layout |> Expect.equal [ "1 b", "2 a,c", "0 ", "1 d" ]
                , \_ ->
                    Board.shown rules once board
                        |> Board.columnOf "a"
                        |> Maybe.map (.docs >> List.map .tags)
                        |> Expect.equal (Just [ [ "ticket:doing", "web" ], [ "ticket:doing" ] ])
                , \_ -> move "c" "none" board Board.desk |> (\d -> Board.shown rules d board) |> layout |> Expect.equal [ "2 a,b", "0 ", "0 ", "2 c,d" ]

                -- Another view's board of the scope shows it too, when it has the card.
                , \_ -> Board.shown rules once { board | slug = "another" } |> layout |> Expect.equal [ "1 b", "2 a,c", "0 ", "1 d" ]
                , \_ -> Board.shown rules (move "a" "ticket:doing" board Board.desk) without |> layout |> Expect.equal (layout without)
                , \_ -> Board.shown { rules | scope = "area" } once { board | slug = "another" } |> layout |> Expect.equal (layout board)
                ]
                ()


hand : Test
hand =
    test "pressed, lifted, over, dropped: only a press lifts, and only a drop on another column moves" <|
        \_ ->
            let
                play =
                    List.foldl (\sign ( h, _ ) -> Board.hold board sign h) ( Still, Nothing )
            in
            each
                [ ( [], ( Still, Nothing ) )
                , ( [ Press "a" ], ( Pressed "a", Nothing ) )
                , ( [ Press "gone" ], ( Still, Nothing ) )
                , ( [ Press "a", Cancel ], ( Still, Nothing ) )
                , ( [ Press "a", Drop ], ( Still, Nothing ) )
                , ( [ Press "a", Over (Just "ticket:done") ], ( Pressed "a", Nothing ) )
                , ( [ Lift ], ( Still, Nothing ) )
                , ( [ Press "a", Lift ], ( Held "a" Nothing, Nothing ) )
                , ( [ Press "a", Lift, Lift ], ( Held "a" Nothing, Nothing ) )
                , ( [ Press "a", Lift, Over (Just "ticket:done") ], ( Held "a" (Just "ticket:done"), Nothing ) )
                , ( [ Press "a", Lift, Over (Just "ticket:gone") ], ( Held "a" Nothing, Nothing ) )
                , ( [ Press "a", Lift, Over (Just "ticket:done"), Drop ], ( Still, Just ( "a", "ticket:done" ) ) )
                , ( [ Press "a", Lift, Over (Just "ticket:done"), Over Nothing, Drop ], ( Still, Nothing ) )
                , ( [ Press "a", Lift, Over (Just "ticket:todo"), Drop ], ( Still, Nothing ) )
                , ( [ Press "a", Lift, Over (Just "ticket:done"), Cancel ], ( Still, Nothing ) )
                , ( [ Press "a", Lift, Over (Just "ticket:done"), Cancel, Drop ], ( Still, Nothing ) )
                , ( [ Press "a", Lift, Press "b" ], ( Pressed "b", Nothing ) )
                ]
                (\( signs_, after ) -> play signs_ |> Expect.equal after)


signs : Test
signs =
    test "the element's events read back" <|
        \_ ->
            each
                [ ( """{"is":"press","card":"a"}""", Just (Press "a") )
                , ( """{"is":"lift"}""", Just Lift )
                , ( """{"is":"over","column":"none"}""", Just (Over (Just "none")) )
                , ( """{"is":"over","column":null}""", Just (Over Nothing) )
                , ( """{"is":"drop"}""", Just Drop )
                , ( """{"is":"cancel"}""", Just Cancel )
                , ( """{"is":"press"}""", Nothing )
                , ( """{"is":"wave"}""", Nothing )
                ]
                (\( json, sign ) -> D.decodeString Board.signDecoder json |> Result.toMaybe |> Expect.equal sign)


unanswered : Test
unanswered =
    describe "moves not answered yet"
        [ test "a card has one at the server; the next waits, and goes straight to the last column asked for" <|
            \_ ->
                let
                    first =
                        sent (move "a" "ticket:doing" board Board.desk)

                    second =
                        move "a" "ticket:done" board first

                    third =
                        move "a" "none" board second
                in
                Expect.all
                    [ \_ -> Board.sendable (move "a" "ticket:doing" board Board.desk).moves |> Tuple.first |> List.map (\m -> ( m.from, m.to )) |> Expect.equal [ ( "ticket:todo", "ticket:doing" ) ]
                    , \_ -> Board.sendable second.moves |> Tuple.first |> Expect.equal []
                    , \_ -> List.map (\m -> ( m.from, m.to )) third.moves |> Expect.equal [ ( "ticket:todo", "ticket:doing" ), ( "ticket:doing", "none" ) ]
                    , \_ -> Board.shown rules third board |> layout |> Expect.equal [ "1 b", "1 c", "0 ", "2 a,d" ]

                    -- Back to where the first leaves it: nothing more to ask.
                    , \_ -> move "a" "ticket:doing" board third |> .moves |> List.length |> Expect.equal 1
                    ]
                    ()
        , test "several cards' go at once" <|
            \_ ->
                move "a" "ticket:doing" board Board.desk
                    |> move "b" "ticket:done" board
                    |> .moves
                    |> Board.sendable
                    |> Tuple.first
                    |> List.map (.card >> .slug)
                    |> Expect.equal [ "a", "b" ]
        , test "moved again on another view's board, it goes from where the first leaves it; a move in another scope is its own" <|
            \_ ->
                let
                    first =
                        sent (move "a" "ticket:doing" board Board.desk)

                    areas =
                        { board
                            | slug = "areas"
                            , columns =
                                [ { tag = "area:ci", count = 0, docs = [], more = Nothing }
                                , { tag = "none", count = 1, docs = [ card "a" [ "ticket:todo" ] ], more = Nothing }
                                ]
                        }

                    both =
                        move "a" "ticket:done" { board | slug = "another" } first
                            |> Board.queue { rules | scope = "area" } False areas "a" "area:ci"
                in
                Expect.all
                    [ \_ ->
                        List.map (\m -> ( m.from, m.to )) both.moves
                            |> Expect.equal [ ( "ticket:todo", "ticket:doing" ), ( "ticket:doing", "ticket:done" ), ( "none", "area:ci" ) ]
                    , \_ -> Board.fail "a" "No." both |> Tuple.second |> .moves |> List.map .to |> Expect.equal [ "area:ci" ]
                    ]
                    ()
        , test "nothing is asked for a card not here, a column not here, or the column it is in" <|
            \_ ->
                each [ ( "gone", "ticket:done" ), ( "a", "ticket:gone" ), ( "a", "ticket:todo" ) ]
                    (\( slug, to ) -> move slug to board Board.desk |> Expect.equal Board.desk)
        ]


answers : Test
answers =
    describe "the server's answer"
        [ test "confirmed, the move is the board's own, with the card as the server says it, and the card's next can go" <|
            \_ ->
                let
                    ( now, d ) =
                        sent (move "a" "ticket:doing" board Board.desk)
                            |> move "a" "ticket:done" board
                            |> Board.confirm rules { slug = "a", title = "Renamed", tags = [ "ticket:doing", "web" ], by = "Bo" } (Just board)
                in
                Expect.all
                    [ \_ -> Maybe.map layout now |> Expect.equal (Just [ "1 b", "2 a,c", "0 ", "1 d" ])
                    , \_ -> now |> Maybe.andThen (Board.columnOf "a") |> Maybe.andThen (.docs >> List.head) |> Maybe.map (\c -> ( c.title, c.by )) |> Expect.equal (Just ( "Renamed", "Bo" ))
                    , \_ -> Maybe.map (Board.shown rules d >> layout) now |> Expect.equal (Just [ "1 b", "1 c", "1 a", "1 d" ])
                    , \_ -> Board.sendable d.moves |> Tuple.first |> List.map (\m -> ( m.from, m.to )) |> Expect.equal [ ( "ticket:doing", "ticket:done" ) ]
                    ]
                    ()
        , test "failed, the card and its later moves are back where it was, another card's stay, the line says why, and the board is asked again" <|
            \_ ->
                let
                    ( byMenu, d ) =
                        sent (move "a" "ticket:doing" board Board.desk)
                            |> move "a" "ticket:done" board
                            |> move "b" "ticket:done" board
                            |> Board.fail "a" "Lost the connection."
                in
                Expect.all
                    [ \_ -> Board.shown rules d board |> layout |> Expect.equal [ "1 a", "1 c", "1 b", "1 d" ]
                    , \_ -> Maybe.map (\s -> ( s.title, s.words, s.loud )) d.said |> Expect.equal (Just ( "A", "was not moved. Lost the connection.", True ))
                    , \_ -> ( byMenu, d.stale ) |> Expect.equal ( False, True )
                    ]
                    ()
        , test "confirmed with another board up: it shows the move, and is asked for again" <|
            \_ ->
                sent (move "a" "ticket:doing" board Board.desk)
                    |> Board.confirm rules (card "a" []) (Just { board | slug = "another" })
                    |> (\( b, d ) -> ( Maybe.map layout b, d.stale ))
                    |> Expect.equal ( Just [ "1 b", "2 a,c", "0 ", "1 d" ], True )
        ]


outside : Test
outside =
    test "a view that asks for tags of the scope loses a doc put in any other column, and says so" <|
        \_ ->
            let
                open =
                    { rules | own = [ "web", "ticket:todo", "ticket:doing" ] }

                d =
                    Board.queue open False board "a" "ticket:done" Board.desk
            in
            Expect.all
                [ \_ ->
                    each [ ( open, "ticket:done", True ), ( open, "none", True ), ( open, "ticket:todo", False ), ( rules, "ticket:done", False ), ( { rules | own = [ "web", "area:ci" ] }, "none", False ) ]
                        (\( r, to, out ) -> Board.leaves r to |> Expect.equal out)
                , \_ -> Board.shown open d board |> layout |> Expect.equal [ "1 b", "1 c", "0 ", "1 d" ]
                , \_ -> Maybe.map (\s -> ( s.words, s.loud )) d.said |> Expect.equal (Just ( "is ticket:done now, so it left this view.", True ))
                , \_ -> Board.words open "ticket:done" |> Expect.equal "ticket:done, not in this view"
                ]
                ()


pages : Test
pages =
    test "the next page is asked from after what the server counted there, and what comes twice is kept once" <|
        \_ ->
            let
                first b =
                    List.head b.columns

                paging =
                    { board | columns = List.map (\c -> { c | count = c.count + 5, more = Just "2" }) board.columns }

                into =
                    move "c" "ticket:todo" paging Board.desk

                out =
                    move "a" "ticket:done" paging Board.desk
            in
            Expect.all
                [ \_ -> first paging |> Maybe.map (Board.pageFrom Board.desk) |> Expect.equal (Just 2)
                , \_ -> first paging |> Maybe.map (Board.pageFrom out) |> Expect.equal (Just 1)
                , \_ -> first (Board.shown rules into paging) |> Maybe.map (Board.pageFrom into) |> Expect.equal (Just 2)
                , \_ ->
                    Board.paged "ticket:todo" ( [ card "b" [], card "x" [] ], Just "4" ) paging
                        |> first
                        |> Maybe.map (\c -> ( List.map .slug c.docs, c.more ))
                        |> Expect.equal (Just ( [ "a", "b", "x" ], Just "4" ))
                ]
                ()


again : Test
again =
    test "the board is asked again as far as each column is shown: to its page's end when it is here whole" <|
        \_ ->
            each
                [ ( 0, False, [] )
                , ( 20, False, [] )
                , ( 20, True, [] )
                , ( 21, True, [ ( "t", 21 ) ] )
                , ( 21, False, [ ( "t", 70 ) ] )
                , ( 70, True, [ ( "t", 70 ) ] )
                , ( 70, False, [ ( "t", 70 ) ] )
                , ( 71, False, [ ( "t", 120 ) ] )
                ]
                (\( n, more, asked ) ->
                    Board.asFar { board | columns = [ column n (List.range 1 (n + fromBool more) |> List.map String.fromInt) ] }
                        |> Expect.equal asked
                )


fromBool : Bool -> Int
fromBool on =
    if on then
        1

    else
        0


{-| What the server says of a column, read to `n` docs.
-}
column : Int -> List String -> Board.Column
column n server =
    { tag = "t"
    , count = List.length server
    , docs = List.take n server |> List.map (\slug -> card slug [])
    , more =
        if List.length server > n then
            Just (String.fromInt n)

        else
            Nothing
    }


{-| What happens to a column: somebody adds a doc, deletes one, or writes
one so it goes to an end; the reader asks for More; the board is asked
again.
-}
type Outside
    = Add Int
    | Gone Int
    | Jump Int Bool
    | More
    | Again


outsideWrites : Test
outsideWrites =
    fuzz (Fuzz.pair (Fuzz.intRange 0 130) (Fuzz.listOfLengthBetween 1 40 event)) "whatever others wrote, a board asked again is the server's column from its top, none missing, gone or twice, More when there is more" <|
        \( n, events ) ->
            let
                first =
                    List.range 1 n |> List.map String.fromInt
            in
            List.foldl happens { server = first, board = { board | columns = [ column 20 first ] }, made = n, wrong = [] } (events ++ [ Again ])
                |> .wrong
                |> Expect.equal []


event : Fuzz.Fuzzer Outside
event =
    Fuzz.oneOf
        [ Fuzz.map Add (Fuzz.intRange 0 200)
        , Fuzz.map Gone (Fuzz.intRange 0 200)
        , Fuzz.map2 Jump (Fuzz.intRange 0 200) Fuzz.bool
        , Fuzz.constant More
        , Fuzz.constant Again
        ]


type alias World =
    { server : List String, board : Board, made : Int, wrong : List String }


happens : Outside -> World -> World
happens what w =
    let
        here =
            List.concatMap .docs w.board.columns |> List.map .slug

        more =
            List.any (\c -> c.more /= Nothing) w.board.columns

        at i =
            modBy (max 1 (List.length w.server)) i

        without i =
            List.take (at i) w.server ++ List.drop (at i + 1) w.server
    in
    case what of
        Add i ->
            { w | server = List.take (at i) w.server ++ ("new-" ++ String.fromInt w.made) :: List.drop (at i) w.server, made = w.made + 1 }

        Gone i ->
            { w | server = without i }

        Jump i top ->
            let
                it =
                    List.drop (at i) w.server |> List.take 1
            in
            { w
                | server =
                    if top then
                        it ++ without i

                    else
                        without i ++ it
            }

        More ->
            case w.board.columns of
                [ c ] ->
                    if more then
                        let
                            from =
                                Board.pageFrom Board.desk c

                            page =
                                column (from + 50) w.server
                        in
                        { w | board = Board.paged "t" ( List.drop from page.docs, page.more ) w.board }

                    else
                        w

                _ ->
                    w

        Again ->
            let
                asked =
                    Board.asFar w.board |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault 20

                next =
                    { board | columns = [ column asked w.server ] }

                now =
                    List.concatMap .docs next.columns |> List.map .slug

                kept =
                    List.length now >= min (List.length here) (List.length w.server)
            in
            { w
                | board = next
                , wrong =
                    if now == List.take (List.length now) w.server && kept && (List.map .more next.columns == [ Nothing ]) == (List.length now == List.length w.server) then
                        w.wrong

                    else
                        "wrong" :: w.wrong
            }


place : Test
place =
    test "the menu hangs under its button, over it when there is more room, and inside the screen" <|
        \_ ->
            let
                at x y =
                    Board.menuPlace { x = x, y = y, width = 44, height = 44 } { width = 390, height = 844 } 5
            in
            Expect.all
                [ \_ -> at 330 100 |> Expect.equal { left = 134, top = Just 148, bottom = Nothing, height = 688 }
                , \_ -> at 330 700 |> Expect.equal { left = 134, top = Nothing, bottom = Just 148, height = 688 }
                , \_ -> at 10 100 |> .left |> Expect.equal 8
                ]
                ()
