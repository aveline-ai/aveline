module Workspace.Form exposing (Draft, Msg(..), Pick, asked, decodeDraft, empty, encodeAnswers, encodeDraft, ignored, stashKey, update, view)

{-| An agent's questions in the thread (docs/client.md, "Questions in the
chat"): one question at a time, the headers a row of chips that says how
far along the person is (tap one to go there), Back and Next, and a last
step to look it over and send; a single question is its options and Send.
Each question offers its options as tap rows and always the person's own
words; any question may be skipped. Every step is laid in the same cell,
so the form keeps the height of its tallest step and nothing moves as a
person steps or picks. Answered, it folds to what was chosen and who
answered; withdrawn, to a quiet line.

This is never a card: no ref, no Ship it; what a person sends here is
their words to the agent, never an approval.

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Ui.Field as Field
import Workspace.Api exposing (Form, FormQuestion)


{-| What a person has picked for one question: options, their own words,
or skipped.
-}
type alias Pick =
    { choices : List String, other : String, skipped : Bool }


{-| A form being answered: the step shown (the questions, then the review
at `List.length questions`), the picks, and whether it is being sent.
-}
type alias Draft =
    { step : Int
    , picks : Dict Int Pick
    , sending : Bool
    , error : Maybe String
    }


empty : Draft
empty =
    { step = 0, picks = Dict.empty, sending = False, error = Nothing }


type Msg
    = Choose Int String
    | Other Int String
    | Skip Int
    | Step Int
    | Send
    | Key String


emptyPick : Pick
emptyPick =
    { choices = [], other = "", skipped = False }


pickOf : Int -> Draft -> Pick
pickOf n draft =
    Dict.get n draft.picks |> Maybe.withDefault emptyPick


answered : Pick -> Bool
answered p =
    p.choices /= [] || String.trim p.other /= ""


{-| A pick, a word, a skip or a step. `Send` and `Key` are the page's to
act on (it knows how to send; a key it turns into one of these).
-}
update : Form -> Msg -> Draft -> Draft
update form msg draft =
    let
        question n =
            List.drop n form.questions |> List.head

        set n f =
            { draft | picks = Dict.insert n (f (pickOf n draft)) draft.picks, error = Nothing }

        last =
            List.length form.questions
    in
    case msg of
        Choose n label ->
            case question n of
                Just q ->
                    set n
                        (\p ->
                            if q.multi then
                                { p
                                    | choices =
                                        if List.member label p.choices then
                                            List.filter ((/=) label) p.choices

                                        else
                                            p.choices ++ [ label ]
                                    , skipped = False
                                }

                            else
                                -- One answer: an option, or their own words.
                                { p | choices = [ label ], other = "", skipped = False }
                        )

                Nothing ->
                    draft

        Other n words ->
            case question n of
                Just q ->
                    set n
                        (\p ->
                            { p
                                | other = String.left 500 words
                                , choices =
                                    if q.multi || String.trim words == "" then
                                        p.choices

                                    else
                                        []
                                , skipped = False
                            }
                        )

                Nothing ->
                    draft

        Skip n ->
            let
                skipped =
                    set n (\_ -> { emptyPick | skipped = True })
            in
            { skipped | step = min last (n + 1) }

        Step n ->
            { draft | step = clamp 0 last n, error = Nothing }

        Send ->
            draft

        Key _ ->
            draft


{-| The answers as the door takes them, one a question in order.
-}
encodeAnswers : Form -> Draft -> Enc.Value
encodeAnswers form draft =
    Enc.list
        (\n ->
            let
                p =
                    pickOf n draft
            in
            if p.skipped || not (answered p) then
                Enc.object [ ( "skipped", Enc.bool True ) ]

            else
                Enc.object
                    (( "choices", Enc.list Enc.string p.choices )
                        :: (if String.trim p.other /= "" then
                                [ ( "other", Enc.string (String.trim p.other) ) ]

                            else
                                []
                           )
                    )
        )
        (List.range 0 (List.length form.questions - 1))


{-| Where this browser keeps a reader's half-answered form (it survives a
reload): the account's id in the key, so two accounts in one browser
never see each other's.
-}
stashKey : String -> Int -> String
stashKey me formId =
    "av-form-" ++ me ++ "-" ++ String.fromInt formId


encodeDraft : Draft -> String
encodeDraft draft =
    Enc.encode 0
        (Enc.object
            [ ( "step", Enc.int draft.step )
            , ( "picks"
              , Enc.list
                    (\( n, p ) ->
                        Enc.object
                            [ ( "n", Enc.int n )
                            , ( "choices", Enc.list Enc.string p.choices )
                            , ( "other", Enc.string p.other )
                            , ( "skipped", Enc.bool p.skipped )
                            ]
                    )
                    (Dict.toList draft.picks)
              )
            ]
        )


