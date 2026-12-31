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
import Test exposing (Test, describe, fuzz, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, style)
import Workspace.Composer as Composer exposing (Place(..))
import Workspace.Config as Config
import Workspace.Http as Http
import Workspace.Page as Page
import Workspace.Route as Route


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
elsewhere : String -> Maybe String -> Maybe String -> Page.Msg
elsewhere key old new =
    let
        words =
            Maybe.map E.string >> Maybe.withDefault E.null
    in
    told "stash_changed" (E.object [ ( "key", E.string key ), ( "value", words new ), ( "old", words old ) ])


write : Int -> String -> Page.Msg
write thread words =
    Page.DraftChanged (Just (Thread thread)) words


{-| A message of thread 7's failed (the server never answered).
-}
failed : Page.Model -> Page.Model
failed model =
    List.foldl (\p m -> step (Page.Sent p.ref (Err Http.NetworkError)) m) model model.pending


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
                    Composer.read (Dict.get 3 (Composer.kept { drafts = Dict.singleton 3 words, unsent = [] }))
                        |> Expect.equal
                            (if String.trim words == "" then
                                ""

                             else
                                words
                            )
            , test "only space is nothing kept, and nothing kept is an empty box" <|
                \_ ->
                    ( Composer.kept { drafts = Dict.singleton 3 "  \n ", unsent = [] }, Composer.read Nothing ) |> Expect.equal ( Dict.empty, "" )
            , test "the words of a message not yet answered are kept, before what is in the box" <|
                \_ ->
                    Composer.kept { drafts = Dict.fromList [ ( 3, "next" ), ( 4, "four" ) ], unsent = [ ( 3, "sent" ), ( 5, "five" ), ( 3, "" ) ] }
                        |> Expect.equal (Dict.fromList [ ( 3, "sent\n\nnext" ), ( 4, "four" ), ( 5, "five" ) ])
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
            , test "in another tab: a box still holding what was kept follows; one written in since does not" <|
                \_ ->
                    [ Composer.follows { box = "words", old = Just "words", new = Nothing }
                    , Composer.follows { box = "words", old = Just "words", new = Just "words and more" }
                    , Composer.follows { box = "words, edited", old = Just "words", new = Nothing }
                    , Composer.follows { box = "", old = Nothing, new = Just "written there" }
                    , Composer.follows { box = "words", old = Just "words", new = Just "words" }
                    ]
                        |> Expect.equal [ Just "", Just "words and more", Nothing, Just "written there", Nothing ]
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
            , test "sent, the box is empty and the words stay kept until the send is answered; failed, they are still kept" <|
                \_ ->
                    let
                        sent =
                            page (Route.Thread 7) |> step (write 7 "to send") |> step (Page.Composed True)

                        kept m =
                            Dict.get 7 (Page.draftsKept m)
                    in
                    [ ( sent.draft, kept sent ), ( (failed sent).draft, kept (failed sent) ) ]
                        |> Expect.equal [ ( "", Just "to send" ), ( "", Just "to send" ) ]
            , test "a failed message discarded is forgotten; words written after it are kept with it" <|
                \_ ->
                    let
                        lost =
                            page (Route.Thread 7) |> step (write 7 "to send") |> step (Page.Composed True) |> failed

                        discarded =
                            List.foldl (\p m -> step (Page.Discard p.ref) m) lost lost.pending
                    in
                    ( Dict.get 7 (Page.draftsKept discarded), Dict.get 7 (Page.draftsKept (step (write 7 "and then") lost)) )
                        |> Expect.equal ( Nothing, Just "to send\n\nand then" )
            , test "a message on its way stays with its thread: it is not drawn in another, and its words are not put back in the box" <|
                \_ ->
                    let
                        away =
                            page (Route.Thread 7) |> step (write 7 "to send") |> step (Page.Composed True) |> go (Route.Thread 8)

                        back =
                            away |> go (Route.Thread 7) |> step (stashed "av-draft-fernhollow-u-7-7" "to send")
                    in
                    ( List.length (Page.pendingHere away), List.length (Page.pendingHere back), back.draft )
                        |> Expect.equal ( 0, 1, "" )
            , test "sent in another tab: a box still holding the words empties; one written in since is left" <|
                \_ ->
                    let
                        gone =
                            elsewhere "av-draft-fernhollow-u-7-7" (Just "words") Nothing
                    in
                    ( (page (Route.Thread 7) |> step (write 7 "words") |> step gone).draft
                    , (page (Route.Thread 7) |> step (write 7 "words, edited") |> step gone).draft
                    )
                        |> Expect.equal ( "", "words, edited" )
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
