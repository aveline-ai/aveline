module Workspace.Composer exposing
    ( Place(..)
    , Seen
    , Unsent
    , box
    , cap
    , ceiling
    , chips
    , chipsRow
    , decodeUnsent
    , draftKey
    , encodeUnsent
    , enterHint
    , floor
    , follows
    , head
    , keep
    , place
    , placeId
    , placeOf
    , read
    , rebox
    , ref
    , refocus
    , rewrites
    , seen
    , sentElsewhere
    , strip
    , switch
    , takes
    , took
    , typed
    , unanswered
    , unseen
    , unsentKey
    , unsentPlace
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
import Json.Encode as E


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


{-| A message sent and not yet answered, as the device keeps it.
-}
type alias Unsent =
    { ref : String, words : String }


{-| The place a key of unanswered words is for.
-}
unsentPlace : { a | slug : String, readerId : String } -> String -> Maybe Int
unsentPlace config key =
    unsentKey config 0
        |> Maybe.map (String.dropRight 1)
        |> Maybe.andThen
            (\start ->
                if String.startsWith start key then
                    String.toInt (String.dropLeft (String.length start) key)

                else
                    Nothing
            )


{-| The key the device keeps a place's unanswered messages under (their
words, on their way or failed): apart from the box's words, so that
typing never touches them and they are read back only when the page is
loaded.
-}
unsentKey : { a | slug : String, readerId : String } -> Int -> Maybe String
unsentKey config at =
    if config.slug == "" || config.readerId == "" then
        Nothing

    else
        Just ("av-unsent-" ++ config.slug ++ "-" ++ config.readerId ++ "-" ++ String.fromInt at)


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


{-| Unanswered messages as the device keeps them: a list (JSON) of each
one's `client_ref` and words, and nothing for none. The key is shared by
every tab of the browser: `workspace.js` merges a tab's own entries into
what the key holds and takes out only that tab's, so one tab never writes
over another's.
-}
encodeUnsent : List Unsent -> String
encodeUnsent entries =
    case List.filter (\e -> keep e.words /= "") entries of
        [] ->
            ""

        some ->
            E.encode 0 (E.list (\e -> E.object [ ( "ref", E.string e.ref ), ( "words", E.string e.words ) ]) some)


{-| (A bare string is an entry too: the list as it was first kept.)
-}
decodeUnsent : Maybe String -> List Unsent
decodeUnsent value =
    value
        |> Maybe.andThen
            (D.decodeString
                (D.list
                    (D.oneOf
                        [ D.map2 Unsent (D.field "ref" D.string) (D.field "words" D.string)
                        , D.map (Unsent "") D.string
                        ]
                    )
                )
                >> Result.toMaybe
            )
        |> Maybe.withDefault []
        |> List.filter (\e -> keep e.words /= "")


{-| The box after a load of the page: the words of the messages that were
never answered, then the words that were in the box, a blank line between.
-}
box : { unsent : List String, draft : String } -> String
box { unsent, draft } =
    List.filter (\w -> keep w /= "") (unsent ++ [ draft ]) |> String.join "\n\n"


{-| The unanswered messages that the thread does not already hold: a send
whose answer was lost (the page reloaded while it was on its way) may
have been taken by the server. `mine` is the words of the reader's own
messages in the thread from the last two minutes; each of those accounts
for one unanswered message of the same words.
-}
unanswered : { unsent : List Unsent, mine : List String } -> List Unsent
unanswered { unsent, mine } =
    List.foldl
        (\entry ( left, taken ) ->
            if List.member (String.trim entry.words) taken then
                ( left, remove (String.trim entry.words) taken )

            else
                ( left ++ [ entry ], taken )
        )
        ( [], mine )
        unsent
        |> Tuple.first


remove : a -> List a -> List a
remove one all =
    case all of
        [] ->
            []

        first :: rest ->
            if first == one then
                rest

            else
                first :: remove one rest


