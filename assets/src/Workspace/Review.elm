module Workspace.Review exposing
    ( Cleared(..)
    , Draft
    , Key(..)
    , Mark
    , Msg(..)
    , Noting
    , Pressed
    , Row
    , Whole(..)
    , canSend
    , cancelNote
    , compactDecoder
    , cut
    , decodeDraft
    , dock
    , dockIds
    , empty
    , encodeBody
    , encodeDraft
    , enterLeaves
    , goneElsewhere
    , gridPick
    , idleOn
    , isBlank
    , key
    , line
    , markOf
    , maxComment
    , maxNote
    , message
    , noteId
    , noting
    , pickAll
    , pressedDecoder
    , resent
    , rows
    , stashGrid
    , stashKey
    , tally
    , tray
    , trayId
    , trayIds
    , trayRows
    , unpicked
    , update
    , validId
    , wholeOf
    , withId
    )

{-| A person's review of a mock grid (docs/client.md, "A review of a
grid"): they pick a whole variant, in the viewer or from its name over
the grid in the thread, or one page of it; write a note on a page; a tray
lists what they marked, takes one comment on the whole, and sends it as
one message of theirs in the grid's thread.

A variant picked whole is not kept anywhere: it is one whose every page
is picked (`wholeOf`), so a draft, a request and a stored review are
lists of cells, as they were before a variant could be picked at once.

The draft is the page's (`Workspace.Page`'s `reviewDrafts`, one a grid's
message) and this browser's until it is sent or discarded
(`encodeDraft`, `decodeDraft`, under `stashKey`). Everything here is
pure: the draft and its changes, what is sent, the keys, and the views
(the viewer's dock and tray, the grid's line in the thread, and a sent
review as everyone reads it). A note and a comment are plain text,
drawn as text: never Markdown, never HTML.

A grid that asks only for a look (`W.AsksLook`: a before and an after,
the pages of something built) has nothing to pick: its draft holds notes
alone (`unpicked`), no control or key picks, nothing is asked for until
a note is written, and its words say "notes", never "review" or "pick".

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
comment on the whole, and whether it is being sent. `id` is this
draft's own random id (`withId`; "" until it has one): it is kept with
the draft and sent with it, so a review sent twice (a retry, a second
tab holding the same draft) is one message. A draft started after a
send or a discard is another draft, with another id.
-}
type alias Draft =
    { id : String
    , marks : Dict Int Mark
    , comment : String
    , sending : Bool
    , error : Maybe String
    }


empty : Draft
empty =
    { id = "", marks = Dict.empty, comment = "", sending = False, error = Nothing }


{-| A draft that has no id yet takes this one, if it is one (`validId`).
-}
withId : String -> Draft -> Draft
withId fresh draft =
    if draft.id == "" && validId fresh then
        { draft | id = fresh }

    else
        draft


{-| What the server takes as a draft's id: 8 to 64 letters, digits, `-`
or `_`.
-}
validId : String -> Bool
validId word =
    let
        n =
            String.length word
    in
    n >= 8 && n <= 64 && String.all (\c -> Char.isAlphaNum c && Char.toCode c < 128 || c == '-' || c == '_') word


{-| The first `n` characters of some words, whole: Elm's `String.left`
counts UTF-16 units and would cut a character outside the basic plane
(most emoji) in half, leaving a lone surrogate the server refuses. This
counts code points. (The server counts what a person counts, so a flag
or an accented letter of several code points is one there: this cut is
never the looser of the two.)
-}
cut : Int -> String -> String
cut n words =
    if String.length words <= n then
        words

    else
        words |> String.toList |> List.take n |> String.fromList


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


{-| What a tray's row takes away: a page's pick and note, a whole
variant's picks (its notes stay), or the note of a page of one.
-}
type Cleared
    = Page Int
    | Picks (List Int)
    | NoteOf Int


type Msg
    = Pick Int
    | PickAll (List Int)
    | Note Int String
    | Clear Cleared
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