decodeDraft : String -> Maybe Draft
decodeDraft text =
    D.decodeString
        (D.map2 (\step picks -> { empty | step = step, picks = Dict.fromList picks })
            (D.field "step" D.int)
            (D.field "picks"
                (D.list
                    (D.map4 (\n c o s -> ( n, { choices = c, other = o, skipped = s } ))
                        (D.field "n" D.int)
                        (D.field "choices" (D.list D.string))
                        (D.field "other" D.string)
                        (D.field "skipped" D.bool)
                    )
                )
            )
        )
        text
        |> Result.toMaybe



-- VIEW


{-| The form: open (to answer), answered (what was chosen, by whom) or
withdrawn. `toMsg` wraps its messages; `answeredMark` says who answered
(a person or an agent, `Workspace.Actor.chip`) after `answeredLine`, the "Answered by
<name> · <time>" words.
-}
view : { toMsg : Msg -> msg, answeredLine : String, answeredMark : Html msg } -> Form -> Draft -> Html msg
view cfg form draft =
    case form.state of
        "answered" ->
            summary cfg form

        "withdrawn" ->
            Html.div [ class "av-form is-withdrawn", A.attribute "data-form" (String.fromInt form.id) ]
                [ Html.p [ class "av-form-eyebrow" ] [ Html.text "Questions" ]
                , Html.p [ class "av-form-quiet" ] [ Html.text ("Withdrawn by the agent · " ++ String.join ", " (List.map .header form.questions)) ]
                ]

        _ ->
            open cfg form draft


