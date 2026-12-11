module FormTest exposing (suite)

{-| Questions in the chat (docs/client.md, "Questions in the chat"): one
question at a time with the headers as chips, a review step and Send; a
single question is its options and Send; answered, a summary; withdrawn,
a quiet line. A tab still running the last release's decoders reads a
message carrying a form (the form is skipped; its words remain).
-}

import Dict
import Expect
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import OldApi
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, containing, text)
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Form as Form
import Workspace.Page as Page
import Workspace.Route as Route


q : String -> Bool -> List String -> W.FormQuestion
q header multi labels =
    { header = header
    , question = header ++ "?"
    , multi = multi
    , options = List.indexedMap (\i l -> { label = l, description = Just ("About " ++ l), recommended = i == 0 }) labels
    }


form : List W.FormQuestion -> W.Form
form questions =
    { id = 5, intro = Just "Before I start.", questions = questions, state = "open", answers = [], answeredAt = Nothing, answeredBy = Nothing }


six : W.Form
six =
    form (List.map (\h -> q h False [ "A", "B", "C" ]) [ "Look", "Sounds", "Size", "Pace", "Names", "Ends" ])


draw : W.Form -> Form.Draft -> Query.Single Form.Msg
draw f d =
    Form.view { toMsg = identity, answeredLine = "Answered by Ann" } f d |> Query.fromHtml


