module ComposerTest exposing (suite)

{-| The composer's rules (docs/client.md, "The composer on a phone" and "A
draft for each thread"): how tall the box may grow over a keyboard, what
gives way to it, what Enter says, where the caret goes after a send, and
that words written in one thread are never in another's box.
-}

import Dict
import Expect
import Fuzz
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Set
import Test exposing (Test, describe, fuzz, fuzz2, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, style)
import Time
import Workspace.Api as W
import Workspace.Composer as Composer exposing (Place(..))
import Workspace.Config as Config
import Workspace.Http as Http
import Workspace.Page as Page
import Workspace.Route as Route
import Workspace.Search.Desk as Desk


desk : Composer.Seen
desk =
    { coarse = False, keyboard = False, room = 700, head = 52 }


{-| A phone with its keyboard up: `room` px for the head, the thread, the
foot's line, the chips, the images and the box.
-}
phone : Int -> Composer.Seen
phone room =
    { coarse = True, keyboard = True, room = room, head = 52 }


config : Config.Config
config =
    let
        defaults =
            Config.defaults
    in
    { defaults | slug = "fernhollow", readerId = "u-7" }


page : Route.Route -> Page.Model
page at =
    Page.init config at |> Tuple.first


step : Page.Msg -> Page.Model -> Page.Model
step msg model =
    Page.update msg model |> (\( next, _, _ ) -> next)


go : Route.Route -> Page.Model -> Page.Model
go at model =
    Page.open at model |> Tuple.first


told : String -> E.Value -> Page.Msg
told kind payload =
    Page.Incoming (E.object [ ( "type", E.string kind ), ( "payload", payload ) ])


stashed : String -> String -> Page.Msg
stashed key value =
    told "stash" (E.object [ ( "key", E.string key ), ( "value", E.string value ) ])


{-| Another tab changed what the device keeps under a key.
-}
elsewhere : String -> Maybe String -> Page.Msg
elsewhere key new =
    told "stash_changed" (E.object [ ( "key", E.string key ), ( "value", new |> Maybe.map E.string |> Maybe.withDefault E.null ) ])


write : Int -> String -> Page.Msg
write thread words =
    Page.DraftChanged (Just (Thread thread)) words


{-| A message of thread 7's failed (the server never answered).
-}
failed : Page.Model -> Page.Model
failed model =
    List.foldl (\p m -> step (Page.Sent p.ref (Err Http.NetworkError)) m) model model.pending


{-| "Start a thread about crop", from the Desk.
-}
about : String -> Page.Model -> Page.Model
about words model =
    model |> go (Route.Search ("q=" ++ words)) |> step (Page.DeskMsg Desk.Start)


