module AgainTest exposing (suite)

{-| A thread read again after a drop, with older messages kept: they are read
again too, a page at a time (docs/client.md, "What is read"), an answer lands
only in the thread and the read it was asked for, and the thread's row says
what of it is unread.
-}

import Expect
import Json.Encode as E
import Test exposing (Test, describe, test)
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Http as Api
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route
import Workspace.Since as Since


step : Page.Msg -> Page.Model -> Page.Model
step msg model =
    Page.update msg model |> (\( next, _, _ ) -> next)


thread : Int -> W.Thread
thread id =
    { id = id, title = "Prompts", lastMessageMs = 0, lastMessageId = 3, unread = 2, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


said : Int -> String -> W.Message
said id body =
    { id = id, threadId = 7, kind = "text", author = W.Person { id = "kim", name = "kim", role = Just "member" }, body = body, replies = [], card = Nothing, images = [], at = 1000 * id, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


read : Int -> Bool -> List W.Message -> W.ThreadPage
read id more messages =
    { role = "owner", me = "sam", thread = thread id, shortcuts = [], messages = messages, more = more, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }


old : List Int -> List W.Message
old =
    List.map (\id -> said id "old")


new : List Int -> List W.Message
new =
    List.map (\id -> said id "new")


heard : String -> E.Value -> Page.Msg
heard kind payload =
    Incoming (E.object [ ( "type", E.string kind ), ( "payload", payload ) ])


scrolled : Bool -> Page.Msg
scrolled at =
    heard "scrolled" (E.object [ ( "at_bottom", E.bool at ) ])


message : Int -> String -> E.Value
message id body =
    E.object
        [ ( "id", E.int id )
        , ( "thread_id", E.int 7 )
        , ( "kind", E.string "text" )
        , ( "author", E.object [ ( "kind", E.string "person" ), ( "id", E.string "kim" ), ( "name", E.string "kim" ) ] )
        , ( "body", E.string body )
        , ( "at_ms", E.int (1000 * id) )
        ]


{-| The list, and the thread of 1 to 6 open, its reader scrolled up.
-}
here : Page.Model
here =
    Page.init Config.defaults (Route.Thread 7)
        |> Tuple.first
        |> step (GotListing 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ thread 7, thread 8 ], more = Nothing, people = [] }))
        |> step (GotThread 0 (Ok (read 7 True (old [ 1, 2, 3, 4, 5, 6 ]))))
        |> step (scrolled False)


{-| The socket back after a drop, and the newest page as it is read then.
-}
drop : List Int -> Page.Model -> Page.Model
drop newest model =
    let
        back =
            step (heard "joined" E.null) model
    in
    step (GotThread (Since.now back.since) (Ok (read 7 True (new newest)))) back


shown : Page.Model -> List ( Int, String )
shown model =
    model.current |> Maybe.map (.messages >> List.map (\m -> ( m.id, m.body ))) |> Maybe.withDefault []


asked : Page.Model -> Int
asked model =
    model.current |> Maybe.andThen .again |> Maybe.withDefault -1


row : Page.Model -> List Int
row model =
    model.threads |> List.filter (\t -> t.id == 7) |> List.map .unread


as_ : String -> List Int -> List ( Int, String )
as_ word =
    List.map (\id -> ( id, word ))


elsewhere : Page.Model -> Page.Model
elsewhere model =
    Page.open (Route.Thread 8) model |> Tuple.first |> step (GotThread (Since.now model.since) (Ok (read 8 False (new [ 20 ]))))