{-| A pick toggled, several picked together (all of them, unless they all
are already: then none; their notes stay either way), a note written, a tray's row cleared, the comment written,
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

        PickAll ids ->
            let
                picked =
                    not (List.all (\i -> (markOf i draft).picked) ids)

                toggled =
                    List.filter (\i -> (markOf i draft).picked /= picked) ids
            in
            List.foldl (\i d -> update (Pick i) d) draft toggled

        Note imageId words ->
            let
                mark =
                    markOf imageId draft
            in
            -- One line: a pasted line break is a space.
            set imageId { mark | note = words |> String.map oneLine |> cut maxNote }

        Clear (Page imageId) ->
            { draft | marks = Dict.remove imageId draft.marks, error = Nothing }

        Clear (Picks ids) ->
            List.filter (\i -> (markOf i draft).picked) ids |> List.foldl (\i d -> update (Pick i) d) draft

        Clear (NoteOf imageId) ->
            update (Note imageId "") draft

        Comment words ->
            -- A tab is a space: the server takes no tab in a comment.
            { draft | comment = words |> String.map tabless |> cut maxComment, error = Nothing }

        Discard ->
            empty

        Send ->
            draft


tabless : Char -> Char
tabless c =
    if c == '\t' then
        ' '

    else
        c


{-| The server said this draft's id already has a review, and it is not
this one (`409 draft_sent`: an earlier version was sent, its answer
lost, and the draft edited since; or another tab sent it). Nothing is
dropped: the draft stays exactly as the person has it, without the
spent id (the page gives it a fresh one), and the tray's line says what
happened. Send review is still there, and sends this one.
-}
resent : W.Ask -> Draft -> Draft
resent ask draft =
    { draft
        | id = ""
        , sending = False
        , error =
            Just
                (case ask of
                    W.AsksPick ->
                        "An earlier version of this review was already sent. Send review sends this one as a new review."

                    W.AsksLook ->
                        "An earlier version of these notes was already sent. Send notes sends these as new notes."
                )
    }


{-| This draft's kept copy went from the browser while it is open here:
another tab sent or discarded it. As `resent`: kept as it is, a fresh
id, and a line that says so.
-}
goneElsewhere : W.Ask -> Draft -> Draft
goneElsewhere ask draft =
    { draft
        | id = ""
        , error =
            Just
                (case ask of
                    W.AsksPick ->
                        "This review was sent or discarded in another tab. Send review sends what is here as a new review."

                    W.AsksLook ->
                        "These notes were sent or discarded in another tab. Send notes sends what is here as new notes."
                )
    }


{-| The draft as a grid that asks only for a look reads it: no cell is
picked, whatever this browser kept or a key or a message said, and a cell
left with no note is forgotten. A pick grid's draft is as it is.
-}
unpicked : W.Ask -> Draft -> Draft
unpicked ask draft =
    case ask of
        W.AsksPick ->
            draft

        W.AsksLook ->
            { draft
                | marks =
                    draft.marks
                        |> Dict.map (\_ mark -> { mark | picked = False })
                        |> Dict.filter (\_ mark -> mark.note /= "")
            }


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
rows : Cells g -> Draft -> List Row
rows grid draft =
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


{-| A grid, as a review reads it: the names and the cells.
-}
type alias Cells g =
    { g | variants : List String, pages : List String, cells : List { variant : Int, page : Int, imageId : Int } }


nameAt : List String -> Int -> String
nameAt names i =
    List.drop i names |> List.head |> Maybe.withDefault ""


{-| A variant's pages, by their images, down the grid (a missing cell is
no page of it).
-}
variantCells : Cells g -> Int -> List Int
variantCells grid variant =
    grid.cells |> List.filter (\c -> c.variant == variant) |> List.sortBy .page |> List.map .imageId


{-| The message that picks a whole variant, or clears its picks once all
of it is picked.
-}
pickAll : Cells g -> Int -> Msg
pickAll grid variant =
    PickAll (variantCells grid variant)


{-| How much of a variant is picked: no page of it, some (how many), or
all.
-}
type Whole
    = NoneOf
    | SomeOf Int
    | AllOf


wholeOf : Cells g -> Draft -> Int -> Whole
wholeOf grid draft variant =
    let
        ids =
            variantCells grid variant

        picked =
            List.length (List.filter (\i -> (markOf i draft).picked) ids)
    in
    if picked == 0 then
        NoneOf

    else if picked == List.length ids then
        AllOf

    else
        SomeOf picked


{-| A row of the tray: where it goes, what it says and what its cross
clears. `key` is its own among the rows.
-}
type alias TrayRow =
    { key : String, imageId : Int, name : String, picked : Bool, note : String, clears : Cleared }