{-| What a form that is no longer open asked, in full: each question's
words and its choices. Shown under the form of a message a search found
(the Search Desk's pane, a thread opened from it), so the words found
are there to be read: an answered form shows only its headers and the
answers, a withdrawn one its headers. Nothing for an open form, which
shows its questions itself.
-}
asked : Form -> Html msg
asked form =
    if form.state /= "answered" && form.state /= "withdrawn" then
        Html.text ""

    else
        Html.div [ class "av-form-asked", A.attribute "data-form-asked" (String.fromInt form.id) ]
            (Html.p [ class "av-form-eyebrow" ] [ Html.text "What was asked" ]
                :: List.map
                    (\q ->
                        Html.p [ class "av-form-asked-q" ]
                            [ Html.b [] [ Html.text q.header ]
                            , Html.text (" · " ++ q.question)
                            , Html.span [ class "av-form-quiet" ] [ Html.text (" (" ++ String.join ", " (List.map .label q.options) ++ ")") ]
                            ]
                    )
                    form.questions
            )


summary : { toMsg : Msg -> msg, answeredLine : String, answeredMark : Html msg } -> Form -> Html msg
summary cfg form =
    Html.div [ class "av-form is-answered", A.attribute "data-form" (String.fromInt form.id) ]
        [ Html.p [ class "av-form-eyebrow" ] [ Html.text "Answered" ]
        , Html.dl [ class "av-form-summary" ]
            (List.map2
                (\q a ->
                    Html.div [ class "av-form-summary-row" ]
                        [ Html.dt [] [ Html.text q.header ]
                        , Html.dd [ classList [ ( "is-skipped", a.skipped ) ] ] [ Html.text (answerWords a) ]
                        ]
                )
                form.questions
                (form.answers ++ List.repeat (List.length form.questions) { choices = [], other = Nothing, skipped = True })
            )
        , Html.p [ class "av-form-quiet" ] [ Html.text cfg.answeredLine, cfg.answeredMark ]
        ]


answerWords : { a | choices : List String, other : Maybe String, skipped : Bool } -> String
answerWords a =
    if a.skipped then
        "Skipped"

    else
        String.join ", " (a.choices ++ (a.other |> Maybe.map (\o -> [ "“" ++ o ++ "”" ]) |> Maybe.withDefault []))


pickWords : Pick -> String
pickWords p =
    if p.skipped || not (answered p) then
        "Skipped"

    else
        String.join ", "
            (p.choices
                ++ (if String.trim p.other /= "" then
                        [ "“" ++ String.trim p.other ++ "”" ]

                    else
                        []
                   )
            )


open : { toMsg : Msg -> msg, answeredLine : String, answeredMark : Html msg } -> Form -> Draft -> Html msg
open cfg form draft =
    let
        fid =
            String.fromInt form.id

        count =
            List.length form.questions

        single =
            count == 1

        reviewing =
            draft.step >= count && not single

        canSend =
            List.any (\n -> answered (pickOf n draft)) (List.range 0 (count - 1))

        layer n content =
            Html.div
                [ class "av-form-step"
                , classList [ ( "is-on", draft.step == n || (single && n == 0) ) ]
                , A.attribute "aria-hidden"
                    (if draft.step == n || (single && n == 0) then
                        "false"

                     else
                        "true"
                    )
                ]
                content
    in
    Html.section
        [ class "av-form"
        , classList [ ( "is-single", single ) ]
        , id ("av-form-" ++ fid)
        , A.attribute "data-form" fid
        , A.attribute "aria-label" "Questions from the agent"
        , E.on "keydown" (keyDecoder |> D.map (Key >> cfg.toMsg))
        ]
        [ Html.p [ class "av-form-eyebrow" ]
            [ Html.text
                (if single then
                    "Question"

                 else
                    String.fromInt count ++ " questions"
                )
            ]
        , case form.intro of
            Just intro ->
                Html.p [ class "av-form-intro" ] [ Html.text intro ]

            Nothing ->
                Html.text ""
        , if single then
            Html.text ""

          else
            Html.div [ class "av-form-chips", A.attribute "role" "tablist", A.attribute "aria-label" "Questions" ]
                (List.indexedMap
                    (\n q ->
                        let
                            p =
                                pickOf n draft
                        in
                        Html.button
                            [ A.type_ "button"
                            , class "av-form-chip"
                            , classList [ ( "is-on", draft.step == n ), ( "is-done", answered p ), ( "is-skipped", p.skipped ) ]
                            , A.attribute "role" "tab"
                            , A.attribute "aria-selected"
                                (if draft.step == n then
                                    "true"

                                 else
                                    "false"
                                )
                            , E.onClick (cfg.toMsg (Step n))
                            ]
                            [ Html.text q.header ]
                    )
                    form.questions
                    ++ [ Html.button
                            [ A.type_ "button"
                            , class "av-form-chip is-review"
                            , classList [ ( "is-on", reviewing ) ]
                            , A.attribute "role" "tab"
                            , E.onClick (cfg.toMsg (Step count))
                            ]
                            [ Html.text "Review" ]
                       ]
                )
        , Html.div [ class "av-form-stack" ]
            (List.indexedMap (\n q -> layer n (questionView cfg fid n q (pickOf n draft))) form.questions
                ++ (if single then
                        []

                    else
                        [ layer count (reviewView cfg fid form draft) ]
                   )
            )
        , Html.p [ class "av-form-error", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" draft.error) ]
        , Html.p [ class "av-form-quiet av-form-to" ] [ Html.text "Your answers go to the agent." ]
        , Html.div [ class "av-form-foot" ]
            (if single then
                [ Html.span [] []
                , sendButton cfg fid draft canSend
                ]

             else if reviewing then
                [ Html.button [ A.type_ "button", class "av-btn-secondary av-form-back", E.onClick (cfg.toMsg (Step (count - 1))) ] [ Html.text "Back" ]
                , sendButton cfg fid draft canSend
                ]

             else
                [ Html.button
                    [ A.type_ "button"
                    , class "av-link-btn av-form-skip"
                    , E.onClick (cfg.toMsg (Skip draft.step))
                    ]
                    [ Html.text "Skip" ]
                , Html.span [ class "av-form-nav" ]
                    [ Html.button
                        [ A.type_ "button"
                        , class "av-btn-secondary av-form-back"
                        , A.disabled (draft.step == 0)
                        , E.onClick (cfg.toMsg (Step (draft.step - 1)))
                        ]
                        [ Html.text "Back" ]
                    , Html.button
                        [ A.type_ "button"
                        , class "av-btn-primary av-form-next"
                        , E.onClick (cfg.toMsg (Step (draft.step + 1)))
                        ]
                        [ Html.text
                            (if draft.step == count - 1 then
                                "Review"

                             else
                                "Next"
                            )
                        ]
                    ]
                ]
            )
        ]


sendButton : { toMsg : Msg -> msg, answeredLine : String, answeredMark : Html msg } -> String -> Draft -> Bool -> Html msg
sendButton cfg fid draft canSend =
    Html.button
        [ A.type_ "button"
        , class "av-btn-primary av-form-send"
        , id ("av-form-send-" ++ fid)
        , A.disabled (draft.sending || not canSend)
        , E.onClick (cfg.toMsg Send)
        ]
        [ Html.text
            (if draft.sending then
                "Sending..."

             else
                "Send answers"
            )
        ]


questionView : { toMsg : Msg -> msg, answeredLine : String, answeredMark : Html msg } -> String -> Int -> FormQuestion -> Pick -> List (Html msg)
questionView cfg fid n q p =
    let
        role =
            if q.multi then
                "checkbox"

            else
                "radio"

        qid =
            "av-form-" ++ fid ++ "-q-" ++ String.fromInt n
    in
    [ Html.h3 [ class "av-form-question", id qid, A.tabindex -1 ] [ Html.text q.question ]
    , Html.p [ class "av-form-hint" ]
        [ Html.text
            (if q.multi then
                "Choose any that apply, or say your own."

             else
                "Choose one, or say your own."
            )
        ]
    , Html.div
        [ class "av-form-options"
        , A.attribute "role"
            (if q.multi then
                "group"

             else
                "radiogroup"
            )
        , A.attribute "aria-labelledby" qid
        ]
        (List.indexedMap
            (\i o ->
                let
                    on =
                        List.member o.label p.choices
                in
                Html.button
                    [ A.type_ "button"
                    , class "av-form-option"
                    , classList [ ( "is-on", on ), ( "is-multi", q.multi ) ]
                    , A.attribute "role" role
                    , A.attribute "aria-checked"
                        (if on then
                            "true"

                         else
                            "false"
                        )
                    , E.onClick (cfg.toMsg (Choose n o.label))
                    ]
                    [ Html.span [ class "av-form-mark", A.attribute "aria-hidden" "true" ] []
                    , Html.span [ class "av-form-option-words" ]
                        [ Html.span [ class "av-form-option-label" ]
                            [ Html.text o.label
                            , if o.recommended then
                                Html.span [ class "av-form-recommended" ] [ Html.text " (Recommended)" ]

                              else
                                Html.text ""
                            ]
                        , case o.description of
                            Just d ->
                                Html.span [ class "av-form-option-desc" ] [ Html.text d ]

                            Nothing ->
                                Html.text ""
                        ]
                    , Html.span [ class "av-form-key", A.attribute "aria-hidden" "true" ] [ Html.text (String.fromInt (i + 1)) ]
                    ]
            )
            q.options
            ++ [ Html.label [ class "av-form-other", classList [ ( "is-on", String.trim p.other /= "" ) ] ]
                    [ Html.span [ class "av-form-mark", A.attribute "aria-hidden" "true" ] []
                    , Html.span [ class "av-sr-only" ] [ Html.text "Your own answer" ]
                    , Field.view
                        { id = qid ++ "-other"
                        , kind = Field.Words
                        , named = Field.ByLabel
                        , look = "av-form-other-input"
                        , value = p.other
                        , onInput = Other n >> cfg.toMsg
                        , attrs = [ A.placeholder "Other: say it in your own words", A.maxlength 500, A.attribute "enterkeyhint" "next" ]
                        }
                    ]
               ]
        )
    ]


reviewView : { toMsg : Msg -> msg, answeredLine : String, answeredMark : Html msg } -> String -> Form -> Draft -> List (Html msg)
reviewView cfg fid form draft =
    [ Html.h3 [ class "av-form-question", id ("av-form-" ++ fid ++ "-q-" ++ String.fromInt (List.length form.questions)), A.tabindex -1 ] [ Html.text "Look it over, then send" ]
    , Html.div [ class "av-form-review" ]
        (List.indexedMap
            (\n q ->
                let
                    p =
                        pickOf n draft
                in
                Html.button [ A.type_ "button", class "av-form-review-row", E.onClick (cfg.toMsg (Step n)) ]
                    [ Html.span [ class "av-form-review-head" ] [ Html.text q.header ]
                    , Html.span [ class "av-form-review-answer", classList [ ( "is-skipped", not (answered p) ) ] ] [ Html.text (pickWords p) ]
                    ]
            )
            form.questions
        )
    ]


{-| A key pressed in the form: a digit picks, Enter goes on, the arrows
step; never while typing in the own-words field, and a digit or Enter on
a focused button (an option, a chip, Back) is that button's own press.
-}
keyDecoder : D.Decoder String
keyDecoder =
    D.map2 Tuple.pair (D.field "key" D.string) (D.at [ "target", "tagName" ] D.string)
        |> D.andThen
            (\( key, tag ) ->
                if ignored key tag then
                    D.fail "the element's own"

                else
                    D.succeed key
            )


{-| Whether the form leaves a key to the element that has it.
-}
ignored : String -> String -> Bool
ignored key tag =
    tag == "INPUT" || tag == "TEXTAREA" || (tag == "BUTTON" && (key == "Enter" || key == " " || String.toInt key /= Nothing))