suite : Test
suite =
    describe "A thread read again"
        [ describe "the older messages kept"
            [ test "are read again a page at a time, and one that left is dropped" <|
                \_ ->
                    let
                        landed =
                            drop [ 5, 6, 7 ] here

                        once =
                            step (GotAgain (asked landed) 5 (Ok (read 7 True (new [ 4 ])))) landed

                        twice =
                            step (GotAgain (asked once) 4 (Ok (read 7 False (new [ 1, 3 ])))) once
                    in
                    [ shown landed, shown once, shown twice ]
                        |> Expect.equal
                            [ as_ "old" [ 1, 2, 3, 4 ] ++ as_ "new" [ 5, 6, 7 ]
                            , as_ "old" [ 1, 2, 3 ] ++ as_ "new" [ 4, 5, 6, 7 ]
                            , as_ "new" [ 1, 3, 4, 5, 6, 7 ]
                            ]
            , test "and then no more is asked" <|
                \_ ->
                    let
                        landed =
                            drop [ 5, 6, 7 ] here
                    in
                    step (GotAgain (asked landed) 5 (Ok (read 7 False (new [ 1, 2, 3, 4 ])))) landed |> asked |> Expect.equal -1
            , test "after a second drop only its own reads are taken" <|
                \_ ->
                    let
                        first =
                            drop [ 5, 6, 7 ] here

                        second =
                            drop [ 6, 7, 8 ] first
                    in
                    step (GotAgain (asked first) 5 (Ok (read 7 False []))) second |> (\m -> ( shown m, asked m )) |> Expect.equal ( shown second, asked second )
            , test "an answer to Earlier that comes meanwhile does not break them off; after them, it is read once more" <|
                \_ ->
                    let
                        waiting =
                            step LoadOlder here

                        earlier =
                            step (GotOlder (Since.now waiting.since) (Ok (read 7 False (old [ -1, 0 ]))))

                        landed =
                            drop [ 5, 6, 7 ] waiting

                        through =
                            step (GotAgain (asked landed) 5 (Ok (read 7 True (new [ 1, 2, 3, 4 ])))) landed
                    in
                    [ asked (earlier landed) == asked landed, asked through == -1, asked (earlier through) == -1 ]
                        |> Expect.equal [ True, True, False ]
            , test "nor is one taken in another thread" <|
                \_ ->
                    let
                        landed =
                            drop [ 5, 6, 7 ] here

                        other =
                            elsewhere landed
                    in
                    step (GotAgain (asked landed) 5 (Ok (read 7 False (new [ 1, 2 ])))) other |> shown |> Expect.equal [ ( 20, "new" ) ]
            , test "what was heard of one meanwhile stays" <|
                \_ ->
                    let
                        landed =
                            drop [ 5, 6, 7 ] here
                    in
                    landed
                        |> step (heard "card" (message 2 "live"))
                        |> step (GotAgain (asked landed) 5 (Ok (read 7 False (new [ 1, 2, 3, 4 ]))))
                        |> shown
                        |> Expect.equal (( 1, "new" ) :: ( 2, "live" ) :: as_ "new" [ 3, 4, 5, 6, 7 ])
            ]
        , describe "an answer refused"
            [ test "shows the message as the server has it, however far back" <|
                \_ ->
                    let
                        pressed =
                            here |> step (Answer 2 True) |> step (Answered 2 (Err Api.NetworkError))
                    in
                    pressed
                        |> step (GotCard (Since.now pressed.since) 2 (Ok (read 7 False (new [ 1, 2 ]))))
                        |> (\m -> ( shown m, m.answering ))
                        |> Expect.equal ( ( 1, "old" ) :: ( 2, "new" ) :: as_ "old" [ 3, 4, 5, 6 ], Nothing )
            , test "and takes away one that left" <|
                \_ ->
                    let
                        pressed =
                            here |> step (Answer 2 True) |> step (Answered 2 (Err Api.NetworkError))
                    in
                    pressed
                        |> step (GotCard (Since.now pressed.since) 2 (Ok (read 7 False (new [ 1 ]))))
                        |> shown
                        |> Expect.equal (as_ "old" [ 1, 3, 4, 5, 6 ])
            ]
        , describe "Earlier"
            [ test "its answer goes above what is here" <|
                \_ ->
                    let
                        waiting =
                            step LoadOlder here
                    in
                    step (GotOlder (Since.now waiting.since) (Ok (read 7 False (new [ -1, 0 ])))) waiting
                        |> shown
                        |> Expect.equal (as_ "new" [ -1, 0 ] ++ as_ "old" [ 1, 2, 3, 4, 5, 6 ])
            , test "and nowhere else" <|
                \_ ->
                    let
                        waiting =
                            step LoadOlder here
                    in
                    step (GotOlder (Since.now waiting.since) (Ok (read 7 False (new [ -1, 0 ])))) (elsewhere waiting) |> shown |> Expect.equal [ ( 20, "new" ) ]
            , test "nor over a hole, after a drop of more than a page: Earlier is there to press" <|
                \_ ->
                    let
                        waiting =
                            step LoadOlder here
                    in
                    drop [ 90, 91 ] waiting
                        |> step (GotOlder (Since.now waiting.since) (Ok (read 7 False (new [ -1, 0 ]))))
                        |> (\m -> ( shown m, Maybe.map .more m.current, Maybe.andThen .older m.current ))
                        |> Expect.equal ( as_ "new" [ 90, 91 ], Just True, Nothing )
            ]
        , test "two drops, the first read lost, and one live between: what is between is not taken as here" <|
            \_ ->
                here
                    |> step (heard "joined" E.null)
                    |> step (heard "message" (message 60 "live"))
                    |> drop [ 60, 61 ]
                    |> shown
                    |> Expect.equal (as_ "new" [ 60, 61 ])
        , describe "its row in the list"
            [ test "says what came under the pane, in a drop or live, as a list read again does" <|
                \_ ->
                    let
                        landed =
                            drop [ 5, 6, 7, 8 ] here

                        live =
                            step (heard "message" (message 9 "live")) landed

                        listed =
                            step (GotListing (Since.now live.since) (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ thread 7 ], more = Nothing, people = [] })) live
                    in
                    [ row here, row landed, row live, row listed, row (elsewhere live) ]
                        |> Expect.equal [ [ 0 ], [ 2 ], [ 3 ], [ 3 ], [ 3 ] ]
            , test "and nothing once it is read" <|
                \_ -> drop [ 5, 6, 7, 8 ] here |> step (scrolled True) |> row |> Expect.equal [ 0 ]
            ]
        ]