{-| What to write to the device after a step of the person's own: each
place whose kept value changed, with what it is now (nothing forgets the
key).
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
switch at =
    if at.from == at.to then
        { box = at.box, drafts = at.drafts }

    else
        let
            put =
                case at.from of
                    Just from ->
                        if keep at.box == "" then
                            Dict.remove (placeId from) at.drafts

                        else
                            Dict.insert (placeId from) at.box at.drafts

                    Nothing ->
                        at.drafts
        in
        { box = at.to |> Maybe.andThen (\to -> Dict.get (placeId to) put) |> Maybe.withDefault ""
        , drafts = at.to |> Maybe.map (\to -> Dict.remove (placeId to) put) |> Maybe.withDefault put
        }


{-| Words typed, with the place their box was drawn for. A key can arrive
after the place changed and before the box is drawn again, carrying the
old place's words: they are put by under their own place, and the box of
the place now shown is left as it is.
-}
typed : { open : Maybe Place, for : Maybe Place, words : String, box : String, drafts : Dict Int String } -> { box : String, drafts : Dict Int String }
typed at =
    if at.for == at.open then
        { box = at.words, drafts = at.drafts }

    else
        case at.for of
            Just for ->
                { box = at.box
                , drafts =
                    if keep at.words == "" then
                        Dict.remove (placeId for) at.drafts

                    else
                        Dict.insert (placeId for) at.words at.drafts
                }

            Nothing ->
                { box = at.box, drafts = at.drafts }


{-| What the device kept for a place, answered the first time the place
is opened in the page's life: taken only by a box its person has not
typed in, and only when there is something (a device that keeps nothing
never empties a box).
-}
takes : { touched : Bool, kept : Maybe String } -> Bool
takes { touched, kept } =
    not touched && read kept /= ""


{-| The box that takes the kept words: what it already holds stays first
(unanswered words put back at the load, or the words of a search a thread
is started about), a blank line, then the kept words. Nothing is lost.
-}
took : { box : String, kept : String } -> String
took at =
    if keep at.box == "" || at.box == at.kept then
        at.kept

    else
        at.box ++ "\n\n" ++ at.kept


{-| The box after some of the unanswered words put back in it were found
in the thread: those are taken out of its start, the rest stays.
-}
rebox : { box : String, was : List String, now : List String } -> String
rebox at =
    let
        head_ =
            box { unsent = at.was, draft = "" }
    in
    if String.startsWith head_ at.box then
        box { unsent = at.now, draft = String.dropLeft (String.length head_) at.box |> dropBlank }

    else
        at.box


dropBlank : String -> String
dropBlank words =
    if String.startsWith "\n\n" words then
        String.dropLeft 2 words

    else
        words


{-| The kept words of a place went away in another tab (sent there, or
taken out of its box). A box this tab's person has not typed in during
the page's life empties (it held only what the device kept), so words
sent in one tab are not sent again from another. That is all that is ever
followed: a box that has been typed in follows nothing, no box is ever
filled or changed by what another tab writes, and nothing heard is ever
written back to the device (`Page.update`), so two tabs cannot pass words
back and forth.
-}
follows : { touched : Bool, new : Maybe String } -> Bool
follows at =
    not at.touched && read at.new == ""


{-| The kept words of a place went away in another tab while this tab's
box, typed in, still holds words: the device would keep nothing of them
(the last writer's word stands), so this tab writes its own back, once.
It cannot go round: only a key going away is answered, never a key
changed, and what is written back is words, not a key going away; a tab
whose box is empty or was never typed in writes nothing.
-}
rewrites : { touched : Bool, box : String, new : Maybe String } -> Bool
rewrites at =
    at.touched && keep at.box /= "" && read at.new == ""


{-| A message was sent from another tab (an entry in the unanswered list
that is not this tab's) with exactly the words this box holds: the box
empties, so one more tap cannot send them twice. A box that has moved on
by a single character is left: words are never lost.
-}
sentElsewhere : { box : String, entries : List Unsent, own : List String } -> Bool
sentElsewhere at =
    keep at.box /= "" && List.any (\e -> not (List.member e.ref at.own) && String.trim e.words == String.trim at.box) at.entries


{-| A message's `client_ref`: the page's count of its sends, the clock's
last digits, and the tab's own characters (random, made once when the
page loaded: `Config.tab`). The count tells one page's messages apart;
the tab's characters tell two tabs' apart, which share the unanswered
list on the device and must never take each other's entry for their own
(two tabs opened in the same moment have the same count and clock). Only
letters and digits of the tab are used, 16 at most, so the ref is always
one the server takes (letters, digits and `-`, 40 bytes at most).
-}
ref : { tab : String, n : Int, now : Int } -> String
ref at =
    let
        tab =
            String.filter Char.isAlphaNum at.tab |> String.left 16
    in
    "c"
        ++ String.fromInt at.n
        ++ "-"
        ++ String.fromInt (modBy 100000 at.now)
        ++ (if tab == "" then
                ""

            else
                "-" ++ tab
           )
