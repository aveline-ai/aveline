module Workspace.Review exposing
    ( Draft
    , Key(..)
    , Mark
    , Msg(..)
    , Row
    , canSend
    , decodeDraft
    , dock
    , dockIds
    , empty
    , encodeBody
    , encodeDraft
    , isBlank
    , key
    , line
    , markOf
    , maxComment
    , maxNote
    , message
    , progress
    , rows
    , stashGrid
    , stashKey
    , tray
    , trayId
    , trayIds
    , update
    )

{-| A person's review of a mock grid (docs/client.md, "A review of a
grid"): in the viewer, on a grid's cell, they pick it, write a note on
it, or both; a tray lists what they marked, takes one comment on the
whole, and sends it as one message of theirs in the grid's thread.

The draft is the page's (`Workspace.Page`'s `reviewDrafts`, one a grid's
message) and this browser's until it is sent or discarded
(`encodeDraft`, `decodeDraft`, under `stashKey`). Everything here is
pure: the draft and its changes, what is sent, the keys, and the views
(the viewer's dock and tray, the grid's line in the thread, and a sent
review as everyone reads it). A note and a comment are plain text,
drawn as text: never Markdown, never HTML.

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Html.Keyed as Keyed
import Json.Decode as D
import Json.Encode as Enc
import Workspace.Api as W
import Workspace.Icon as Icon



-- THE DRAFT


{-| What a person has marked on one cell: picked, a note, or both.
-}
type alias Mark =
    { picked : Bool, note : String }


{-| A review being written: each cell's mark by its image's id, the
comment on the whole, and whether it is being sent.
-}
type alias Draft =
    { marks : Dict Int Mark
    , comment : String
    , sending : Bool
    , error : Maybe String
    }


empty : Draft
empty =
    { marks = Dict.empty, comment = "", sending = False, error = Nothing }


{-| The longest note, and the longest comment, in characters: the
server's caps (docs/api.md, "A review of a grid").
-}
maxNote : Int
maxNote =
    500


maxComment : Int
maxComment =
    2000


{-| The most cells a draft holds: the most a grid has.
-}
maxMarks : Int
maxMarks =
    24


type Msg
    = Pick Int
    | Note Int String
    | Clear Int
    | Comment String
    | Discard
    | Send


{-| A cell's mark ("not picked, no note" for one never touched).
-}
markOf : Int -> Draft -> Mark
markOf imageId draft =
    Dict.get imageId draft.marks |> Maybe.withDefault { picked = False, note = "" }


{-| A mark that says something: picked, or a note with a word in it.
-}
marked : Mark -> Bool
marked mark =
    mark.picked || String.trim mark.note /= ""


{-| A pick toggled, a note written, a cell cleared, the comment written,
or the whole discarded. A cell with nothing left on it is forgotten.
`Send` is the page's to act on.
-}
update : Msg -> Draft -> Draft
update msg draft =
    let
        set imageId mark =
            { draft
                | marks =
                    if mark.picked || mark.note /= "" then
                        Dict.insert imageId mark draft.marks

                    else
                        Dict.remove imageId draft.marks
                , error = Nothing
            }
    in
    case msg of
        Pick imageId ->
            let
                mark =
                    markOf imageId draft
            in
            set imageId { mark | picked = not mark.picked }

        Note imageId words ->
            let
                mark =
                    markOf imageId draft
            in
            -- One line: a pasted line break is a space.
            set imageId { mark | note = words |> String.map oneLine |> String.left maxNote }

        Clear imageId ->
            { draft | marks = Dict.remove imageId draft.marks, error = Nothing }

        Comment words ->
            { draft | comment = String.left maxComment words, error = Nothing }

        Discard ->
            empty

        Send ->
            draft


oneLine : Char -> Char
oneLine c =
    if c == '\n' || c == '\u{000D}' || c == '\t' then
        ' '

    else
        c