said : W.Author -> Int -> Int -> String -> W.Message
said author n at body =
    { id = n, threadId = 7, kind = "text", author = author, body = body, replies = [], card = Nothing, images = [], at = at, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


mine : Int -> Int -> String -> W.Message
mine =
    said (W.Person { id = "u-7", name = "Sam", role = Just "owner" })


theirs : Int -> Int -> String -> W.Message
theirs =
    said (W.Person { id = "u-9", name = "Ada", role = Just "member" })


opened : List W.Message -> W.ThreadPage
opened messages =
    { role = "owner"
    , me = "u-7"
    , thread = { id = 7, title = "Seven", lastMessageMs = 1000, lastMessageId = 1, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Just "sam", starterAgent = Nothing, messages = 1, releases = 0, participants = [], pinned = False }
    , shortcuts = []
    , messages = messages
    , more = False
    , people = []
    , reactionKinds = []
    , docEvents = []
    , searchEvents = []
    , record = Nothing
    }


measured : Composer.Seen -> Page.Msg
measured s =
    told "composer" (E.object [ ( "coarse", E.bool s.coarse ), ( "keyboard", E.bool s.keyboard ), ( "room", E.int s.room ), ( "head", E.int s.head ) ])


suite : Test
suite =
    describe "The composer"
        [ describe "how tall the box may grow"
            [ test "at a desk, or before anything is measured, the ceiling" <|
                \_ ->
                    ( Composer.cap desk False, Composer.cap Composer.unseen False )
                        |> Expect.equal ( 160, 160 )
            , test "390 by 844 with 330 in view: four lines, the thread keeps its strip" <|
                \_ ->
                    -- 330 less the bar (56) and the foot's edges (17)
                    Composer.cap (phone 257) False |> Expect.equal 112
            , test "320 by 568 with 250 in view: one line" <|
                \_ ->
                    Composer.cap (phone 177) False |> Expect.equal 45
            , test "a whole number of lines under the ceiling: 1 to 6 lines, then the ceiling" <|
                \_ ->
                    List.map (\room -> Composer.cap (phone room) False) [ 177, 198, 220, 243, 265, 287, 290 ]
                        |> Expect.equal [ 45, 67, 90, 112, 134, 157, 160 ]
            , test "never under one line, however little room" <|
                \_ ->
                    Composer.cap (phone 60) False |> Expect.equal Composer.floor
            , test "images waiting take their row from the box" <|
                \_ ->
                    ( Composer.cap (phone 257) True, Composer.cap (phone 257) False ) |> Expect.equal ( 45, 112 )
            , test "without a keyboard the chips have their row" <|
                \_ ->
                    Composer.cap { coarse = True, keyboard = False, room = 325, head = 52 } False |> Expect.equal 134
            ]
        , describe "what gives way to the keyboard"
            [ test "no keyboard: the chips and the head are there" <|
                \_ ->
                    ( Composer.chips desk, Composer.head desk False ) |> Expect.equal ( True, True )
            , test "keyboard up: the chips are away whatever is in the box, so nothing moves between messages" <|
                \_ ->
                    ( Composer.chips (phone 257), Composer.chips (phone 600) ) |> Expect.equal ( False, False )
            , test "a phone on its side (170 in view): the head and the line go, the box is one line, the thread keeps its strip" <|
                \_ ->
                    -- 170 less the bar (48) and the foot's edges (17)
                    ( Composer.head (phone 105) False, Composer.cap (phone 105) False, 105 - Composer.cap (phone 105) False >= Composer.strip )
                        |> Expect.equal ( False, 45, True )
            , test "on its side with an image waiting: still one line, the image drawn small beside it" <|
                \_ ->
                    ( Composer.head (phone 105) True, Composer.cap (phone 105) True ) |> Expect.equal ( False, 44 )
            , test "upright the head stays" <|
                \_ ->
                    ( Composer.head (phone 177) False, Composer.head (phone 257) True ) |> Expect.equal ( True, True )
            ]
        , describe "Enter and the caret"
            [ test "the Enter key says what it does" <|
                \_ ->
                    ( Composer.enterHint desk, Composer.enterHint (phone 257) )
                        |> Expect.equal ( "send", "enter" )
            , test "after a send the caret is back in the box at a desk and over a keyboard, not on a touch screen with none" <|
                \_ ->
                    ( Composer.refocus desk, Composer.refocus (phone 257), Composer.refocus { desk | coarse = True } )
                        |> Expect.equal ( True, True, False )
            , test "what is measured is read" <|
                \_ ->
                    D.decodeString Composer.seen """{"coarse":true,"keyboard":true,"room":257,"head":52}"""
                        |> Expect.equal (Ok (phone 257))
            ]
        , describe "a draft for each thread"
            [ test "the key names the workspace, the person and the thread; the new thread's box has its own" <|
                \_ ->
                    ( Composer.draftKey config 12, Composer.draftKey config (Composer.placeId New) )
                        |> Expect.equal ( Just "av-draft-fernhollow-u-7-12", Just "av-draft-fernhollow-u-7-0" )
            , test "a key is read back to its place, and another person's or workspace's to none" <|
                \_ ->
                    [ Composer.placeOf config "av-draft-fernhollow-u-7-12"
                    , Composer.placeOf config "av-draft-fernhollow-u-8-12"
                    , Composer.placeOf config "av-draft-other-u-7-12"
                    , Composer.placeOf config "av-review-u-7-12"
                    ]
                        |> Expect.equal [ Just 12, Nothing, Nothing, Nothing ]
            , test "nobody known: nothing is kept" <|
                \_ ->
                    Composer.draftKey { config | readerId = "" } 12 |> Expect.equal Nothing
            , fuzz Fuzz.string "what is kept comes back as it was written" <|
                \words ->
                    Composer.read (Just (Composer.keep words))
                        |> Expect.equal
                            (if String.trim words == "" then
                                ""

                             else
                                words
                            )
            , test "only space is nothing kept, and nothing kept is an empty box" <|
                \_ ->
                    ( Composer.keep "  \n ", Composer.read Nothing ) |> Expect.equal ( "", "" )
            , fuzz (Fuzz.list Fuzz.string) "unanswered words come back as they were kept, each its own, blank ones dropped" <|
                \words ->
                    Composer.decodeUnsent (Just (Composer.encodeUnsent (List.indexedMap (\n w -> { ref = "c" ++ String.fromInt n, words = w }) words)))
                        |> List.map .words
                        |> Expect.equal (List.filter (\w -> String.trim w /= "") words)
            , test "no unanswered words, or something that is not a list of them: none" <|
                \_ ->
                    ( Composer.encodeUnsent [ { ref = "c1", words = " " } ], List.map Composer.decodeUnsent [ Nothing, Just "", Just "words", Just "{\"a\":1}" ] )
                        |> Expect.equal ( "", [ [], [], [], [] ] )
            , test "two tabs opened in the same moment, each at its first send: their refs differ, by the tab's own characters" <|
                \_ ->
                    ( Composer.ref { tab = "a1b2c3d4e5f6", n = 1, now = 75897 }, Composer.ref { tab = "0f9e8d7c6b5a", n = 1, now = 75897 } )
                        |> Expect.equal ( "c1-75897-a1b2c3d4e5f6", "c1-75897-0f9e8d7c6b5a" )
            , test "and on the page: the same sends in two pages give different refs, and each page's own differ" <|
                \_ ->
                    let
                        sends tab =
                            Page.init { config | tab = tab } (Route.Thread 7)
                                |> Tuple.first
                                |> step (write 7 "one")
                                |> step (Page.Composed True)
                                |> step (write 7 "two")
                                |> step (Page.Composed True)
                                |> .pending
                                |> List.map .ref

                        all =
                            sends "a1b2c3d4e5f6" ++ sends "0f9e8d7c6b5a"
                    in
                    ( List.length all, Set.size (Set.fromList all) ) |> Expect.equal ( 4, 4 )
            , fuzz2 Fuzz.string (Fuzz.intRange 1 100000) "a ref is always one the server takes: letters, digits and hyphens, 40 bytes at most" <|
                \tab n ->
                    Composer.ref { tab = tab, n = n, now = 1798761600000 + n }
                        |> (\r -> ( String.all (\c -> Char.isAlphaNum c || c == '-') r, String.length r <= 40 && String.length r > 0 ))
                        |> Expect.equal ( True, True )
            , test "each carries its message's ref; a bare string (the list as first kept) is one without" <|
                \_ ->
                    Composer.decodeUnsent (Just "[{\"ref\":\"c1-5\",\"words\":\"one\"},\"two\"]")
                        |> Expect.equal [ { ref = "c1-5", words = "one" }, { ref = "", words = "two" } ]
            , test "their key is apart from the box's, and each is told from the other" <|
                \_ ->
                    [ ( Composer.unsentKey config 12, Composer.unsentKey { config | slug = "" } 12 ) |> Expect.equal ( Just "av-unsent-fernhollow-u-7-12", Nothing )
                    , [ Composer.unsentPlace config "av-unsent-fernhollow-u-7-12", Composer.unsentPlace config "av-draft-fernhollow-u-7-12", Composer.unsentPlace config "av-unsent-fernhollow-u-8-12" ]
                        |> Expect.equal [ Just 12, Nothing, Nothing ]
                    , Composer.placeOf config "av-unsent-fernhollow-u-7-12" |> Expect.equal Nothing
                    ]
                        |> List.map always
                        |> (\all -> Expect.all all ())
            , test "after a load: the unanswered words first, a blank line, then what was in the box" <|
                \_ ->
                    [ Composer.box { unsent = [ "one", "two" ], draft = "three" }, Composer.box { unsent = [], draft = "three" }, Composer.box { unsent = [ "one" ], draft = " " } ]
                        |> Expect.equal [ "one\n\ntwo\n\nthree", "three", "one" ]
            , test "unanswered words the thread already holds are forgotten, one for each message of the same words" <|
                \_ ->
                    let
                        un =
                            List.map (\w -> { ref = "", words = w })
                    in
                    [ Composer.unanswered { unsent = un [ "a", "b" ], mine = [ "b", "c" ] }
                    , Composer.unanswered { unsent = un [ "a", "a" ], mine = [ "a" ] }
                    , Composer.unanswered { unsent = un [ "a" ], mine = [] }
                    ]
                        |> List.map (List.map .words)
                        |> Expect.equal [ [ "a" ], [ "a" ], [ "a" ] ]
            , test "and they leave the box, which keeps the rest" <|
                \_ ->
                    [ Composer.rebox { box = "a\n\nb\n\nmine", was = [ "a", "b" ], now = [ "a" ] }
                    , Composer.rebox { box = "a\n\nb", was = [ "a", "b" ], now = [] }
                    , Composer.rebox { box = "something else", was = [ "a" ], now = [] }
                    ]
                        |> Expect.equal [ "a\n\nmine", "", "something else" ]
            , test "kept words taken by a box that already holds something go after it: nothing is lost" <|
                \_ ->
                    [ Composer.took { box = "", kept = "kept" }, Composer.took { box = "crop", kept = "kept" }, Composer.took { box = "kept", kept = "kept" } ]
                        |> Expect.equal [ "kept", "crop\n\nkept", "kept" ]
            , test "kept words are taken only by a box never typed in, and only when there are some" <|
                \_ ->
                    [ Composer.takes { touched = False, kept = Just "kept" }, Composer.takes { touched = True, kept = Just "kept" }, Composer.takes { touched = False, kept = Nothing }, Composer.takes { touched = False, kept = Just " " } ]
                        |> Expect.equal [ True, False, False, False ]
            , test "only what changed is written, and what is gone is forgotten" <|
                \_ ->
                    Composer.writes (Dict.fromList [ ( 1, "a" ), ( 2, "b" ), ( 3, "c" ) ]) (Dict.fromList [ ( 1, "a" ), ( 2, "bb" ), ( 4, "d" ) ])
                        |> Expect.equal [ ( 2, "bb" ), ( 3, "" ), ( 4, "d" ) ]
            , test "another thread: the words are put by under their own, and the box takes the new thread's" <|
                \_ ->
                    Composer.switch { from = Just (Thread 1), to = Just (Thread 2), box = "one", drafts = Dict.singleton 2 "two" }
                        |> Expect.equal { box = "two", drafts = Dict.singleton 1 "one" }
            , test "no composer: the box is emptied and its words put by" <|
                \_ ->
                    Composer.switch { from = Just New, to = Nothing, box = "new", drafts = Dict.empty }
                        |> Expect.equal { box = "", drafts = Dict.singleton 0 "new" }
            , test "the same place: nothing moves" <|
                \_ ->
                    Composer.switch { from = Just (Thread 1), to = Just (Thread 1), box = "one", drafts = Dict.empty }
                        |> Expect.equal { box = "one", drafts = Dict.empty }
            , test "a key that arrives for the thread just left is put by under that thread, not in this one's box" <|
                \_ ->
                    Composer.typed { open = Just (Thread 2), for = Just (Thread 1), words = "onex", box = "two", drafts = Dict.singleton 1 "one" }
                        |> Expect.equal { box = "two", drafts = Dict.singleton 1 "onex" }
            , test "another tab: only words gone are followed, only by a box never typed in; words written there never are" <|
                \_ ->
                    [ Composer.follows { touched = False, new = Nothing }
                    , Composer.follows { touched = False, new = Just "" }
                    , Composer.follows { touched = False, new = Just "words and more" }
                    , Composer.follows { touched = True, new = Nothing }
                    , Composer.follows { touched = True, new = Just "older words" }
                    ]
                        |> Expect.equal [ True, True, False, False, False ]
            ]
        , describe "on the page"
            [ test "words written in a thread are not in the next thread's box, nor in the new thread's, and are back in their own" <|
                \_ ->
                    let
                        written =
                            page (Route.Thread 7) |> step (write 7 "for seven")
                    in
                    [ written.draft
                    , (go (Route.Thread 8) written).draft
                    , (written |> step Page.NewThread |> go Route.Inbox).draft
                    , (written |> go (Route.Thread 8) |> go (Route.Thread 7)).draft
                    ]
                        |> Expect.equal [ "for seven", "", "", "for seven" ]
            , test "a key from the box of the thread just left does not reach this thread's box" <|
                \_ ->
                    let
                        moved =
                            page (Route.Thread 7) |> step (write 7 "for seven") |> go (Route.Thread 8) |> step (write 8 "for eight") |> step (write 7 "for sevenx")
                    in
                    ( moved.draft, (go (Route.Thread 7) moved).draft ) |> Expect.equal ( "for eight", "for sevenx" )
            , test "a thread's kept words come back to its own box only" <|
                \_ ->
                    let
                        eight =
                            page (Route.Thread 7) |> go (Route.Thread 8)
                    in
                    ( (eight |> step (stashed "av-draft-fernhollow-u-7-7" "for seven")).draft
                    , (eight |> step (stashed "av-draft-fernhollow-u-7-8" "for eight")).draft
                    )
                        |> Expect.equal ( "", "for eight" )
            , test "kept words never write over words written since" <|
                \_ ->
                    (page (Route.Thread 7) |> step (write 7 "new") |> step (stashed "av-draft-fernhollow-u-7-7" "old")).draft
                        |> Expect.equal "new"
            , test "back to the list from a thread, then another thread: an empty box" <|
                \_ ->
                    (page (Route.Thread 7) |> step (write 7 "for seven") |> go Route.Inbox |> go (Route.Thread 9)).draft
                        |> Expect.equal ""
            , test "a new thread left unsent keeps its words for the next new thread" <|
                \_ ->
                    (page Route.Inbox |> step Page.NewThread |> step (Page.DraftChanged (Just New) "a new one") |> step Page.Back |> step Page.NewThread).draft
                        |> Expect.equal "a new one"
            , test "typing writes the box's words under the thread's own key, and nothing else" <|
                \_ ->
                    Page.written (write 7 "words") (page (Route.Thread 7))
                        |> Expect.equal [ { key = "av-draft-fernhollow-u-7-7", value = "words" } ]
            , test "sent: the box's key is forgotten and the words are kept apart until the send is answered; failed, they stay; answered or discarded, they go" <|
                \_ ->
                    let
                        typed =
                            page (Route.Thread 7) |> step (write 7 "to send")

                        sent =
                            step (Page.Composed True) typed

                        lost =
                            failed sent
                    in
                    [ Page.written (Page.Composed True) typed
                    , List.concatMap (\p -> Page.written (Page.Sent p.ref (Err Http.NetworkError)) sent) sent.pending
                    , List.concatMap (\p -> Page.written (Page.Discard p.ref) lost) lost.pending
                    , Page.written (write 7 "and then") lost
                    ]
                        |> Expect.equal
                            [ [ { key = "av-draft-fernhollow-u-7-7", value = "" }, { key = "av-unsent-fernhollow-u-7-7", value = Composer.encodeUnsent (List.map (\p -> { ref = p.ref, words = "to send" }) sent.pending) } ]
                            , []
                            , [ { key = "av-unsent-fernhollow-u-7-7", value = "" } ]
                            , [ { key = "av-draft-fernhollow-u-7-7", value = "and then" } ]
                            ]
            , test "a message on its way stays with its thread: it is not drawn in another, and its words are not put back in the box" <|
                \_ ->
                    let
                        away =
                            page (Route.Thread 7) |> step (write 7 "to send") |> step (Page.Composed True) |> go (Route.Thread 8)

                        back =
                            away |> go (Route.Thread 7) |> step (stashed "av-unsent-fernhollow-u-7-7" "[\"to send\"]")
                    in
                    ( List.length (Page.pendingHere away), List.length (Page.pendingHere back), back.draft )
                        |> Expect.equal ( 0, 1, "" )
            , describe "two tabs"
                [ test "a step that hears words on the device (kept, or written by another tab) never writes to it, whatever the page holds" <|
                    \_ ->
                        let
                            pages =
                                [ page (Route.Thread 7)
                                , page (Route.Thread 7) |> step (write 7 "the quick brown fox")
                                , page (Route.Thread 7) |> step (stashed "av-draft-fernhollow-u-7-7" "kept")
                                , page (Route.Thread 7) |> step (write 7 "sent") |> step (Page.Composed True) |> failed
                                , page (Route.Thread 8) |> step (write 8 "eight") |> go (Route.Thread 7)
                                ]

                            heard =
                                [ elsewhere "av-draft-fernhollow-u-7-7" (Just "the quick")
                                , elsewhere "av-draft-fernhollow-u-7-8" (Just "older")
                                , stashed "av-draft-fernhollow-u-7-7" "the quick"
                                , stashed "av-draft-fernhollow-u-7-8" "older"
                                , stashed "av-unsent-fernhollow-u-7-7" "[\"failed there\"]"
                                , stashed "av-unsent-fernhollow-u-7-9" "[\"failed there\"]"
                                ]
                        in
                        List.concatMap (\p -> List.concatMap (\h -> Page.written h p) heard) pages |> Expect.equal []
                , test "nor does the step after it write anything the person did not just type" <|
                    \_ ->
                        (page (Route.Thread 7)
                            |> step (write 7 "the quick brown")
                            |> step (elsewhere "av-draft-fernhollow-u-7-7" (Just "the quick"))
                            |> step (elsewhere "av-draft-fernhollow-u-7-8" (Just "other"))
                            |> Page.written (write 7 "the quick brown fox")
                        )
                            |> Expect.equal [ { key = "av-draft-fernhollow-u-7-7", value = "the quick brown fox" } ]
                , test "a box that has been typed in follows nothing: older words written back by another tab, or its words gone there" <|
                    \_ ->
                        let
                            typing =
                                page (Route.Thread 7) |> step (write 7 "the quick brown fox")
                        in
                        [ typing |> step (elsewhere "av-draft-fernhollow-u-7-7" (Just "the quick"))
                        , typing |> step (elsewhere "av-draft-fernhollow-u-7-7" Nothing)
                        , typing |> step (stashed "av-draft-fernhollow-u-7-7" "the quick")
                        ]
                            |> List.map .draft
                            |> Expect.equal [ "the quick brown fox", "the quick brown fox", "the quick brown fox" ]
                , test "nor does the box of a thread typed in and left: its words are as they were on coming back" <|
                    \_ ->
                        (page (Route.Thread 7)
                            |> step (write 7 "seven")
                            |> go (Route.Thread 8)
                            |> step (elsewhere "av-draft-fernhollow-u-7-7" (Just "sev"))
                            |> step (elsewhere "av-draft-fernhollow-u-7-7" Nothing)
                            |> go (Route.Thread 7)
                        ).draft
                            |> Expect.equal "seven"
                , test "sent or taken out in another tab: a box never typed in here, holding the kept words, empties" <|
                    \_ ->
                        let
                            holding =
                                page (Route.Thread 7) |> step (stashed "av-draft-fernhollow-u-7-7" "words")
                        in
                        ( holding.draft, (holding |> step (elsewhere "av-draft-fernhollow-u-7-7" Nothing)).draft )
                            |> Expect.equal ( "words", "" )
                , test "what another tab writes never fills a box or changes one, typed in or not" <|
                    \_ ->
                        [ page (Route.Thread 7) |> step (elsewhere "av-draft-fernhollow-u-7-7" (Just "written there"))
                        , page (Route.Thread 7) |> step (stashed "av-draft-fernhollow-u-7-7" "words") |> step (elsewhere "av-draft-fernhollow-u-7-7" (Just "words and more"))
                        ]
                            |> List.map .draft
                            |> Expect.equal [ "", "words" ]
                , test "a thread's kept words are asked for once, the first time it is opened: coming back, the page's own copy stands" <|
                    \_ ->
                        let
                            back =
                                page (Route.Thread 7) |> go (Route.Thread 8) |> step (write 8 "eight") |> go (Route.Thread 7) |> go (Route.Thread 8)
                        in
                        ( Set.toList back.asked, back.draft, (step (stashed "av-draft-fernhollow-u-7-8" "older, from another tab") back).draft )
                            |> Expect.equal ( [ 7, 8 ], "eight", "eight" )
                ]
            , describe "two tabs, both with words"
                [ test "the kept words go away in another tab while this box, typed in, holds words: they are written back, once; an empty box or one never typed in writes nothing" <|
                    \_ ->
                        let
                            gone =
                                elsewhere "av-draft-fernhollow-u-7-7" Nothing
                        in
                        [ Page.written gone (page (Route.Thread 7) |> step (write 7 "my draft"))
                        , Page.written gone (page (Route.Thread 7) |> step (write 7 "my draft") |> step (write 7 ""))
                        , Page.written gone (page (Route.Thread 7) |> step (stashed "av-draft-fernhollow-u-7-7" "kept"))
                        , Page.written gone (page (Route.Thread 7) |> step (write 7 "my draft") |> go (Route.Thread 8))
                        ]
                            |> Expect.equal [ [ { key = "av-draft-fernhollow-u-7-7", value = "my draft" } ], [], [], [ { key = "av-draft-fernhollow-u-7-7", value = "my draft" } ] ]
                , test "and the box keeps them" <|
                    \_ ->
                        (page (Route.Thread 7) |> step (write 7 "my draft") |> step (elsewhere "av-draft-fernhollow-u-7-7" Nothing)).draft
                            |> Expect.equal "my draft"
                , test "it cannot go round: what is written back is words, and words heard are never answered with a write, by any tab" <|
                    \_ ->
                        let
                            tabs =
                                [ page (Route.Thread 7)
                                , page (Route.Thread 7) |> step (write 7 "one tab's words")
                                , page (Route.Thread 7) |> step (write 7 "the other tab's")
                                , page (Route.Thread 7) |> step (stashed "av-draft-fernhollow-u-7-7" "kept")
                                , page (Route.Thread 7) |> step (write 7 "sent") |> step (Page.Composed True)
                                ]

                            -- every write a tab can make on hearing a key go away
                            answers =
                                List.concatMap (Page.written (elsewhere "av-draft-fernhollow-u-7-7" Nothing)) tabs
                        in
                        ( List.all (\w -> w.value /= "") answers
                        , List.concatMap (\w -> List.concatMap (Page.written (elsewhere w.key (Just w.value))) tabs) answers
                        )
                            |> Expect.equal ( True, [] )
                , test "sent from another tab with exactly this box's words: the box empties and, typed in, its kept words are forgotten; moved on by one character, it is left" <|
                    \_ ->
                        let
                            sent =
                                told "stash_changed" (E.object [ ( "key", E.string "av-unsent-fernhollow-u-7-7" ), ( "value", E.string "[{\"ref\":\"c9-1\",\"words\":\"hello\"}]" ), ( "old", E.null ) ])

                            same =
                                page (Route.Thread 7) |> step (write 7 "hello")

                            on =
                                page (Route.Thread 7) |> step (write 7 "hello!")
                        in
                        [ ( (step sent same).draft, Page.written sent same ), ( (step sent on).draft, Page.written sent on ) ]
                            |> Expect.equal [ ( "", [ { key = "av-draft-fernhollow-u-7-7", value = "" } ] ), ( "hello!", [] ) ]
                , test "a message already waiting there (failed earlier), or this tab's own, empties nothing" <|
                    \_ ->
                        let
                            same =
                                page (Route.Thread 7) |> step (write 7 "hello")

                            waiting =
                                told "stash_changed" (E.object [ ( "key", E.string "av-unsent-fernhollow-u-7-7" ), ( "value", E.string "[{\"ref\":\"c9-1\",\"words\":\"hello\"},{\"ref\":\"c9-2\",\"words\":\"other\"}]" ), ( "old", E.string "[{\"ref\":\"c9-1\",\"words\":\"hello\"}]" ) ])
                        in
                        ( (step waiting same).draft, Page.written waiting same ) |> Expect.equal ( "hello", [] )
                , test "the kept words gone first, then the send heard: written back, then forgotten" <|
                    \_ ->
                        let
                            same =
                                page (Route.Thread 7) |> step (write 7 "hello")

                            gone =
                                elsewhere "av-draft-fernhollow-u-7-7" Nothing

                            sent =
                                told "stash_changed" (E.object [ ( "key", E.string "av-unsent-fernhollow-u-7-7" ), ( "value", E.string "[{\"ref\":\"c9-1\",\"words\":\"hello\"}]" ), ( "old", E.null ) ])
                        in
                        ( Page.written gone same, Page.written sent (step gone same), (same |> step gone |> step sent).draft )
                            |> Expect.equal ( [ { key = "av-draft-fernhollow-u-7-7", value = "hello" } ], [ { key = "av-draft-fernhollow-u-7-7", value = "" } ], "" )
                ]
            , describe "words sent and never answered"
                [ test "when the page starts they are back in their thread's box, before what was in it, in either order" <|
                    \_ ->
                        let
                            unsent =
                                stashed "av-unsent-fernhollow-u-7-7" "[\"failed one\"]"

                            draft =
                                stashed "av-draft-fernhollow-u-7-7" "half written"
                        in
                        [ page (Route.Thread 7) |> step unsent |> step draft, page (Route.Thread 7) |> step draft |> step unsent ]
                            |> List.map .draft
                            |> Expect.equal [ "failed one\n\nhalf written", "failed one\n\nhalf written" ]
                , test "another thread's are in that thread's box when it is opened, and its row says Not sent" <|
                    \_ ->
                        let
                            started =
                                page (Route.Thread 7) |> step (stashed "av-unsent-fernhollow-u-7-8" "[\"failed in eight\"]")
                        in
                        ( started.draft, (go (Route.Thread 8) started).draft, ( Page.notSent started 8, Page.notSent started 7 ) )
                            |> Expect.equal ( "", "failed in eight", ( True, False ) )
                , test "a failed send in another tab never reaches a page already open with a message of its own there, or a box typed in" <|
                    \_ ->
                        [ page (Route.Thread 7) |> step (write 7 "mine") |> step (stashed "av-unsent-fernhollow-u-7-7" "[\"failed there\"]")
                        , page (Route.Thread 7) |> step (write 7 "sent") |> step (Page.Composed True) |> step (stashed "av-unsent-fernhollow-u-7-7" "[\"failed there\"]")
                        ]
                            |> List.map .draft
                            |> Expect.equal [ "mine", "" ]
                , test "they stay kept while the box is not touched; typed in, they are the box's words and their own key is forgotten" <|
                    \_ ->
                        let
                            back =
                                page (Route.Thread 7) |> step (stashed "av-unsent-fernhollow-u-7-7" "[\"failed one\"]")
                        in
                        ( Page.written (Page.Tick (Time.millisToPosix 5)) back
                        , Page.written (write 7 "failed one!") back
                        )
                            |> Expect.equal
                                ( []
                                , [ { key = "av-draft-fernhollow-u-7-7", value = "failed one!" }, { key = "av-unsent-fernhollow-u-7-7", value = "" } ]
                                )
                , test "sent again from the box: kept once, as the message now on its way" <|
                    \_ ->
                        (page (Route.Thread 7) |> step (stashed "av-unsent-fernhollow-u-7-7" "[\"failed one\"]") |> Page.written (Page.Composed True))
                            |> Expect.equal [ { key = "av-draft-fernhollow-u-7-7", value = "" }, { key = "av-unsent-fernhollow-u-7-7", value = "[{\"ref\":\"c1-0\",\"words\":\"failed one\"}]" } ]
                , test "the thread's log holds a message of mine with the same words from the last two minutes: forgotten, the rest of the box stays" <|
                    \_ ->
                        let
                            back =
                                page (Route.Thread 7)
                                    |> step (Page.Tick (Time.millisToPosix 1000000))
                                    |> step (stashed "av-unsent-fernhollow-u-7-7" "[\"was taken\",\"was not\"]")
                                    |> step (stashed "av-draft-fernhollow-u-7-7" "half written")

                            log at =
                                Page.GotThread 0 (Ok (opened [ mine 1 (1000000 - at) "was taken", theirs 2 1000000 "was not" ]))
                        in
                        [ ( (step (log 119000) back).draft, Page.notSent (step (log 119000) back) 7 )
                        , ( (step (log 121000) back).draft, Page.notSent (step (log 121000) back) 7 )
                        ]
                            |> Expect.equal
                                [ ( "was not\n\nhalf written", True )
                                , ( "was taken\n\nwas not\n\nhalf written", True )
                                ]
                , test "all of them in the log: the box is as it was kept, the mark goes, and their key is forgotten" <|
                    \_ ->
                        let
                            back =
                                page (Route.Thread 7) |> step (stashed "av-unsent-fernhollow-u-7-7" "[\"was taken\"]")

                            log =
                                Page.GotThread 0 (Ok (opened [ mine 1 0 "was taken" ]))
                        in
                        ( (step log back).draft, Page.notSent (step log back) 7, Page.written log back )
                            |> Expect.equal ( "", False, [ { key = "av-unsent-fernhollow-u-7-7", value = "" } ] )
                , test "a failed message of this page marks its thread's row until it is discarded" <|
                    \_ ->
                        let
                            lost =
                                page (Route.Thread 7) |> step (write 7 "to send") |> step (Page.Composed True) |> failed

                            sending =
                                page (Route.Thread 7) |> step (write 7 "to send") |> step (Page.Composed True)
                        in
                        [ Page.notSent sending 7, Page.notSent lost 7, Page.notSent lost 8, Page.notSent (List.foldl (\p m -> step (Page.Discard p.ref) m) lost lost.pending) 7 ]
                            |> Expect.equal [ False, True, False, False ]
                ]
            , describe "a thread started about a search"
                [ test "the new thread's box takes the search's words; words already there are kept, after them" <|
                    \_ ->
                        (page Route.Inbox
                            |> step Page.NewThread
                            |> step (Page.DraftChanged (Just New) "my own words")
                            |> step Page.Back
                            |> about "crop"
                        ).draft
                            |> Expect.equal "crop\n\nmy own words"
                , test "words the device kept for the new thread, not yet read by this page, are kept too" <|
                    \_ ->
                        let
                            started =
                                page (Route.Search "q=crop") |> step (Page.DeskMsg Desk.Start)
                        in
                        ( ( Set.member 0 (page (Route.Search "q=crop")).asked, Set.member 0 started.asked ), (started |> step (stashed "av-draft-fernhollow-u-7-0" "kept from before")).draft )
                            |> Expect.equal ( ( False, True ), "crop\n\nkept from before" )
                ]
            , test "over a keyboard the box is capped, the chips are away with an empty box and a full one, and Enter says enter" <|
                \_ ->
                    let
                        over =
                            page (Route.Thread 7) |> step (measured (phone 257))
                    in
                    Expect.all
                        [ \_ -> over |> Page.view |> Query.fromHtml |> Query.find [ class "av-chips" ] |> Query.has [ class "is-away" ]
                        , \_ -> over |> step (write 7 "words") |> Page.view |> Query.fromHtml |> Query.find [ class "av-chips" ] |> Query.has [ class "is-away" ]
                        , \_ ->
                            over
                                |> step (write 7 "words")
                                |> Page.view
                                |> Query.fromHtml
                                |> Query.find [ id "av-input" ]
                                |> Query.has [ style "max-height" "112px", attribute (Html.Attributes.attribute "enterkeyhint" "enter") ]
                        ]
                        ()
            , test "at a desk Enter says send and the chips are there" <|
                \_ ->
                    page (Route.Thread 7)
                        |> step (write 7 "words")
                        |> Page.view
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ id "av-input" ] >> Query.has [ attribute (Html.Attributes.attribute "enterkeyhint" "send") ]
                            , Query.find [ class "av-chips" ] >> Query.hasNot [ class "is-away" ]
                            ]
            ]
        ]
