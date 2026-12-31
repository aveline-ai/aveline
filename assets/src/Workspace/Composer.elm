module Workspace.Composer exposing
    ( Place(..)
    , Seen
    , cap
    , ceiling
    , chips
    , chipsRow
    , draftKey
    , enterHint
    , floor
    , follows
    , head
    , keep
    , kept
    , place
    , placeId
    , placeOf
    , read
    , refocus
    , seen
    , strip
    , switch
    , typed
    , unseen
    , writes
    )

{-| The rules of the box a message is written in (docs/client.md, "The
composer on a phone"), none of them drawing anything: how tall the box may
grow in the room the screen has left, what gives way to it while the
keyboard is up, what its Enter key says, where the caret goes after a
send, and which words belong to which thread.

They are kept apart from the page so that a shared text area can take
them as they are.

-}

import Dict exposing (Dict)
import Json.Decode as D


{-| What `workspace.js` measures of the pane the composer is in, told
whenever it changes: whether the main pointer is a finger, whether the
keyboard is up, the height the thread's head, the thread, the foot's line,
the chips, the images waiting and the box share (`room`), and the head's
own height.
-}
type alias Seen =
    { coarse : Bool
    , keyboard : Bool
    , room : Int
    , head : Int
    }


{-| Before anything was measured: a desk, no keyboard, room unknown.
-}
unseen : Seen
unseen =
    { coarse = False, keyboard = False, room = 0, head = 0 }


seen : D.Decoder Seen
seen =
    D.map4 Seen
        (D.field "coarse" D.bool)
        (D.field "keyboard" D.bool)
        (D.field "room" D.int)
        (D.field "head" D.int)


{-| The least of the thread left in view over the composer, in px: two
lines of a message, enough to see what is being answered.
-}
strip : Int
strip =
    56


{-| The box is never shorter than one line (a 44 px target).
-}
floor : Int
floor =
    44


{-| The box is never taller than this, however much room there is.
-}
ceiling : Int
ceiling =
    160


{-| The chips' row and the gap under it.
-}
chipsRow : Int
chipsRow =
    50


{-| The foot's line (who is typing, the aside's warning) and the gap
under it.
-}
lineRow : Int
lineRow =
    22


{-| The row of images waiting to be sent and the gap under it: as it is,
and as it is made where there is no room (`is-tight`).
-}
imagesRow : Bool -> Bool -> Int
imagesRow images tight =
    if not images then
        0

    else if tight then
        38

    else
        72


{-| The thread's head and the foot's line stay unless the keyboard is up
and, with them, a box of one line would leave the thread less than its
strip (a phone on its side). `images`: some are waiting to be sent.
-}
head : Seen -> Bool -> Bool
head s images =
    not s.keyboard || s.room <= 0 || s.room - s.head - lineRow - imagesRow images False - floor >= strip


{-| What the thread, the chips and the box share once the head, the line
and the images have their part (or have given way).
-}
under : Seen -> Bool -> Int
under s images =
    if head s images then
        s.room - s.head - lineRow - imagesRow images False

    else
        s.room - imagesRow images True


{-| The chips' row: there without a keyboard, away with one, whatever is
in the box, so nothing moves between one message and the next. (They are
answers given instead of writing; they are back when the keyboard goes.)
-}
chips : Seen -> Bool
chips s =
    not s.keyboard


