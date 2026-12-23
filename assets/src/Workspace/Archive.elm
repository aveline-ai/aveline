module Workspace.Archive exposing
    ( Button
    , Draft
    , HeadConfig
    , Phase(..)
    , Reader
    , Tap(..)
    , ViewConfig
    , buttons
    , cardId
    , cardView
    , draftOf
    , edited
    , headView
    , live
    , liveCard
    , mayArchive
    , mayKeep
    , opensAt
    , overtaken
    , phase
    , questionsOf
    , saving
    , staleMs
    , titleOf
    , writtenAt
    )

{-| The archive card and an archived thread's head (docs/client.md, "The
archive card"). Pure but for the views: data in, data out.

A person asks whether a thread is ready to archive ("Archive?", a chip);
the card stands on their message, checking, until the agent answers:
ready (a summary and the questions the thread answers) or not ready
(what is still open). A tap archives the thread or leaves it open. The
card is one thing with states, and never an approval: its buttons are
not a ship card's, and nothing here calls an approval's door.

Who sees which button is decided here as the server decides it
(`Aveline.Chat.Archive.Rules`): archiving is for whoever may archive the
thread (its maker and every owner); keeping it open is theirs and the
asker's. The server decides again on every tap.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Workspace.Actor as Actor
import Workspace.Api as W
import Workspace.Icon as Icon


{-| What the card shows. `Stale`: checking, and no agent has answered for
ten minutes. `Other`: a state this client does not know (a later
server's): the message's words stand.
-}
type Phase
    = Checking
    | Stale
    | Ready
    | NotReady
    | Archived
    | Kept
    | Cancelled
    | Withdrawn
    | Other


{-| How long a card waits for an agent before "Archive without a summary".
-}
staleMs : Int
staleMs =
    600000


phase : Int -> W.ArchiveCard -> Phase
phase now card =
    case card.state of
        "checking" ->
            -- A clock not yet read (0) makes nothing stale.
            if now > 0 && now - card.askedMs >= staleMs then
                Stale

            else
                Checking

        "ready" ->
            Ready

        "not_ready" ->
            NotReady

        "archived" ->
            Archived

        "kept" ->
            Kept

        "cancelled" ->
            Cancelled

        "withdrawn" ->
            Withdrawn

        _ ->
            Other


{-| Whether a tap or the agent may still change it.
-}
live : W.ArchiveCard -> Bool
live card =
    List.member card.state [ "checking", "ready", "not_ready" ]


{-| The thread's live card among its messages here, with its message.
-}
liveCard : List W.Message -> Maybe ( W.Message, W.ArchiveCard )
liveCard messages =
    messages
        |> List.filterMap (\m -> m.archive |> Maybe.map (Tuple.pair m))
        |> List.filter (Tuple.second >> live)
        |> List.reverse
        |> List.head


{-| The reader, as far as the card asks: who they are, their role here,
and who started the thread (Nothing: an agent).
-}
type alias Reader =
    { me : String
    , role : String
    , startedBy : Maybe String
    }


{-| The thread's maker and every owner.
-}
mayArchive : Reader -> Bool
mayArchive reader =
    reader.role == "owner" || (reader.me /= "" && reader.startedBy == Just reader.me)


{-| Those, and whoever asked.
-}
mayKeep : Reader -> W.ArchiveCard -> Bool
mayKeep reader card =
    mayArchive reader || (reader.me /= "" && Maybe.map .id card.askedBy == Just reader.me)


type Tap
    = TapArchive
    | TapKeep


type alias Button =
    { tap : Tap
    , label : String
    , primary : Bool
    }


{-| The card's buttons for this reader, in the order they are drawn: the
wide one first. None on a closed card, and none for someone who may
neither archive nor keep it open.
-}
buttons : Reader -> Phase -> W.ArchiveCard -> List Button
buttons reader state card =
    let
        archive label primary =
            if mayArchive reader then
                [ { tap = TapArchive, label = label, primary = primary } ]

            else
                []

        keep label primary =
            if mayKeep reader card then
                [ { tap = TapKeep, label = label, primary = primary } ]

            else
                []
    in
    case state of
        Checking ->
            keep "Cancel" False

        Stale ->
            archive "Archive without a summary" False ++ keep "Cancel" False

        Ready ->
            archive "Archive" True ++ keep "Not yet" False

        NotReady ->
            keep "Keep open" True ++ archive "Archive anyway" False

        _ ->
            []


cardId : W.ArchiveCard -> String
cardId card =
    "av-acard-" ++ String.fromInt card.id


type alias ViewConfig msg =
    { reader : Reader
    , now : Int
    , clock : Int -> String

    -- The message it stands on: when, and whether it just arrived.
    , at : Int
    , messageId : Int
    , isNew : Bool

    -- A tap is on its way (any card's): the buttons wait.
    , busy : Bool

    -- Who answers a checking card: the thread's agent, by name.
    , agent : String
    , releasePath : String -> String
    , tap : Tap -> msg
    }


{-| The card's title: what it asks while it is live, and what became of
it once it is closed. A closed card never still asks.
-}
titleOf : Phase -> W.ArchiveCard -> String
titleOf state card =
    case state of
        Checking ->
            "Checking whether this thread is ready to archive"

        Stale ->
            "Checking whether this thread is ready to archive"

        Ready ->
            "Archive this thread?"

        NotReady ->
            "Not ready to archive yet"

        Archived ->
            "Thread archived"

        Kept ->
            "Kept open"

        Cancelled ->
            if card.answeredBy == Nothing then
                "Archive request closed"

            else
                "Archive request cancelled"

        Withdrawn ->
            "Archive card withdrawn"

        Other ->
            "Archive"


{-| The card. Its buttons keep their place while a tap is on its way.
-}
cardView : ViewConfig msg -> W.ArchiveCard -> Html msg
cardView config card =
    let
        state =
            phase config.now card

        asked =
            case card.askedBy of
                Just who ->
                    "Asked by " ++ who.name ++ ". "

                Nothing ->
                    ""

        filled =
            (case card.summary of
                Just summary ->
                    [ Html.p [ class "av-card-body av-acard-summary" ] [ Html.text summary ] ]

                Nothing ->
                    []
            )
                ++ chips card.questions
                ++ releasesLine config.releasePath card.releases

        stillOpen =
            [ Html.ul [ class "av-acard-open" ]
                (List.map
                    (\item -> Html.li [] [ Icon.icon "exclamation-triangle" Icon.S16, Html.span [] [ Html.text item ] ])
                    card.open
                )
            ]

        -- What the agent wrote, as it stands on a card that is closed.
        written =
            if card.open /= [] then
                stillOpen

            else
                filled

        title =
            titleOf state card

        body =
            case state of
                Checking ->
                    [ Html.p [ class "av-card-wait" ] [ Html.text (asked ++ config.agent ++ " answers here.") ]
                    , Html.div [ class "av-acard-skel", A.attribute "aria-hidden" "true" ] []
                    , Html.div [ class "av-acard-skel is-short", A.attribute "aria-hidden" "true" ] []
                    ]

                Stale ->
                    [ Html.p [ class "av-card-wait" ]
                        [ Html.text (asked ++ "No agent has answered for 10 minutes; this fills in when one does.") ]
                    ]

                Ready ->
                    filled

                NotReady ->
                    stillOpen

                Archived ->
                    [ Html.p [ class "av-acard-see" ]
                        [ Html.text
                            (if not card.threadArchived then
                                "This thread was opened again since. Its summary is kept."

                             else if card.summary == Nothing then
                                "Archived without a summary."

                             else
                                "The summary and the questions are at the top of this thread."
                            )
                        ]
                    ]

                Kept ->
                    written

                Cancelled ->
                    []

                Withdrawn ->
                    written

                Other ->
                    []

        by words =
            case card.answeredBy of
                Just who ->
                    [ Html.span [ class "av-stamp-words" ] [ Html.text (words ++ " by " ++ who.name ++ closed) ], Actor.chip Actor.Person ]

                Nothing ->
                    [ Html.span [ class "av-stamp-words" ] [ Html.text (words ++ closed) ] ]

        closed =
            case card.closedMs of
                Just at ->
                    " · " ++ config.clock at

                Nothing ->
                    ""

        shown =
            buttons config.reader state card

        -- Whoever may not archive reads who can, where the buttons would be.
        whoCan =
            if live card && not (mayArchive config.reader) then
                [ Html.p [ class "av-card-wait av-acard-who" ] [ Html.text "The thread's maker and the owners can archive it." ] ]

            else
                []

        foot =
            case state of
                Archived ->
                    [ Html.p [ class "av-stamp av-acard-stamp" ] (Icon.icon "archive-box" Icon.S20 :: by "Archived") ]

                Kept ->
                    [ Html.p [ class "av-stamp is-held" ] (Icon.icon "pause-circle" Icon.S20 :: by "Kept open") ]

                Cancelled ->
                    [ Html.p [ class "av-stamp is-held" ]
                        (Icon.icon "minus-circle" Icon.S20
                            :: (if card.answeredBy == Nothing then
                                    -- Nobody's tap: the bar's button archived the thread.
                                    [ Html.span [ class "av-stamp-words" ] [ Html.text ("Closed: the thread was archived" ++ closed) ] ]

                                else
                                    by "Cancelled"
                               )
                        )
                    ]

                Withdrawn ->
                    [ Html.p [ class "av-stamp is-withdrawn" ]
                        [ Icon.icon "minus-circle" Icon.S20, Html.span [ class "av-stamp-words" ] [ Html.text ("Withdrawn" ++ closed) ] ]
                    ]

                _ ->
                    List.map
                        (\b ->
                            Html.button
                                [ A.type_ "button"
                                , class
                                    (if b.primary then
                                        "av-ship"

                                     else
                                        "av-hold"
                                    )
                                , A.attribute "data-tap"
                                    (case b.tap of
                                        TapArchive ->
                                            "archive"

                                        TapKeep ->
                                            "keep"
                                    )
                                , A.disabled config.busy
                                , E.onClick (config.tap b.tap)
                                ]
                                [ Html.text b.label ]
                        )
                        shown
                        ++ whoCan
    in
    Html.article
        [ class "av-card av-acard"
        , classList [ ( "is-new", config.isNew ), ( "is-" ++ card.state, True ), ( "is-closed", not (live card) ) ]
        , id (cardId card)
        , A.attribute "data-msg-id" (String.fromInt config.messageId)

        -- Focused (and so brought into view) when "Archive?" is pressed again.
        , A.tabindex -1
        , A.attribute "aria-label" ("Archive card: " ++ title)
        ]
        (Html.div [ class "av-card-top" ]
            [ Html.span [ class "av-card-eyebrow" ] [ Icon.icon "archive-box" Icon.S16, Html.text "ARCHIVE" ]
            , Html.span [ class "av-card-top-end" ] [ Html.span [ class "av-time" ] [ Html.text (config.clock config.at) ] ]
            ]
            :: Html.h3 [ class "av-card-title" ] [ Html.text title ]
            :: body
            ++ [ Html.div [ class "av-card-foot" ] foot ]
        )


chips : List String -> List (Html msg)
chips questions =
    if questions == [] then
        []

    else
        [ Html.ul [ class "av-acard-chips", A.attribute "aria-label" "Questions this thread answers" ]
            (List.map (\q -> Html.li [ class "av-acard-chip" ] [ Html.text q ]) questions)
        ]


releasesLine : (String -> String) -> List String -> List (Html msg)
releasesLine path versions =
    if versions == [] then
        []

    else
        [ Html.p [ class "av-acard-meta" ] (releaseLinks path versions) ]


releaseLinks : (String -> String) -> List String -> List (Html msg)
releaseLinks path versions =
    versions
        |> List.map (\v -> Html.a [ class "av-acard-ver", A.href (path v) ] [ Html.text v ])
        |> List.intersperse (Html.text " · ")



-- THE ARCHIVED THREAD'S HEAD


{-| The summary and the questions being rewritten: the questions one a
line, as a doc's are.
-}
type alias Draft =
    { summary : String
    , questions : String
    , busy : Bool
    , error : Maybe String

    -- When the record this was begun from was written (`writtenAt`).
    , from : Maybe Int
    }


draftOf : W.Record -> Draft
draftOf record =
    { summary = Maybe.withDefault "" record.summary
    , questions = String.join "\n" record.questions
    , busy = False
    , error = Nothing
    , from = writtenAt record
    }


{-| When a record's summary and questions were written; Nothing: nobody has.
-}
writtenAt : W.Record -> Maybe Int
writtenAt record =
    record.written |> Maybe.andThen .atMs


{-| Someone else saved the record since this draft was begun: theirs is
drawn under the fields, and the next Save is made from theirs (so it
replaces what its writer has seen, never what they have not).
-}
overtaken : Draft -> W.Record -> Bool
overtaken draft record =
    draft.from /= writtenAt record


{-| What is said over the other's words.
-}
overtakenWords : W.Record -> String
overtakenWords record =
    (case record.written of
        Just w ->
            if w.by == "person" && w.name /= "" then
                w.name ++ " saved this"

            else
                "This was saved"

        Nothing ->
            "This was changed"
    )
        ++ " while you were editing. Theirs is below; Save replaces it with yours."


{-| The questions as written: one a line, the blank lines left out.
-}
questionsOf : String -> List String
questionsOf text =
    text |> String.lines |> List.map String.trim |> List.filter (\q -> q /= "")


{-| What a draft sends: the summary on one line (its line breaks spaces),
and its questions.
-}
edited : Draft -> { summary : String, questions : List String }
edited draft =
    { summary = draft.summary |> String.lines |> List.map String.trim |> List.filter (\l -> l /= "") |> String.join " "
    , questions = questionsOf draft.questions
    }


{-| What Save sends: the draft, and the record it replaces: the one on the
page now, which its writer can see (theirs, drawn under the fields, when
it is not the one the draft was begun from).
-}
saving : Draft -> Maybe W.Record -> { summary : String, questions : List String, at : Maybe Int }
saving draft record =
    let
        e =
            edited draft
    in
    { summary = e.summary, questions = e.questions, at = record |> Maybe.andThen writtenAt }


type alias HeadConfig msg =
    { reader : Reader
    , title : String

    -- "today", "yesterday", "Mon 3 Dec"
    , day : Int -> String
    , releasePath : String -> String
    , draft : Maybe Draft
    , edit : msg
    , cancel : msg
    , summary : String -> msg
    , questions : String -> msg
    , save : msg
    }


{-| An archived thread's head, as a doc's: its title, who archived it and
when, the releases recorded from it, its count of messages, its summary
and the questions it answers; Edit for whoever may archive it.
-}
headView : HeadConfig msg -> W.Record -> Html msg
headView config record =
    let
        archived =
            case record.archivedMs of
                Just at ->
                    [ Html.strong [] [ Html.text "Archived" ], Html.text (" " ++ config.day at) ]
                        ++ (case record.archivedBy of
                                Just who ->
                                    [ Html.text " by "
                                    , Html.span [ class "av-writer" ] [ Html.span [ class "av-writer-name" ] [ Html.text who.name ], Actor.chip Actor.Person ]
                                    ]

                                Nothing ->
                                    []
                           )

                Nothing ->
                    [ Html.strong [] [ Html.text "Archived" ] ]

        releases =
            if record.releases == [] then
                []

            else
                Html.text " · " :: releaseLinks config.releasePath record.releases

        count =
            [ Html.text
                (" · "
                    ++ String.fromInt record.messages
                    ++ (if record.messages == 1 then
                            " message"

                        else
                            " messages"
                       )
                )
            ]

        edit =
            if mayArchive config.reader && config.draft == Nothing then
                [ Html.text " · "
                , Html.button [ A.type_ "button", class "av-arch-edit", id "av-arch-edit", E.onClick config.edit ] [ Html.text "Edit" ]
                ]

            else
                []
    in
    Html.header [ class "av-arch-head", id "av-arch-head" ]
        ([ Html.h1 [ class "av-doc-title av-arch-title", id "av-arch-title" ] [ Html.text config.title ]
         , Html.p [ class "av-doc-meta av-doc-version av-arch-meta", id "av-arch-meta" ] (archived ++ releases ++ count ++ edit)
         ]
            ++ (case config.draft of
                    Just draft ->
                        [ Html.form [ class "av-arch-form", id "av-arch-form", E.onSubmit config.save ]
                            [ Html.label [ class "av-doc-label", A.for "av-arch-summary" ] [ Html.text "Summary: what this thread did" ]
                            , Html.textarea
                                [ id "av-arch-summary"
                                , class "av-input av-doc-questions"
                                , A.rows 3
                                , A.maxlength 600
                                , A.value draft.summary
                                , E.onInput config.summary
                                ]
                                []
                            , Html.label [ class "av-doc-label av-doc-questions-label", A.for "av-arch-questions" ]
                                [ Html.text "Answers: the questions it answers, one a line" ]
                            , Html.textarea
                                [ id "av-arch-questions"
                                , class "av-input av-doc-questions"
                                , A.rows 3
                                , A.value draft.questions
                                , E.onInput config.questions
                                ]
                                []
                            , Html.div [ class "av-arch-save" ]
                                [ Html.button [ A.type_ "submit", class "av-btn-primary", id "av-arch-save", A.disabled draft.busy ] [ Html.text "Save" ]
                                , Html.button [ A.type_ "button", class "av-btn-secondary", id "av-arch-cancel", A.disabled draft.busy, E.onClick config.cancel ] [ Html.text "Cancel" ]
                                ]
                            , Html.p [ class "av-doc-error-line", id "av-arch-error", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" draft.error) ]
                            ]
                        ]
                            -- Not while a save of this draft is on its way:
                            -- the record heard then may be its own.
                            ++ (if overtaken draft record && not draft.busy then
                                    [ Html.section [ class "av-arch-theirs", id "av-arch-theirs", A.attribute "aria-live" "polite" ]
                                        ([ Html.p [ class "av-arch-theirs-say", A.attribute "role" "status" ] [ Html.text (overtakenWords record) ]
                                         , Html.p [ class "av-doc-lead av-arch-summary" ] [ Html.text (Maybe.withDefault "No summary." record.summary) ]
                                         ]
                                            ++ chips record.questions
                                        )
                                    ]

                                else
                                    []
                               )

                    Nothing ->
                        (case record.summary of
                            Just summary ->
                                [ Html.p [ class "av-doc-lead av-arch-summary", id "av-arch-summary-text" ] [ Html.text summary ] ]

                            Nothing ->
                                []
                        )
                            ++ chips record.questions
               )
        )


{-| Where the pane goes as a thread lands (`workspaceScroll`'s word): an
archived thread that has a summary or questions, opened for the first time
on this page, starts at its head, the top, as a doc does. Every other
thread, and every later read of this one, goes where it went.
-}
opensAt : { first : Bool, archived : Bool, record : Maybe W.Record } -> Maybe String -> Maybe String
opensAt { first, archived, record } scroll =
    let
        kept =
            record |> Maybe.map (\r -> r.summary /= Nothing || r.questions /= []) |> Maybe.withDefault False
    in
    if first && archived && kept && scroll == Just "bottom" then
        Just "top"

    else
        scroll