{-| One cell marked, as the tray and the request list it.
-}
type alias Row =
    { imageId : Int
    , variantName : String
    , pageName : String
    , picked : Bool
    , note : String
    }


{-| The grid's cells the draft marks, in reading order (page by page,
each page's variants). A mark on an image that is no cell of this grid
is left out.
-}
rows : { g | variants : List String, pages : List String, cells : List { variant : Int, page : Int, imageId : Int } } -> Draft -> List Row
rows grid draft =
    let
        nameAt names i =
            List.drop i names |> List.head |> Maybe.withDefault ""
    in
    grid.cells
        |> List.sortBy (\c -> ( c.page, c.variant ))
        |> List.filterMap
            (\c ->
                case Dict.get c.imageId draft.marks of
                    Just mark ->
                        if marked mark then
                            Just
                                { imageId = c.imageId
                                , variantName = nameAt grid.variants c.variant
                                , pageName = nameAt grid.pages c.page
                                , picked = mark.picked
                                , note = String.trim mark.note
                                }

                        else
                            Nothing

                    Nothing ->
                        Nothing
            )


{-| Nothing marked and nothing said: there is no draft to keep.
-}
isBlank : Draft -> Bool
isBlank draft =
    not (List.any marked (Dict.values draft.marks)) && String.trim draft.comment == ""


{-| Send is offered once a cell is marked or the comment has a word, and
not while it is being sent.
-}
canSend : List Row -> Draft -> Bool
canSend marks draft =
    not draft.sending && (marks /= [] || String.trim draft.comment /= "")


