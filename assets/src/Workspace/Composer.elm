module Workspace.Composer exposing
    ( Place(..)
    , Seen
    , Step(..)
    , cap
    , ceiling
    , chips
    , chipsRow
    , draftKey
    , enterHint
    , floor
    , head
    , keep
    , kept
    , moved
    , place
    , refocus
    , seen
    , strip
    , unseen
    )

{-| The rules of the box a message is written in (docs/client.md, "The
composer on a phone"), none of them drawing anything: how tall the box may
grow in the room the screen has left, what gives way to it while the
keyboard is up, what its Enter key says, where the caret goes after a
send, and which words belong to which thread.

They are kept apart from the page so that a shared text area can take
them as they are.

-}

import Json.Decode as D


{-| What `workspace.js` measures of the pane the composer is in, told
whenever it changes: whether the main pointer is a finger, whether the
keyboard is up, the height the thread's head, the thread, the chips and
the box share (`room`), and the head's own height.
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


{-| The thread's head stays unless the keyboard is up and, with it, a box
of one line would leave the thread less than its strip (a phone on its
side).
-}
head : Seen -> Bool
head s =
    not s.keyboard || s.room <= 0 || s.room - s.head - floor >= strip


{-| What the thread, the chips and the box share once the head has its
part (or has given way).
-}
under : Seen -> Int
under s =
    if head s then
        s.room - s.head

    else
        s.room


{-| The chips' row: always without a keyboard. With one, only while
nothing is written (they are answers given instead of writing) and the
thread keeps its strip over them and a box of one line.
-}
chips : Seen -> Bool -> Bool
chips s blank =
    not s.keyboard || (blank && (s.room <= 0 || under s - chipsRow - floor >= strip))


{-| How tall the box may grow, in px: the smaller of the ceiling and the
room that still leaves the thread its strip, and never under one line.
Under the ceiling it is a whole number of lines, so no line is cut in
half at the box's edge.
-}
cap : Seen -> Bool -> Int
cap s blank =
    if s.room <= 0 then
        ceiling

    else
        let
            row =
                if chips s blank then
                    chipsRow

                else
                    0

            fits =
                under s - row - strip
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


{-| The key the device keeps a place's words under: the workspace, the
person and the thread in it (0 is the new thread's box, which no thread's
id is), so two people in one browser, two workspaces and two threads
never read each other's. Nobody known: nothing is kept.
-}
draftKey : { a | slug : String, readerId : String } -> Place -> Maybe String
draftKey config at =
    if config.slug == "" || config.readerId == "" then
        Nothing

    else
        Just
            ("av-draft-"
                ++ config.slug
                ++ "-"
                ++ config.readerId
                ++ "-"
                ++ (case at of
                        Thread id ->
                            String.fromInt id

                        New ->
                            "0"
                   )
            )


{-| What is written to the device for these words: the words themselves,
and nothing (which forgets the key) for words that are only space.
-}
keep : String -> String
keep words =
    if String.trim words == "" then
        ""

    else
        words


{-| The words the device answered with.
-}
kept : Maybe String -> String
kept value =
    keep (Maybe.withDefault "" value)


{-| What follows a step of the page for the words in the box.
-}
type Step
    = Still
      -- the words changed where they are: the device keeps them
    | Write Place String
      -- another place: the box is emptied, and the place's own words asked for
    | Fetch Place
      -- no composer any more: the box is emptied
    | Empty


{-| Words never travel: written in one place they are kept under that
place; when the place changes the box is emptied, and what was kept for
the new place is asked back.
-}
moved : { from : Maybe Place, to : Maybe Place, was : String, now : String } -> Step
moved { from, to, was, now } =
    if from == to then
        case to of
            Just at ->
                if was == now then
                    Still

                else
                    Write at now

            Nothing ->
                Still

    else
        case to of
            Just at ->
                Fetch at

            Nothing ->
                Empty