{-| How tall the box may grow, in px: the smaller of the ceiling and the
room that still leaves the thread its strip, and never under one line.
Under the ceiling it is a whole number of lines, so no line is cut in
half at the box's edge.
-}
cap : Seen -> Bool -> Int
cap s images =
    if s.room <= 0 then
        ceiling

    else
        let
            row =
                if chips s then
                    chipsRow

                else
                    0

            fits =
                under s images - row - strip
        in
        if fits >= ceiling then
            ceiling

        else
            max floor (lines ((fits - edges) * 10 // lineTenths))


{-| The box's own edges (its padding and border), and a line of its words
in tenths of a px (16 px at 1.4), as 05-workspace's `.av-input` has them.
-}
edges : Int
edges =
    22


lineTenths : Int
lineTenths =
    224


{-| The height of a box of so many lines, in whole px.
-}
lines : Int -> Int
lines n =
    edges + (n * lineTenths + 9) // 10


{-| What the keyboard's Enter key says, which is what it does: a new line
on a touch screen (the button sends there), a send where Enter sends.
-}
enterHint : Seen -> String
enterHint s =
    if s.coarse then
        "enter"

    else
        "send"


{-| After a send the caret goes back in the box: with the keyboard up (so
it stays up) and at a desk. On a touch screen with no keyboard showing it
is left alone, so none comes up unasked.
-}
refocus : Seen -> Bool
refocus s =
    s.keyboard || not s.coarse



-- THE WORDS OF EACH THREAD


{-| Where words are written: a thread, or the new thread's box.
-}
type Place
    = Thread Int
    | New


place : { selected : Maybe Int, composing : Bool } -> Maybe Place
place at =
    case at.selected of
        Just id ->
            Just (Thread id)

        Nothing ->
            if at.composing then
                Just New

            else
                Nothing


{-| A place as a number: the thread's id, and 0 for the new thread's box
(which no thread's id is).
-}
placeId : Place -> Int
placeId at =
    case at of
        Thread id ->
            id

        New ->
            0


{-| The key the device keeps a place's words under: the workspace, the
person and the place, so two people in one browser, two workspaces and
two threads never read each other's. Nobody known: nothing is kept.
-}
draftKey : { a | slug : String, readerId : String } -> Int -> Maybe String
draftKey config at =
    if config.slug == "" || config.readerId == "" then
        Nothing

    else
        Just (prefix config ++ String.fromInt at)


prefix : { a | slug : String, readerId : String } -> String
prefix config =
    "av-draft-" ++ config.slug ++ "-" ++ config.readerId ++ "-"


{-| The place a key of this person's in this workspace is for.
-}
placeOf : { a | slug : String, readerId : String } -> String -> Maybe Int
placeOf config key =
    if config.slug /= "" && config.readerId /= "" && String.startsWith (prefix config) key then
        String.toInt (String.dropLeft (String.length (prefix config)) key)

    else
        Nothing


{-| Words as they are kept: themselves, and nothing (which forgets the
key) for words that are only space.
-}
keep : String -> String
keep words =
    if String.trim words == "" then
        ""

    else
        words


{-| The words the device answered with.
-}
read : Maybe String -> String
read value =
    keep (Maybe.withDefault "" value)


{-| What the device keeps for every place: the words of its messages not
yet answered (on their way, or failed) and then the words in its box, a
blank line between, so that the words of an unsent message are never
only in the page's memory: after a reload they are in the box. A place
with neither keeps nothing.
-}
kept : { drafts : Dict Int String, unsent : List ( Int, String ) } -> Dict Int String
kept { drafts, unsent } =
    let
        add ( at, words ) all =
            if keep words == "" then
                all

            else
                Dict.update at (\was -> Just (Maybe.withDefault [] was ++ [ words ])) all
    in
    List.foldl add Dict.empty (unsent ++ Dict.toList drafts)
        |> Dict.map (\_ all -> String.join "\n\n" all)


{-| What to write to the device after a step: each place whose kept words
changed, with what they are now (nothing forgets the key).
-}
writes : Dict Int String -> Dict Int String -> List ( Int, String )
writes before after =
    Dict.merge
        (\at _ all -> ( at, "" ) :: all)
        (\at was now all ->
            if was == now then
                all

            else
                ( at, now ) :: all
        )
        (\at now all -> ( at, now ) :: all)
        before
        after
        []
        |> List.reverse


{-| Words never travel. When the place shown changes, the words in the
box are put by under the place they were written in (in the page's
memory too, so a device that keeps nothing loses nothing while the page
is open) and the box takes the new place's own.
-}
switch : { from : Maybe Place, to : Maybe Place, box : String, drafts : Dict Int String } -> { box : String, drafts : Dict Int String }
switch { from, to, box, drafts } =
    if from == to then
        { box = box, drafts = drafts }

    else
        let
            put =
                case from of
                    Just at ->
                        if keep box == "" then
                            Dict.remove (placeId at) drafts

                        else
                            Dict.insert (placeId at) box drafts

                    Nothing ->
                        drafts
        in
        { box = to |> Maybe.andThen (\at -> Dict.get (placeId at) put) |> Maybe.withDefault ""
        , drafts = to |> Maybe.map (\at -> Dict.remove (placeId at) put) |> Maybe.withDefault put
        }


{-| Words typed, with the place their box was drawn for. A key can arrive
after the place changed and before the box is drawn again, carrying the
old place's words: they are put by under their own place, and the box of
the place now shown is left as it is.
-}
typed : { open : Maybe Place, for : Maybe Place, words : String, box : String, drafts : Dict Int String } -> { box : String, drafts : Dict Int String }
typed { open, for, words, box, drafts } =
    if for == open then
        { box = words, drafts = drafts }

    else
        case for of
            Just at ->
                { box = box
                , drafts =
                    if keep words == "" then
                        Dict.remove (placeId at) drafts

                    else
                        Dict.insert (placeId at) words drafts
                }

            Nothing ->
                { box = box, drafts = drafts }


{-| The kept words of a place changed in another tab (sent there, or
written on): a box that still holds exactly what was kept follows the
change; one the person has since written in is left alone.
-}
follows : { box : String, old : Maybe String, new : Maybe String } -> Maybe String
follows { box, old, new } =
    if keep box == read old && read old /= read new then
        Just (read new)

    else
        Nothing
