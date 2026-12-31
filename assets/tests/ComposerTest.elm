module ComposerTest exposing (suite)

{-| The composer's rules (docs/client.md, "The composer on a phone" and "A
draft for each thread"): how tall the box may grow over a keyboard, what
gives way to it, what Enter says, where the caret goes after a send, and
that words written in one thread are never in another's box.
-}

import Expect
import Fuzz
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, fuzz, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, style)
import Workspace.Composer as Composer exposing (Place(..), Step(..))
import Workspace.Config as Config
import Workspace.Page as Page
import Workspace.Route as Route


desk : Composer.Seen
desk =
    { coarse = False, keyboard = False, room = 700, head = 52 }


{-| A phone with its keyboard up: `room` px for the head, the thread, the
chips and the box.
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
            , test "390 by 844 with 330 in view: the thread keeps its strip" <|
                \_ ->
                    -- 330 less the bar (56) and the foot's own (39)
                    Composer.cap (phone 235) False |> Expect.equal 112
            , test "320 by 568 with 250 in view: one line" <|
                \_ ->
                    Composer.cap (phone 155) False |> Expect.equal 45
            , test "a whole number of lines under the ceiling: 1 to 6 lines" <|
                \_ ->
                    List.map (\room -> Composer.cap (phone room) False) [ 155, 176, 198, 221, 243, 265, 268 ]
                        |> Expect.equal [ 45, 67, 90, 112, 134, 157, 160 ]
            , test "never under one line, however little room" <|
                \_ ->
                    Composer.cap (phone 83) False |> Expect.equal Composer.floor
            , fuzz (Fuzz.intRange 1 2000) "always between one line and the ceiling, and the thread keeps its strip when the box is over one line" <|
                \room ->
                    let
                        s =
                            phone room

                        cap =
                            Composer.cap s False
                    in
                    Expect.all
                        [ \_ -> cap |> Expect.atLeast Composer.floor
                        , \_ -> cap |> Expect.atMost Composer.ceiling
                        , \_ ->
                            if cap > Composer.floor + 1 then
                                (room
                                    - (if Composer.head s then
                                        52

                                       else
                                        0
                                      )
                                    - cap
                                )
                                    |> Expect.atLeast Composer.strip

                            else
                                Expect.pass
                        ]
                        ()
            ]
        , describe "what gives way to the keyboard"
            [ test "no keyboard: the chips and the head are there" <|
                \_ ->
                    ( Composer.chips desk True, Composer.chips desk False, Composer.head desk )
                        |> Expect.equal ( True, True, True )
            , test "keyboard up and nothing written: the chips stay while the thread keeps its strip" <|
                \_ ->
                    ( Composer.chips (phone 235) True, Composer.chips (phone 155) True )
                        |> Expect.equal ( True, False )
            , test "keyboard up and something written: the chips go" <|
                \_ ->
                    Composer.chips (phone 235) False |> Expect.equal False
            , test "with the chips there the box gives them their row" <|
                \_ ->
                    Composer.cap (phone 300) True |> Expect.equal 134
            , test "a phone on its side (170 in view): the head goes, the box is one line" <|
                \_ ->
                    ( Composer.head (phone 83), Composer.cap (phone 83) False, Composer.head (phone 155) )
                        |> Expect.equal ( False, 44, True )
            ]
        , describe "Enter and the caret"
            [ test "the Enter key says what it does" <|
                \_ ->
                    ( Composer.enterHint desk, Composer.enterHint (phone 235) )
                        |> Expect.equal ( "send", "enter" )
            , test "after a send the caret is back in the box at a desk and over a keyboard, not on a touch screen with none" <|
                \_ ->
                    ( Composer.refocus desk, Composer.refocus (phone 235), Composer.refocus { desk | coarse = True } )
                        |> Expect.equal ( True, True, False )
            , test "what is measured is read" <|
                \_ ->
                    D.decodeString Composer.seen """{"coarse":true,"keyboard":true,"room":235,"head":52}"""
                        |> Expect.equal (Ok (phone 235))
            ]
        , describe "a draft for each thread"
            [ test "the key names the workspace, the person and the thread; the new thread's box has its own" <|
                \_ ->
                    ( Composer.draftKey config (Thread 12), Composer.draftKey config New )
                        |> Expect.equal ( Just "av-draft-fernhollow-u-7-12", Just "av-draft-fernhollow-u-7-0" )
            , test "nobody known: nothing is kept" <|
                \_ ->
                    Composer.draftKey { config | readerId = "" } (Thread 12) |> Expect.equal Nothing
            , fuzz Fuzz.string "what is kept comes back as it was written" <|
                \words ->
                    if String.trim words == "" then
                        Composer.kept (Just (Composer.keep words)) |> Expect.equal ""

                    else
                        Composer.kept (Just (Composer.keep words)) |> Expect.equal words
            , test "only space is nothing kept, and nothing kept is an empty box" <|
                \_ ->
                    ( Composer.keep "  \n ", Composer.kept Nothing ) |> Expect.equal ( "", "" )
            , test "words that change where they are are written under their place" <|
                \_ ->
                    Composer.moved { from = Just (Thread 1), to = Just (Thread 1), was = "a", now = "ab" }
                        |> Expect.equal (Write (Thread 1) "ab")
            , test "nothing changed: nothing written" <|
                \_ ->
                    Composer.moved { from = Just (Thread 1), to = Just (Thread 1), was = "a", now = "a" }
                        |> Expect.equal Still
            , test "another thread: its own words are asked for, whatever was in the box" <|
                \_ ->
                    [ Composer.moved { from = Just (Thread 1), to = Just (Thread 2), was = "a", now = "a" }
                    , Composer.moved { from = Just (Thread 1), to = Just New, was = "a", now = "a" }
                    , Composer.moved { from = Nothing, to = Just (Thread 2), was = "a", now = "a" }
                    ]
                        |> Expect.equal [ Fetch (Thread 2), Fetch New, Fetch (Thread 2) ]
            , test "no composer: the box is emptied" <|
                \_ ->
                    Composer.moved { from = Just (Thread 1), to = Nothing, was = "a", now = "a" }
                        |> Expect.equal Empty
            ]
        , describe "on the page"
            [ test "words written in a thread are not in the next thread's box, nor in the new thread's" <|
                \_ ->
                    let
                        written =
                            page (Route.Thread 7) |> step (Page.DraftChanged "for seven")
                    in
                    ( written.draft, (go (Route.Thread 8) written).draft, (written |> step Page.NewThread |> go Route.Inbox).draft )
                        |> Expect.equal ( "for seven", "", "" )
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
                    (page (Route.Thread 7) |> step (Page.DraftChanged "new") |> step (stashed "av-draft-fernhollow-u-7-7" "old")).draft
                        |> Expect.equal "new"
            , test "back to the list from a thread, then another thread: an empty box" <|
                \_ ->
                    (page (Route.Thread 7) |> step (Page.DraftChanged "for seven") |> go Route.Inbox |> go (Route.Thread 9)).draft
                        |> Expect.equal ""
            , test "over a keyboard the box is capped, the chips go once something is written, and Enter says enter" <|
                \_ ->
                    page (Route.Thread 7)
                        |> step (measured (phone 235))
                        |> step (Page.DraftChanged "words")
                        |> Page.view
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ id "av-input" ] >> Query.has [ style "max-height" "112px", attribute (Html.Attributes.attribute "enterkeyhint" "enter") ]
                            , Query.find [ class "av-chips" ] >> Query.has [ class "is-away" ]
                            ]
            , test "at a desk Enter says send and the chips are there" <|
                \_ ->
                    page (Route.Thread 7)
                        |> step (Page.DraftChanged "words")
                        |> Page.view
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ id "av-input" ] >> Query.has [ attribute (Html.Attributes.attribute "enterkeyhint" "send") ]
                            , Query.find [ class "av-chips" ] >> Query.hasNot [ class "is-away" ]
                            ]
            ]
        ]