{-| What the tray lists: each variant picked whole as one row, first;
then the other pages marked, in reading order. A note on a page of a
whole variant is a row of its own under its page's name, and says no pick
(the variant's row has). Clearing a row takes away what the row says and
no more: a whole variant's picks, such a page's note, else the page's
pick and note. A variant of one page is that page.
-}
trayRows : Cells g -> Draft -> List TrayRow
trayRows grid draft =
    let
        wholes =
            List.range 0 (List.length grid.variants - 1)
                |> List.filterMap
                    (\v ->
                        case ( variantCells grid v, wholeOf grid draft v ) of
                            ( (first :: _ :: _) as ids, AllOf ) ->
                                Just ( v, first, List.length ids )

                            _ ->
                                Nothing
                    )

        inWhole imageId =
            List.any (\( v, _, _ ) -> List.member imageId (variantCells grid v)) wholes

        whole ( v, first, count ) =
            { key = "all-" ++ String.fromInt v
            , imageId = first
            , name = allOf (nameAt grid.variants v) count
            , picked = True
            , note = ""
            , clears = Picks (variantCells grid v)
            }

        page r =
            { key = String.fromInt r.imageId
            , imageId = r.imageId
            , name = r.variantName ++ " · " ++ r.pageName
            , picked = r.picked && not (inWhole r.imageId)
            , note = r.note
            , clears =
                if inWhole r.imageId then
                    NoteOf r.imageId

                else
                    Page r.imageId
            }
    in
    List.map whole wholes
        ++ (rows grid draft |> List.filter (\r -> r.note /= "" || not (inWhole r.imageId)) |> List.map page)


{-| A whole variant in words: "Calm modern, all 5 pages".
-}
allOf : String -> Int -> String
allOf name count =
    name ++ ", all " ++ String.fromInt count ++ " pages"


{-| Nothing marked and nothing said: there is no draft to keep.
-}
isBlank : Draft -> Bool
isBlank draft =
    not (List.any marked (Dict.values draft.marks)) && String.trim draft.comment == ""


{-| Send is offered once a cell is marked or the comment has a word, and
not while it is being sent.
-}
canSend : List row -> Draft -> Bool
canSend marks draft =
    not draft.sending && (marks /= [] || String.trim draft.comment /= "")


{-| How far along a draft is, in words: "1 variant and 2 pages picked, 1
note" (and "a comment"); Nothing for a blank one. A variant is counted
once all of it is picked.
-}
tally : Cells g -> Draft -> Maybe String
tally grid draft =
    let
        count one many n =
            case n of
                0 ->
                    Nothing

                1 ->
                    Just ("1 " ++ one)

                _ ->
                    Just (String.fromInt n ++ " " ++ many)

        ( variants, pages ) =
            List.range 0 (List.length grid.variants - 1)
                |> List.map (wholeOf grid draft)
                |> List.foldl
                    (\w ( all, some ) ->
                        case w of
                            AllOf ->
                                ( all + 1, some )

                            SomeOf n ->
                                ( all, some + n )

                            NoneOf ->
                                ( all, some )
                    )
                    ( 0, 0 )

        picked =
            List.filterMap identity [ count "variant" "variants" variants, count "page" "pages" pages ]

        parts =
            List.filterMap identity
                [ if picked == [] then
                    Nothing

                  else
                    Just (String.join " and " picked ++ " picked")
                , rows grid draft |> List.filter (\r -> r.note /= "") |> List.length |> count "note" "notes"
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
marked by its image, the comment if it has a word, and the draft's id
if it has one.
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
            ++ (if draft.id == "" then
                    []

                else
                    [ ( "draft_id", Enc.string draft.id ) ]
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
            , ( "id", Enc.string draft.id )
            ]
        )


{-| A kept draft read back. Anything that is not one (an older shape,
another program's value, a string cut short) is no draft; a mark that is
not one is left out; and what is read is held to the same bounds as what
is written (24 cells, a note of 500 characters, a comment of 2,000, an
id that is one or none).
-}
decodeDraft : String -> Maybe Draft
decodeDraft text =
    let
        mark =
            D.map3 (\imageId picked note -> ( imageId, { picked = picked, note = note |> String.map oneLine |> cut maxNote } ))
                (D.field "image" D.int)
                (D.field "picked" D.bool)
                (D.field "note" D.string)

        kept ( imageId, m ) =
            imageId > 0 && (m.picked || m.note /= "")
    in
    D.decodeString
        (D.map4
            (\_ marks comment draftId ->
                { empty
                    | marks = marks |> List.filterMap identity |> List.filter kept |> List.take maxMarks |> Dict.fromList
                    , comment = cut maxComment comment
                    , id =
                        if validId draftId then
                            draftId

                        else
                            ""
                }
            )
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
            (D.oneOf [ D.field "id" D.string, D.succeed "" ])
        )
        text
        |> Result.toMaybe



-- KEYS


{-| What a key pressed in the viewer does.
-}
type Key
    = PickWhole
    | TogglePick
    | Move Int Int
    | LeaveField
    | CloseTray
    | CloseViewer
    | NoKey


{-| The viewer's keys (docs/client.md, "A review of a grid"). `tag` and
`id` are the focused element's (`INPUT`, `TEXTAREA`, ...; the note
field's id is `noteId`), `held` whether Ctrl, Alt or the command key is
down.

  - Escape leaves a text field first (the focus goes back to the
    viewer, the words stay), then closes the tray, then the viewer.
  - Enter in the note field leaves it too (never while an input method
    is composing there: then every key is the input method's).
  - The arrows move across the grid only while no text field has the
    focus and the tray is shut: in a field they move the caret.
  - P picks the whole variant the viewer is on, or clears its picks
    (`pickAll`); Shift and P, just the open page. On a grid a person may
    review, under the same condition (in a field it is a letter). Shift
    is the key held, not the letter's case: Caps Lock changes nothing.
    P held down is one press: its repeats do nothing. On a grid that
    asks only for a look (`picks` False) P is no key at all.

Without a review (an image that is no grid's cell, or a reader who may
not review) this is the viewer as it always was: Escape closes, the
arrows move, with or without Ctrl, Alt or the command key held.

-}
key : { reviewing : Bool, tray : Bool, picks : Bool } -> Pressed -> Key
key state event =
    let
        inField =
            event.tag == "INPUT" || event.tag == "TEXTAREA"

        -- While an input method is composing in a field, every key is
        -- its own: Enter takes a candidate, Escape drops the
        -- composition, the arrows walk the candidates.
        pressed =
            if event.composing && inField then
                { event | key = "" }

            else
                event

        free =
            not inField && not state.tray && not pressed.held

        -- With no review, the arrows are the viewer's own, whatever is
        -- held with them: as it always was.
        move dx dy =
            if free || not state.reviewing then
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
            if (pressed.tag == "INPUT" || pressed.id == noteId) && not pressed.held then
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
            if (pressed.key == "p" || pressed.key == "P") && state.reviewing && state.picks && free && not pressed.repeat then
                if pressed.shift then
                    TogglePick

                else
                    PickWhole

            else
                NoKey



-- THE VIEWER'S DOCK AND TRAY


{-| A key pressed, as the viewer reads it.
-}
type alias Pressed =
    { key : String, tag : String, id : String, held : Bool, shift : Bool, composing : Bool, repeat : Bool }


{-| A `keydown` event read: the key, the focused element's tag and id,
whether Ctrl, Alt or the command key is held, whether Shift is,
whether an input method is composing (`isComposing`, or the key code 229 some browsers
give in its place), and whether it is a held key's repeat.
-}
pressedDecoder : D.Decoder Pressed
pressedDecoder =
    D.map7 Pressed
        (D.field "key" D.string)
        (D.oneOf [ D.at [ "target", "tagName" ] D.string, D.succeed "" ])
        (D.oneOf [ D.at [ "target", "id" ] D.string, D.succeed "" ])
        (D.map3 (\c m a -> c || m || a)
            (D.oneOf [ D.field "ctrlKey" D.bool, D.succeed False ])
            (D.oneOf [ D.field "metaKey" D.bool, D.succeed False ])
            (D.oneOf [ D.field "altKey" D.bool, D.succeed False ])
        )
        (D.oneOf [ D.field "shiftKey" D.bool, D.succeed False ])
        (D.map2 (||)
            (D.oneOf [ D.field "isComposing" D.bool, D.succeed False ])
            (D.oneOf [ D.field "keyCode" D.int |> D.map ((==) 229), D.succeed False ])
        )
        (D.oneOf [ D.field "repeat" D.bool, D.succeed False ])


{-| On the note field's own `keydown`: succeeds only for an Enter that
leaves the field (then the browser's line break is prevented), never
for one an input method is composing with.
-}
enterLeaves : D.Decoder ()
enterLeaves =
    D.map2 Tuple.pair
        (D.field "key" D.string)
        (D.map2 (||)
            (D.oneOf [ D.field "isComposing" D.bool, D.succeed False ])
            (D.oneOf [ D.field "keyCode" D.int |> D.map ((==) 229), D.succeed False ])
        )
        |> D.andThen
            (\( pressed, composing ) ->
                if pressed == "Enter" && not composing then
                    D.succeed ()

                else
                    D.fail "not an Enter that leaves"
            )


{-| The dock's controls, in the page's order: Tab walks them after the
viewer's own. The one that picks just this page is there only where it
does something else than the variant's (`aloneIn`).
-}
dockIds : Cells { g | variant : Int, ask : W.Ask } -> Draft -> List String
dockIds grid draft =
    case grid.ask of
        W.AsksLook ->
            -- The note alone, and the tray's button once something is written.
            if idleOn grid draft then
                [ noteId ]

            else
                [ noteId, "av-viewer-tray" ]

        W.AsksPick ->
            wholeId
                :: (if aloneIn grid then
                        [ noteId, "av-viewer-tray" ]

                    else
                        [ pageId, noteId, "av-viewer-tray" ]
                   )


wholeId : String
wholeId =
    "av-viewer-whole"


pageId : String
pageId =
    "av-viewer-pick"


{-| The open page is the only one its variant has: to pick the one is to
pick the other.
-}
aloneIn : Cells { g | variant : Int } -> Bool
aloneIn grid =
    List.length (variantCells grid grid.variant) < 2


{-| The note field's id. It is one line (Enter leaves it), drawn as a
text area only so that it can show two lines while it is written on a
narrow screen.
-}
noteId : String
noteId =
    "av-viewer-note"


{-| The tray's id: the focus goes to it when it opens.
-}
trayId : String
trayId =
    "av-review-tray"


{-| The tray's controls, in the page's order: while it is open Tab stays
among them (a disabled one takes no focus).
-}
trayIds : List TrayRow -> Draft -> List String
trayIds listed draft =
    [ "av-tray-x" ]
        ++ List.concatMap (\r -> [ "av-tray-row-" ++ r.key, "av-tray-clear-" ++ r.key ]) listed
        ++ [ "av-tray-comment" ]
        ++ (if isBlank draft || draft.sending then
                []

            else
                [ "av-tray-discard" ]
           )
        ++ (if canSend listed draft then
                [ "av-tray-send" ]

            else
                []
           )


{-| Under the open cell: pick the whole variant (`wholeButton`), pick
just this page (smaller; its two states take the same box), the note on
this page, and the tray's button with how many rows the tray has (its
room kept at zero). Where the variant has this page alone the second
would do what the first does: its room is kept, so nothing moves from one
variant to the next, and it is gone from a grid none of whose variants
has two pages.

Under a grid that asks only for a look there is the note and nothing to
pick; the tray's button is there once a note or a comment is written
(its room kept before, so the note's field never changes size), and
until then nothing asks to be sent.

-}
dock :
    { toMsg : Msg -> msg
    , openTray : Bool -> msg
    , trayOpen : Bool
    , noting : Bool
    , focused : Bool -> msg
    , left : msg
    , done : msg
    , cancel : msg
    }
    -> Cells { g | variant : Int, page : Int, ask : W.Ask }
    -> Int
    -> Draft
    -> Html msg
dock cfg grid imageId draft =
    let
        look =
            grid.ask == W.AsksLook

        -- Nothing written on a look: the button is not there (its room is).
        idle =
            idleOn grid draft

        mark =
            markOf imageId draft

        name =
            nameAt grid.variants grid.variant ++ " · " ++ nameAt grid.pages grid.page

        count =
            List.length (trayRows grid draft)

        said =
            tally grid draft
                |> Maybe.withDefault
                    (if look then
                        "nothing written yet"

                     else
                        "nothing marked yet"
                    )

        alone =
            aloneIn grid

        onePagers =
            List.range 0 (List.length grid.variants - 1) |> List.all (\v -> List.length (variantCells grid v) < 2)
    in
    Html.div [ class "av-viewer-dock", classList [ ( "is-look", look ) ] ]
        [ -- Shown only on a phone while the note is being written (the
          -- viewer's `is-noting`): what the note is on, and the two ways
          -- out of it. Always here, so the field after it is never made
          -- anew (it would lose the focus). A press on either keeps the
          -- field's focus until its click is acted on.
          Html.div [ class "av-review-noting" ]
            [ Html.button
                [ A.type_ "button"
                , class "av-review-noting-cancel"
                , id noteCancelId
                , A.tabindex -1
                , E.preventDefaultOn "mousedown" (D.succeed ( cfg.focused True, True ))
                , E.onClick cfg.cancel
                ]
                [ Html.text "Cancel" ]
            , -- What the note is on; at the most a note holds, that
              -- it is full (the field takes no more).
              if String.length mark.note >= maxNote then
                Html.p [ class "av-review-noting-on is-full", A.attribute "role" "status" ]
                    [ Html.text (String.fromInt maxNote ++ " characters: a note holds no more") ]

              else
                Html.p [ class "av-review-noting-on" ] [ Html.text name ]
            , Html.button
                [ A.type_ "button"
                , class "av-review-noting-done"
                , id noteDoneId
                , A.tabindex -1
                , E.preventDefaultOn "mousedown" (D.succeed ( cfg.focused True, True ))
                , E.onClick cfg.done
                ]
                [ Html.text "Done" ]
            ]
        , if look then
            Html.text ""

          else
            wholeButton cfg.toMsg grid draft
        , if onePagers || look then
            Html.text ""

          else
            Html.button
                ([ A.type_ "button"
                 , class "av-review-pick"
                 , classList [ ( "is-on", mark.picked ), ( "is-spare", alone ) ]
                 , id pageId
                 , A.attribute "aria-pressed" (bool mark.picked)
                 , A.attribute "aria-label" ("Pick just this page, " ++ name)

                 -- Never `disabled`, which would drop the focus it may be
                 -- holding when the viewer moves on.
                 , A.attribute "aria-disabled" (bool alone)
                 ]
                    ++ (if alone then
                            [ A.tabindex -1 ]

                        else
                            [ A.attribute "aria-keyshortcuts" "Shift+P"
                            , A.attribute "data-tip" "Pick just this page (Shift+P)"
                            , E.onClick (cfg.toMsg (Pick imageId))
                            ]
                       )
                )
                [ pickCircle
                    (if mark.picked then
                        AllOf

                     else
                        NoneOf
                    )
                , Html.span [ class "av-review-pick-word" ]
                    [ Html.text
                        (if mark.picked then
                            "This page"

                         else
                            "Just this page"
                        )
                    ]
                ]
        , -- The field's place in the dock is one size while it is not
          -- being written in: a line beside the buttons, or on a phone a
          -- row of its own, two lines high. Written in on a phone, the
          -- dock is the field alone (`is-noting`), as tall as its words
          -- up to a few lines.
          Html.div [ class "av-review-note-box" ]
            [ Html.textarea
                [ class "av-review-note"
                , id noteId
                , A.rows 1
                , A.value mark.note
                , A.maxlength maxNote
                , A.placeholder "Add a note"
                , A.attribute "aria-label" ("Note on " ++ name)
                , A.attribute "aria-multiline" "false"
                , A.attribute "autocomplete" "off"
                , A.attribute "enterkeyhint" "done"
                , E.onInput (\words -> cfg.toMsg (Note imageId words))

                -- The focus says whether this is a phone
                -- (`compactDecoder`).
                , E.on "focus" (D.map cfg.focused compactDecoder)
                , E.onBlur cfg.left

                -- One line: Enter leaves the field (`key`) and writes
                -- no line break.
                , E.preventDefaultOn "keydown"
                    (D.map (\_ -> ( cfg.toMsg (Note imageId mark.note), True )) enterLeaves)
                ]
                []

            -- The note read back on a phone, over the field while it
            -- has no focus: one line, with an ellipsis where there is
            -- more (05-workspace.css). The field says it to a reader.
            , Html.p [ class "av-review-note-read", A.attribute "aria-hidden" "true" ] [ Html.text (String.trim mark.note) ]
            ]
        , Html.button
            ([ A.type_ "button"
             , class "av-review-open"
             , classList [ ( "is-idle", idle ) ]
             , id "av-viewer-tray"
             , A.attribute "aria-label" (yours grid.ask ++ ": " ++ said)
             , A.attribute "aria-expanded" (bool cfg.trayOpen)
             , A.attribute "aria-controls" trayId
             ]
                ++ (if idle then
                        -- Never `disabled` (it would drop a focus it holds
                        -- as the last note is cleared): out of the tab
                        -- order and of what is read out.
                        [ A.tabindex -1, A.attribute "aria-hidden" "true" ]

                    else
                        [ A.attribute "data-tip" (yours grid.ask), E.onClick (cfg.openTray (not cfg.trayOpen)) ]
                   )
            )
            [ Html.span [ class "av-review-open-word" ]
                [ Html.text
                    (if look then
                        "Notes"

                     else
                        "Review"
                    )
                ]
            , Html.span [ class "av-review-count", classList [ ( "is-zero", count == 0 ) ], A.attribute "aria-hidden" "true" ] [ Html.text (String.fromInt count) ]
            ]
        ]


{-| A note being written: the cell it is on, what the note said when the
field took the focus (Cancel puts it back), and whether it is written on
a phone (`compact`: a narrow screen, or a short one that is touched),
where the dock is the note alone.
-}
type alias Noting =
    { image : Int, before : String, compact : Bool }


{-| The note of a cell as its field takes the focus.
-}
noting : Bool -> Int -> Draft -> Noting
noting compact imageId draft =
    { image = imageId, before = (markOf imageId draft).note, compact = compact }


{-| On the note field's `focus`: whether it is written on a phone, which
the script says on the field itself as the focus arrives
(workspace\_viewer.js, `avCompact`); not said, it is not.
-}
compactDecoder : D.Decoder Bool
compactDecoder =
    D.oneOf [ D.at [ "target", "avCompact" ] D.bool, D.succeed False ]


{-| A note cancelled: the cell's note as it was before it was written in.
-}
cancelNote : Noting -> Msg
cancelNote was =
    Note was.image was.before


{-| The two buttons over the note while it is written on a phone.
-}
noteCancelId : String
noteCancelId =
    "av-viewer-note-cancel"


noteDoneId : String
noteDoneId =
    "av-viewer-note-done"


{-| A grid that asks only for a look, with nothing written on it: no
note and no comment. Then the tray's button is not offered. A comment
alone (its notes removed since) keeps the button: the tray is the only
way back to it.
-}
idleOn : Cells { g | ask : W.Ask } -> Draft -> Bool
idleOn grid draft =
    grid.ask == W.AsksLook && trayRows grid draft == [] && String.trim draft.comment == ""


{-| What the tray is called: "Your review", or "Your notes" of a grid that
asks only for a look.
-}
yours : W.Ask -> String
yours ask =
    case ask of
        W.AsksPick ->
            "Your review"

        W.AsksLook ->
            "Your notes"


{-| The dock's large button: the variant's name in its words and under them
how many pages that is, or how many of them are picked. One box whatever
it says.
-}
wholeButton : (Msg -> msg) -> Cells { g | variant : Int } -> Draft -> Html msg
wholeButton toMsg grid draft =
    let
        name =
            nameAt grid.variants grid.variant

        total =
            List.length (variantCells grid grid.variant)

        whole =
            wholeOf grid draft grid.variant

        pages =
            pagesOf total
    in
    Html.button
        [ A.type_ "button"
        , class "av-pick-whole"
        , classList [ ( "is-on", whole == AllOf ) ]
        , id wholeId
        , A.attribute "aria-pressed" (pressedOf whole)
        , A.attribute "aria-label" ("Pick " ++ name ++ ", " ++ pages)
        , A.attribute "aria-keyshortcuts" "P"
        , A.attribute "data-tip" ("Pick " ++ pages ++ " (P)")
        , E.onClick (toMsg (pickAll grid grid.variant))
        ]
        [ pickCircle whole
        , Html.span [ class "av-pick-whole-words" ]
            [ Html.span [ class "av-pick-whole-line" ]
                (if whole == AllOf then
                    [ Html.span [ class "av-pick-whole-name" ] [ Html.text name ], Html.text "\u{00A0}picked" ]

                 else
                    [ Html.text "Pick\u{00A0}", Html.span [ class "av-pick-whole-name" ] [ Html.text name ] ]
                )
            , Html.span [ class "av-pick-whole-state" ]
                [ Html.text
                    (case whole of
                        SomeOf n ->
                            String.fromInt n ++ " of " ++ String.fromInt total ++ " pages picked"

                        _ ->
                            pages
                    )
                ]
            ]
        ]


pagesOf : Int -> String
pagesOf total =
    if total == 1 then
        "1 page"

    else
        "all " ++ String.fromInt total ++ " pages"


{-| `aria-pressed` for a variant: a page or more short of all is "mixed".
-}
pressedOf : Whole -> String
pressedOf whole =
    case whole of
        AllOf ->
            "true"

        SomeOf _ ->
            "mixed"

        NoneOf ->
            "false"


{-| The mark of a pick: an empty ring, a check for all of it, a dash for
some.
-}
pickCircle : Whole -> Html msg
pickCircle whole =
    Html.span
        [ class "av-pick-circle"
        , classList [ ( "is-all", whole == AllOf ), ( "is-some", pressedOf whole == "mixed" ) ]
        , A.attribute "aria-hidden" "true"
        ]
        [ Icon.icon "check" Icon.S16 ]


bool : Bool -> String
bool b =
    if b then
        "true"

    else
        "false"


{-| The tray, over the viewer (it never moves the image): a row for each
thing marked (`trayRows`: its thumbnail, "Variant, all 5 pages" or
"Variant · Page", picked or not, the note; a tap goes to that cell, the
cross clears it), one comment on the
whole, and Discard and Send review. Its height is its own, whatever it
lists, so its buttons never move. Of a grid that asks only for a look it
is "Your notes", lists the notes, and sends with Send notes.
-}
tray :
    { toMsg : Msg -> msg, openTray : Bool -> msg, go : Int -> msg, thumb : Int -> Maybe String }
    -> Cells { g | ask : W.Ask }
    -> Draft
    -> Html msg
tray cfg grid draft =
    let
        look =
            grid.ask == W.AsksLook

        title =
            yours grid.ask

        listed =
            trayRows grid draft

        row r =
            ( r.key
            , Html.li [ class "av-review-row" ]
                [ Html.button
                    [ A.type_ "button"
                    , class "av-review-row-go"
                    , id ("av-tray-row-" ++ r.key)
                    , A.attribute "aria-label" ("Go to " ++ r.name)
                    , E.onClick (cfg.go r.imageId)
                    ]
                    (thumbView (cfg.thumb r.imageId) :: rowWords r.name r.picked r.note False)
                , Html.button
                    [ A.type_ "button"
                    , class "av-review-row-clear"
                    , id ("av-tray-clear-" ++ r.key)
                    , A.attribute "aria-label" ("Remove " ++ r.name ++ " from " ++ String.toLower title)
                    , A.attribute "data-tip" "Remove"
                    , E.onClick (cfg.toMsg (Clear r.clears))
                    ]
                    [ Icon.icon "x-mark" Icon.S20 ]
                ]
            )
    in
    Html.section
        [ class "av-review-tray"
        , id trayId
        , A.attribute "aria-label" title
        , A.tabindex -1
        ]
        [ Html.div [ class "av-review-tray-head" ]
            [ Html.h2 [ class "av-review-tray-title" ] [ Html.text title ]
            , Html.p [ class "av-review-tray-tally", A.attribute "aria-live" "polite" ]
                -- Not the comment: its field is in view here.
                [ Html.text
                    (tally grid { draft | comment = "" }
                        |> Maybe.withDefault
                            (if look then
                                "Nothing written yet"

                             else
                                "Nothing marked yet"
                            )
                    )
                ]
            , Html.button
                [ A.type_ "button"
                , class "av-viewer-btn"
                , id "av-tray-x"
                , A.attribute "aria-label" ("Close " ++ String.toLower title)
                , A.attribute "data-tip" "Close"
                , E.onClick (cfg.openTray False)
                ]
                [ Icon.icon "chevron-down" Icon.S24 ]
            ]
        , if listed == [] then
            Html.p [ class "av-review-rows is-empty" ]
                [ Html.text
                    (if look then
                        "Write a note on a picture and it is listed here."

                     else
                        "Pick a variant or a page, or write a note on one, and it is listed here."
                    )
                ]

          else
            Keyed.ul [ class "av-review-rows" ] (List.map row listed)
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
                , A.disabled (not (canSend listed draft))
                , E.onClick (cfg.toMsg Send)
                ]
                [ Html.text
                    (if draft.sending then
                        "Sending"

                     else if look then
                        "Send notes"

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


{-| Over a variant's column in the thread, under its name: pick all of it
from there, or clear its picks. One box whatever it says.
-}
gridPick : (Msg -> msg) -> Int -> Cells g -> Draft -> Int -> Html msg
gridPick toMsg gridMessageId grid draft variant =
    let
        total =
            List.length (variantCells grid variant)

        whole =
            wholeOf grid draft variant
    in
    if total == 0 then
        Html.span [ class "av-grid-pick is-none", A.attribute "aria-hidden" "true" ] []

    else
        Html.button
            [ A.type_ "button"
            , class "av-grid-pick"
            , classList [ ( "is-on", whole == AllOf ) ]
            , id ("av-grid-pick-" ++ String.fromInt gridMessageId ++ "-" ++ String.fromInt variant)
            , A.attribute "aria-pressed" (pressedOf whole)
            , A.attribute "aria-label" ("Pick " ++ nameAt grid.variants variant ++ ", " ++ pagesOf total)
            , E.onClick (toMsg (pickAll grid variant))
            ]
            [ pickCircle whole
            , Html.span []
                [ Html.text
                    (case whole of
                        AllOf ->
                            "Picked"

                        SomeOf n ->
                            String.fromInt n ++ " of " ++ String.fromInt total

                        NoneOf ->
                            if total == 1 then
                                "Pick"

                            else
                                "Pick all " ++ String.fromInt total
                    )
                ]
            ]


{-| Under a grid in the thread, one quiet line whose room is always
kept: "Review in progress: 1 variant picked, 1 note" while this browser holds a
draft (it opens the viewer's tray), else the way in. Under a grid that
asks only for a look it says only what is true there: the way in names no
pick, and notes written and not sent read "1 note, not sent yet".
-}
line : { open : msg, resume : msg } -> W.Ask -> Int -> Maybe String -> Html msg
line cfg ask gridMessageId said =
    case said of
        Just words ->
            Html.button
                [ A.type_ "button"
                , class "av-review-line is-draft"
                , id ("av-review-line-" ++ String.fromInt gridMessageId)
                , E.onClick cfg.resume
                ]
                [ Icon.icon "pencil" Icon.S12
                , Html.span [ class "av-review-line-words" ]
                    [ Html.text
                        (case ask of
                            W.AsksPick ->
                                "Review in progress: " ++ words

                            W.AsksLook ->
                                words ++ ", not sent yet"
                        )
                    ]
                ]

        Nothing ->
            Html.button
                [ A.type_ "button"
                , class "av-review-line"
                , id ("av-review-line-" ++ String.fromInt gridMessageId)
                , E.onClick cfg.open
                ]
                [ Html.span [ class "av-review-line-words" ]
                    [ Html.text
                        (case ask of
                            W.AsksPick ->
                                "Pick one here, or open a mock to leave a note"

                            W.AsksLook ->
                                "Open one to look closer or leave a note"
                        )
                    ]
                ]


{-| What a sent review shows, a row each: as the tray's (`trayRows`), a
variant picked whole is one row, first. Whether it was whole is read from
the grid where that is on the page (`grid`): every page the variant has
is an item, picked. Without the grid each page is its own row, as sent.
`key` is the row's own; `image` the one it opens (Nothing once it is
gone: a whole variant's is the first still there).
-}
sentRows : Maybe (Cells g) -> W.Review -> List { key : String, name : String, picked : Bool, note : String, image : Maybe W.Image }
sentRows grid review =
    let
        pickedOf v =
            review.items |> List.filter (\i -> i.variant == v && i.picked)

        isWhole v =
            case grid of
                Just g ->
                    let
                        pages =
                            g.cells |> List.filter (\c -> c.variant == v) |> List.map .page |> List.sort
                    in
                    List.length pages > 1 && List.sort (List.map .page (pickedOf v)) == pages

                Nothing ->
                    False

        wholes =
            case grid of
                Just g ->
                    List.range 0 (List.length g.variants - 1) |> List.filter isWhole

                Nothing ->
                    []

        whole v =
            let
                items =
                    pickedOf v
            in
            { key = "all-" ++ String.fromInt v
            , name = allOf (items |> List.head |> Maybe.map .variantName |> Maybe.withDefault "") (List.length items)
            , picked = True
            , note = ""
            , image = items |> List.filterMap .image |> List.head
            }

        page ( n, i ) =
            { key = String.fromInt n
            , name = i.variantName ++ " · " ++ i.pageName
            , picked = i.picked && not (List.member i.variant wholes)
            , note = i.note |> Maybe.withDefault ""
            , image = i.image
            }
    in
    List.map whole wholes
        ++ (review.items
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, i ) -> i.note /= Nothing || not (List.member i.variant wholes))
                |> List.map page
           )


{-| A sent review as everyone reads it: the comment if there is one,
then its rows (`sentRows`: a thumbnail, the name, the Picked chip, the
note; "Notes on the pictures" over those of a grid that asked only for
a look). A row opens the viewer on its cell of the grid (`open`, given the
row's id for the focus to come back to; Nothing when the cell is not on
the page: then the row is a link to the image); once the image is gone
the row says so and is no control. The words are text, whatever they
hold.
-}
message : { open : String -> Int -> Maybe msg, itemId : String -> String } -> Maybe (Cells g) -> W.Review -> Html msg
message cfg grid review =
    let
        item r =
            let
                words =
                    rowWords r.name r.picked r.note (r.image == Nothing)

                itemId =
                    cfg.itemId r.key
            in
            Html.li [ class "av-review-row" ]
                [ case r.image of
                    Just img ->
                        case cfg.open itemId img.id of
                            Just open ->
                                Html.button
                                    [ A.type_ "button"
                                    , class "av-review-row-go"
                                    , id itemId
                                    , A.attribute "aria-label" ("View " ++ r.name)
                                    , E.onClick open
                                    ]
                                    (thumbView (Just img.url) :: words)

                            Nothing ->
                                Html.a
                                    [ class "av-review-row-go"
                                    , id itemId
                                    , A.href img.url
                                    , A.target "_blank"
                                    , A.rel "noopener noreferrer"
                                    , A.attribute "aria-label" ("Open " ++ r.name ++ " in a new tab")
                                    ]
                                    (thumbView (Just img.url) :: words)

                    Nothing ->
                        Html.div [ class "av-review-row-go is-gone", id itemId ]
                            (thumbView Nothing :: words)
                ]
    in
    Html.div [ class "av-review-msg" ]
        ([ Html.p [ class "av-review-msg-head" ]
            [ Html.text
                (case review.ask of
                    W.AsksPick ->
                        "Review of the mocks"

                    W.AsksLook ->
                        "Notes on the pictures"
                )
            ]
         ]
            ++ (case review.comment of
                    Just words ->
                        [ Html.p [ class "av-review-msg-comment" ] [ Html.text words ] ]

                    Nothing ->
                        []
               )
            ++ (if review.items == [] then
                    []

                else
                    [ Html.ul [ class "av-review-rows" ] (List.map item (sentRows grid review)) ]
               )
        )