{-| How far along a draft is, in words: "2 picked, 1 note" (and "a
comment"); Nothing for a blank one.
-}
progress : List Row -> Draft -> Maybe String
progress marks draft =
    let
        picked =
            List.length (List.filter .picked marks)

        notes =
            List.length (List.filter (\r -> r.note /= "") marks)

        parts =
            List.filterMap identity
                [ if picked > 0 then
                    Just (String.fromInt picked ++ " picked")

                  else
                    Nothing
                , if notes == 1 then
                    Just "1 note"

                  else if notes > 1 then
                    Just (String.fromInt notes ++ " notes")

                  else
                    Nothing
                , if String.trim draft.comment /= "" then
                    Just "a comment"

                  else
                    Nothing
                ]
    in
    if parts == [] then
        Nothing

    else
        Just (String.join ", " parts)



-- THE REQUEST


{-| What `POST /threads/:id/grids/:message_id/review` takes: each cell
marked by its image, and the comment if it has a word.
-}
encodeBody : List Row -> Draft -> Enc.Value
encodeBody marks draft =
    Enc.object
        (( "items"
         , Enc.list
            (\r ->
                Enc.object
                    ([ ( "image_id", Enc.int r.imageId ), ( "picked", Enc.bool r.picked ) ]
                        ++ (if r.note == "" then
                                []

                            else
                                [ ( "note", Enc.string r.note ) ]
                           )
                    )
            )
            marks
         )
            :: (if String.trim draft.comment == "" then
                    []

                else
                    [ ( "comment", Enc.string (String.trim draft.comment) ) ]
               )
        )



-- THIS BROWSER'S COPY


{-| Where this browser keeps a person's draft for one grid:
`av-review-<account>-<grid's message>`.
-}
stashKey : String -> Int -> String
stashKey me gridMessageId =
    "av-review-" ++ me ++ "-" ++ String.fromInt gridMessageId


{-| The grid's message a stash key of this account names, if it is one.
-}
stashGrid : String -> String -> Maybe Int
stashGrid me stashed =
    let
        prefix =
            "av-review-" ++ me ++ "-"
    in
    if me /= "" && String.startsWith prefix stashed then
        String.toInt (String.dropLeft (String.length prefix) stashed)

    else
        Nothing


encodeDraft : Draft -> String
encodeDraft draft =
    Enc.encode 0
        (Enc.object
            [ ( "v", Enc.int 1 )
            , ( "marks"
              , Enc.list
                    (\( imageId, mark ) ->
                        Enc.object
                            [ ( "image", Enc.int imageId )
                            , ( "picked", Enc.bool mark.picked )
                            , ( "note", Enc.string mark.note )
                            ]
                    )
                    (Dict.toList draft.marks)
              )
            , ( "comment", Enc.string draft.comment )
            ]
        )


{-| A kept draft read back. Anything that is not one (an older shape,
another program's value, a string cut short) is no draft; a mark that is
not one is left out; and what is read is held to the same bounds as what
is written (24 cells, a note of 500 characters, a comment of 2,000).
-}
decodeDraft : String -> Maybe Draft
decodeDraft text =
    let
        mark =
            D.map3 (\imageId picked note -> ( imageId, { picked = picked, note = note |> String.map oneLine |> String.left maxNote } ))
                (D.field "image" D.int)
                (D.field "picked" D.bool)
                (D.field "note" D.string)

        kept ( imageId, m ) =
            imageId > 0 && (m.picked || m.note /= "")
    in
    D.decodeString
        (D.map3 (\_ marks comment -> { empty | marks = marks |> List.filterMap identity |> List.filter kept |> List.take maxMarks |> Dict.fromList, comment = String.left maxComment comment })
            (D.field "v" D.int
                |> D.andThen
                    (\v ->
                        if v == 1 then
                            D.succeed v

                        else
                            D.fail "another version"
                    )
            )
            (D.field "marks" (D.list (D.oneOf [ D.map Just mark, D.succeed Nothing ])))
            (D.oneOf [ D.field "comment" D.string, D.succeed "" ])
        )
        text
        |> Result.toMaybe



-- KEYS


{-| What a key pressed in the viewer does.
-}
type Key
    = TogglePick
    | Move Int Int
    | LeaveField
    | CloseTray
    | CloseViewer
    | NoKey


{-| The viewer's keys (docs/client.md, "A review of a grid"). `tag` is
the focused element's (`INPUT`, `TEXTAREA`, ...), `held` whether Ctrl,
Alt or the command key is down.

  - Escape leaves a text field first (the focus goes back to the
    viewer, the words stay), then closes the tray, then the viewer.
  - Enter in the note field leaves it too.
  - The arrows move across the grid only while no text field has the
    focus and the tray is shut: in a field they move the caret.
  - P toggles the open cell's pick, on a grid a person may review, under
    the same condition (in a field it is a letter).

Without a review (an image that is no grid's cell) this is the viewer as
it always was: Escape closes, the arrows move.

-}
key : { reviewing : Bool, tray : Bool } -> { key : String, tag : String, held : Bool } -> Key
key state pressed =
    let
        inField =
            pressed.tag == "INPUT" || pressed.tag == "TEXTAREA"

        free =
            not inField && not state.tray && not pressed.held

        move dx dy =
            if free then
                Move dx dy

            else
                NoKey
    in
    case pressed.key of
        "Escape" ->
            if inField then
                LeaveField

            else if state.tray then
                CloseTray

            else
                CloseViewer

        "Enter" ->
            if pressed.tag == "INPUT" && not pressed.held then
                LeaveField

            else
                NoKey

        "ArrowLeft" ->
            move -1 0

        "ArrowRight" ->
            move 1 0

        "ArrowUp" ->
            move 0 -1

        "ArrowDown" ->
            move 0 1

        _ ->
            if (pressed.key == "p" || pressed.key == "P") && state.reviewing && free then
                TogglePick

            else
                NoKey



-- THE VIEWER'S DOCK AND TRAY


{-| The dock's controls, in the page's order: Tab walks them after the
viewer's own.
-}
dockIds : List String
dockIds =
    [ "av-viewer-pick", "av-viewer-note", "av-viewer-tray" ]


{-| The tray's id: the focus goes to it when it opens.
-}
trayId : String
trayId =
    "av-review-tray"


{-| The tray's controls, in the page's order: while it is open Tab stays
among them (a disabled one takes no focus).
-}
trayIds : List Row -> Draft -> List String
trayIds marks draft =
    [ "av-tray-x" ]
        ++ List.concatMap (\r -> [ "av-tray-row-" ++ String.fromInt r.imageId, "av-tray-clear-" ++ String.fromInt r.imageId ]) marks
        ++ [ "av-tray-comment" ]
        ++ (if isBlank draft || draft.sending then
                []

            else
                [ "av-tray-discard" ]
           )
        ++ (if canSend marks draft then
                [ "av-tray-send" ]

            else
                []
           )


{-| Under the open cell: Pick (a toggle whose two states take the same
box), the note on this cell, and the tray's button with how many cells
are marked (its room kept at zero).
-}
dock : { toMsg : Msg -> msg, openTray : Bool -> msg, trayOpen : Bool } -> { imageId : Int, name : String } -> List Row -> Draft -> Html msg
dock cfg cell marks draft =
    let
        mark =
            markOf cell.imageId draft

        count =
            List.length marks

        said =
            progress marks draft |> Maybe.withDefault "nothing marked yet"
    in
    Html.div [ class "av-viewer-dock" ]
        [ Html.button
            [ A.type_ "button"
            , class "av-review-pick"
            , classList [ ( "is-on", mark.picked ) ]
            , id "av-viewer-pick"
            , A.attribute "aria-pressed"
                (if mark.picked then
                    "true"

                 else
                    "false"
                )
            , A.attribute "aria-label" ("Pick " ++ cell.name)
            , A.attribute "aria-keyshortcuts" "P"
            , A.attribute "data-tip" "Pick this mock (P)"
            , E.onClick (cfg.toMsg (Pick cell.imageId))
            ]
            [ Html.span [ class "av-review-pick-mark", A.attribute "aria-hidden" "true" ] [ Icon.icon "check" Icon.S16 ]
            , Html.span [ class "av-review-pick-word" ]
                [ Html.text
                    (if mark.picked then
                        "Picked"

                     else
                        "Pick"
                    )
                ]
            ]
        , Html.input
            [ A.type_ "text"
            , class "av-review-note"
            , id "av-viewer-note"
            , A.value mark.note
            , A.maxlength maxNote
            , A.placeholder "Note on this mock"
            , A.attribute "aria-label" ("Note on " ++ cell.name)
            , A.attribute "autocomplete" "off"
            , A.attribute "enterkeyhint" "done"
            , E.onInput (\words -> cfg.toMsg (Note cell.imageId words))
            ]
            []
        , Html.button
            [ A.type_ "button"
            , class "av-review-open"
            , id "av-viewer-tray"
            , A.attribute "aria-label" ("Your review: " ++ said)
            , A.attribute "aria-expanded"
                (if cfg.trayOpen then
                    "true"

                 else
                    "false"
                )
            , A.attribute "aria-controls" trayId
            , A.attribute "data-tip" "Your review"
            , E.onClick (cfg.openTray (not cfg.trayOpen))
            ]
            [ Html.span [ class "av-review-open-word" ] [ Html.text "Review" ]
            , Html.span [ class "av-review-count", classList [ ( "is-zero", count == 0 ) ], A.attribute "aria-hidden" "true" ] [ Html.text (String.fromInt count) ]
            ]
        ]


{-| The tray, over the viewer (it never moves the image): each cell
marked as a row (its thumbnail, "Variant · Page", picked or not, the
note; a tap goes to that cell, the cross clears it), one comment on the
whole, and Discard and Send review. Its height is its own, whatever it
lists, so its buttons never move.
-}
tray :
    { toMsg : Msg -> msg, openTray : Bool -> msg, go : Int -> msg, thumb : Int -> Maybe String }
    -> List Row
    -> Draft
    -> Html msg
tray cfg marks draft =
    let
        row r =
            let
                name =
                    r.variantName ++ " · " ++ r.pageName

                n =
                    String.fromInt r.imageId
            in
            ( n
            , Html.li [ class "av-review-row" ]
                [ Html.button
                    [ A.type_ "button"
                    , class "av-review-row-go"
                    , id ("av-tray-row-" ++ n)
                    , A.attribute "aria-label" ("Go to " ++ name)
                    , E.onClick (cfg.go r.imageId)
                    ]
                    (thumbView (cfg.thumb r.imageId) :: rowWords name r.picked r.note False)
                , Html.button
                    [ A.type_ "button"
                    , class "av-review-row-clear"
                    , id ("av-tray-clear-" ++ n)
                    , A.attribute "aria-label" ("Remove " ++ name ++ " from your review")
                    , A.attribute "data-tip" "Remove"
                    , E.onClick (cfg.toMsg (Clear r.imageId))
                    ]
                    [ Icon.icon "x-mark" Icon.S20 ]
                ]
            )
    in
    Html.section
        [ class "av-review-tray"
        , id trayId
        , A.attribute "aria-label" "Your review"
        , A.tabindex -1
        ]
        [ Html.div [ class "av-review-tray-head" ]
            [ Html.h2 [ class "av-review-tray-title" ] [ Html.text "Your review" ]
            , Html.p [ class "av-review-tray-tally", A.attribute "aria-live" "polite" ]
                [ Html.text (progress marks draft |> Maybe.withDefault "Nothing marked yet") ]
            , Html.button
                [ A.type_ "button"
                , class "av-viewer-btn"
                , id "av-tray-x"
                , A.attribute "aria-label" "Close your review"
                , A.attribute "data-tip" "Close"
                , E.onClick (cfg.openTray False)
                ]
                [ Icon.icon "chevron-down" Icon.S24 ]
            ]
        , if marks == [] then
            Html.p [ class "av-review-rows is-empty" ] [ Html.text "Pick a mock or write a note on one, and it is listed here." ]

          else
            Keyed.ul [ class "av-review-rows" ] (List.map row marks)
        , Html.label [ class "av-review-comment-label", A.for "av-tray-comment" ] [ Html.text "Overall comment (optional)" ]
        , Html.textarea
            [ class "av-review-comment"
            , id "av-tray-comment"
            , A.value draft.comment
            , A.maxlength maxComment
            , A.rows 2
            , A.placeholder "Anything about the set as a whole"
            , E.onInput (\words -> cfg.toMsg (Comment words))
            ]
            []
        , Html.p [ class "av-review-error", A.attribute "role" "status" ] [ Html.text (draft.error |> Maybe.withDefault "") ]
        , Html.div [ class "av-review-foot" ]
            [ Html.button
                [ A.type_ "button"
                , class "av-btn-secondary"
                , id "av-tray-discard"
                , A.disabled (isBlank draft || draft.sending)
                , E.onClick (cfg.toMsg Discard)
                ]
                [ Html.text "Discard" ]
            , Html.button
                [ A.type_ "button"
                , class "av-btn-primary"
                , id "av-tray-send"
                , A.disabled (not (canSend marks draft))
                , E.onClick (cfg.toMsg Send)
                ]
                [ Html.text
                    (if draft.sending then
                        "Sending"

                     else
                        "Send review"
                    )
                ]
            ]
        ]


{-| A row's thumbnail: the cell's image, or an empty frame once it is
gone. Its box is the same either way.
-}
thumbView : Maybe String -> Html msg
thumbView url =
    case url of
        Just src ->
            Html.span [ class "av-review-thumb" ] [ Html.img [ A.src src, A.alt "", A.attribute "loading" "lazy", A.attribute "decoding" "async" ] [] ]

        Nothing ->
            Html.span [ class "av-review-thumb is-gone", A.attribute "aria-hidden" "true" ] []


{-| A row's words: "Variant · Page" with the Picked chip, the note under
it as plain text, and (a sent review whose image was deleted) that the
image is gone.
-}
rowWords : String -> Bool -> String -> Bool -> List (Html msg)
rowWords name picked note gone =
    [ Html.span [ class "av-review-row-words" ]
        [ Html.span [ class "av-review-row-head" ]
            [ Html.span [ class "av-review-row-name" ] [ Html.text name ]
            , if picked then
                Html.span [ class "av-review-chip" ] [ Icon.icon "check" Icon.S12, Html.text "Picked" ]

              else
                Html.text ""
            ]
        , if note == "" then
            Html.text ""

          else
            Html.span [ class "av-review-row-note" ] [ Html.text note ]
        , if gone then
            Html.span [ class "av-review-row-gone" ] [ Html.text "The image is gone." ]

          else
            Html.text ""
        ]
    ]



-- IN THE THREAD


{-| Under a grid in the thread, one quiet line whose room is always
kept: "Review in progress: 2 picked, 1 note" while this browser holds a
draft (it opens the viewer's tray), else the way in.
-}
line : { open : msg, resume : msg } -> Int -> Maybe String -> Html msg
line cfg gridMessageId said =
    case said of
        Just words ->
            Html.button
                [ A.type_ "button"
                , class "av-review-line is-draft"
                , id ("av-review-line-" ++ String.fromInt gridMessageId)
                , E.onClick cfg.resume
                ]
                [ Icon.icon "pencil" Icon.S12, Html.span [ class "av-review-line-words" ] [ Html.text ("Review in progress: " ++ words) ] ]

        Nothing ->
            Html.button
                [ A.type_ "button"
                , class "av-review-line"
                , id ("av-review-line-" ++ String.fromInt gridMessageId)
                , E.onClick cfg.open
                ]
                [ Html.span [ class "av-review-line-words" ] [ Html.text "Open a mock to pick it or leave a note" ] ]


{-| A sent review as everyone reads it: the comment if there is one,
then each item as a row (its thumbnail, "Variant · Page", the Picked
chip, the note). A row opens the viewer on that cell of the grid
(`open`, Nothing when the cell is not on the page: then the row is a
link to the image); once the image is gone the row says so and is no
control. The words are text, whatever they hold.
-}
message : { open : Int -> Maybe msg, itemId : Int -> String } -> W.Review -> Html msg
message cfg review =
    let
        item n i =
            let
                name =
                    i.variantName ++ " · " ++ i.pageName

                words =
                    rowWords name i.picked (i.note |> Maybe.withDefault "") (i.image == Nothing)
            in
            Html.li [ class "av-review-row" ]
                [ case i.image of
                    Just img ->
                        case cfg.open img.id of
                            Just open ->
                                Html.button
                                    [ A.type_ "button"
                                    , class "av-review-row-go"
                                    , id (cfg.itemId n)
                                    , A.attribute "aria-label" ("View " ++ name)
                                    , E.onClick open
                                    ]
                                    (thumbView (Just img.url) :: words)

                            Nothing ->
                                Html.a
                                    [ class "av-review-row-go"
                                    , id (cfg.itemId n)
                                    , A.href img.url
                                    , A.target "_blank"
                                    , A.rel "noopener noreferrer"
                                    , A.attribute "aria-label" ("Open " ++ name ++ " in a new tab")
                                    ]
                                    (thumbView (Just img.url) :: words)

                    Nothing ->
                        Html.div [ class "av-review-row-go is-gone", id (cfg.itemId n) ]
                            (thumbView Nothing :: words)
                ]
    in
    Html.div [ class "av-review-msg" ]
        ([ Html.p [ class "av-review-msg-head" ] [ Html.text "Review of the mocks" ] ]
            ++ (case review.comment of
                    Just words ->
                        [ Html.p [ class "av-review-msg-comment" ] [ Html.text words ] ]

                    Nothing ->
                        []
               )
            ++ (if review.items == [] then
                    []

                else
                    [ Html.ul [ class "av-review-rows" ] (List.indexedMap item review.items) ]
               )
        )