suite : Test
suite =
    describe "Questions in the chat"
        [ test "six questions: chips for each and Review, one step shown, the others laid in the same cell" <|
            \_ ->
                draw six Form.empty
                    |> Expect.all
                        [ Query.findAll [ class "av-form-chip" ] >> Query.count (Expect.equal 7)
                        , Query.findAll [ class "av-form-step" ] >> Query.count (Expect.equal 7)
                        , Query.findAll [ attribute (Html.Attributes.attribute "aria-hidden" "false") ] >> Query.count (Expect.equal 1)
                        , Query.find [ attribute (Html.Attributes.attribute "aria-hidden" "false") ] >> Query.has [ text "Look?", text "(Recommended)", text "About A" ]
                        , Query.has [ text "Next", text "Skip" ]
                        , Query.findAll [ class "av-form-option", attribute (Html.Attributes.attribute "role" "radio") ] >> Query.count (Expect.equal 18)
                        ]
        , test "picking marks the option and the chip; the review lists each answer and Send" <|
            \_ ->
                let
                    d =
                        Form.empty
                            |> Form.update six (Form.Choose 0 "B")
                            |> Form.update six (Form.Skip 1)
                            |> Form.update six (Form.Other 2 "Huge")
                            |> Form.update six (Form.Step 6)
                in
                draw six d
                    |> Expect.all
                        [ Query.find [ attribute (Html.Attributes.attribute "aria-hidden" "false") ] >> Query.has [ text "Look it over, then send" ]
                        , Query.findAll [ class "av-form-review-row" ] >> Query.index 0 >> Query.has [ text "Look", text "B" ]
                        , Query.findAll [ class "av-form-review-row" ] >> Query.index 1 >> Query.has [ text "Skipped" ]
                        , Query.findAll [ class "av-form-review-row" ] >> Query.index 2 >> Query.has [ text "“Huge”" ]
                        , Query.findAll [ class "av-form-chip", class "is-done" ] >> Query.count (Expect.equal 2)
                        , Query.find [ class "av-form-send" ] >> Query.has [ text "Send answers" ]
                        , \_ ->
                            Form.encodeAnswers six d
                                |> E.encode 0
                                |> Expect.equal """[{"choices":["B"]},{"skipped":true},{"choices":[],"other":"Huge"},{"skipped":true},{"skipped":true},{"skipped":true}]"""
                        ]
        , test "one answer a single-select question: a choice replaces the words, words replace the choice; multi keeps both" <|
            \_ ->
                let
                    f =
                        form [ q "Look" False [ "A", "B" ], q "Sounds" True [ "Pops", "Clicks" ] ]

                    d =
                        Form.empty
                            |> Form.update f (Form.Choose 0 "A")
                            |> Form.update f (Form.Other 0 "Mine")
                            |> Form.update f (Form.Choose 1 "Pops")
                            |> Form.update f (Form.Choose 1 "Clicks")
                            |> Form.update f (Form.Other 1 "chime")
                in
                Form.encodeAnswers f d
                    |> E.encode 0
                    |> Expect.equal """[{"choices":[],"other":"Mine"},{"choices":["Pops","Clicks"],"other":"chime"}]"""
        , test "one question: its options, the own-words row and Send; no chips, no Next" <|
            \_ ->
                draw (form [ q "Look" False [ "A", "B" ] ]) Form.empty
                    |> Expect.all
                        [ Query.findAll [ class "av-form-chip" ] >> Query.count (Expect.equal 0)
                        , Query.has [ text "Send answers" ]
                        , Query.hasNot [ text "Next" ]
                        , Query.find [ class "av-form-other-input" ] >> Query.has [ attribute (Html.Attributes.placeholder "Other: say it in your own words") ]
                        ]
        , test "answered: what was chosen and who answered; withdrawn: a quiet line" <|
            \_ ->
                let
                    f =
                        form [ q "Look" False [ "A", "B" ], q "Sounds" True [ "Pops" ] ]
                in
                Expect.all
                    [ \_ ->
                        draw { f | state = "answered", answers = [ { choices = [ "A" ], other = Nothing, skipped = False }, { choices = [], other = Nothing, skipped = True } ] } Form.empty
                            |> Expect.all
                                [ Query.find [ class "av-form-summary" ] >> Query.has [ text "Look", text "A", text "Skipped" ]
                                , Query.has [ text "Answered by Ann" ]
                                , Query.hasNot [ class "av-form-option" ]
                                ]
                    , \_ -> draw { f | state = "withdrawn" } Form.empty |> Query.has [ text "Withdrawn by the agent · Look, Sounds" ]
                    ]
                    ()
        , test "a draft is kept under the account and the form, so two accounts in one browser never share one" <|
            \_ ->
                Expect.all
                    [ \_ -> Form.stashKey "u-ann" 5 |> Expect.equal "av-form-u-ann-5"
                    , \_ -> Form.stashKey "u-bo" 5 |> Expect.notEqual (Form.stashKey "u-ann" 5)
                    ]
                    ()
        , test "a cold thread load asks for each open form's draft under the account the thread's page names" <|
            \_ ->
                let
                    message =
                        { id = 9, threadId = 7, kind = "text", author = W.Agent W.deployer, body = "2 questions from the agent", replies = [], card = Nothing, images = [], at = 1000, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Just six, answersTo = Nothing, grid = Nothing }

                    thread =
                        { id = 7, title = "here", lastMessageMs = 9000, lastMessageId = 9, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }

                    cold =
                        Page.init Config.defaults (Route.Thread 7) |> Tuple.first

                    ( landed, _, _ ) =
                        Page.update (Page.GotThread (Ok { role = "member", me = "u-ann", thread = thread, shortcuts = [], messages = [ message ], more = False, people = [], reactionKinds = [], docEvents = [] })) cold
                in
                Expect.all
                    [ \_ -> Page.draftKeys cold [ message ] |> Expect.equal []
                    , \_ -> Page.draftKeys landed [ message ] |> Expect.equal [ "av-form-u-ann-5" ]
                    ]
                    ()
        , test "a digit or Enter on a focused button is the button's; the own-words field keeps every key" <|
            \_ ->
                Expect.all
                    [ \_ -> Form.ignored "Enter" "BUTTON" |> Expect.equal True
                    , \_ -> Form.ignored "2" "BUTTON" |> Expect.equal True
                    , \_ -> Form.ignored "ArrowRight" "BUTTON" |> Expect.equal False
                    , \_ -> Form.ignored "Enter" "INPUT" |> Expect.equal True
                    , \_ -> Form.ignored "2" "SECTION" |> Expect.equal False
                    ]
                    ()
        , test "a draft kept in this browser comes back as it was" <|
            \_ ->
                let
                    d =
                        Form.empty |> Form.update six (Form.Choose 0 "B") |> Form.update six (Form.Step 3)
                in
                Form.decodeDraft (Form.encodeDraft d)
                    |> Maybe.map (\back -> ( back.step, Dict.toList back.picks ))
                    |> Expect.equal (Just ( d.step, Dict.toList d.picks ))
        , test "the last release's decoders read a message carrying a form: its words stay" <|
            \_ ->
                D.decodeString OldApi.messageDecoder formMessage
                    |> Result.map .body
                    |> Expect.equal (Ok "2 questions from the agent")
        , test "the new decoder reads the form" <|
            \_ ->
                D.decodeString W.messageDecoder formMessage
                    |> Result.map (.form >> Maybe.map (.questions >> List.map .header))
                    |> Expect.equal (Ok (Just [ "Look", "Sounds" ]))
        ]


formMessage : String
formMessage =
    """{"id":1,"thread_id":7,"kind":"text","author":{"kind":"agent","agent_id":null,"name":"Agent"},"body":"2 questions from the agent","replies":[],"card":null,"images":[],"at_ms":1000,"client_ref":null,"aside":false,"tags":[],"reactions":[],"refs":[],"handover_ref":null,"links":[],"form":{"id":5,"intro":null,"questions":[{"header":"Look","question":"Which?","multi":false,"options":[{"label":"A","description":null,"recommended":true},{"label":"B","description":null,"recommended":false}]},{"header":"Sounds","question":"Which?","multi":true,"options":[{"label":"Pops","description":null,"recommended":false},{"label":"Clicks","description":null,"recommended":false}]}],"state":"open","answers":null,"answered_at_ms":null,"answered_by":null},"answers_to":null}"""
