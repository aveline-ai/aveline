module Workspace.DocDraft exposing (Gone(..), Kept, after, decode, docOf, encode, gone, joined, key, moved, old, same, takes, value)

{-| A doc being written, kept on the device (docs/client.md, "A doc's
draft"): the rules, pure. The words of an editor (a new doc's, or one
doc's) are written to the device as their person types them, under a key
of the workspace, the person and the doc, and read back when the editor
is opened again: after leaving it, after a reload. Forgotten when the doc
is saved with exactly these words, when the draft is discarded, and at
log-out (`app.js`). Closing the editor keeps it.

As the composer's (`Workspace.Composer`): a tab writes only on its own
person's act, never on hearing anything. The one thing a tab hears is a
draft going from the device in another tab (`gone`).

-}

import Json.Decode as D
import Json.Encode as E


{-| What is kept: the version the draft began from (0 for a new doc) and
every word of the editor.
-}
type alias Kept =
    { base : Int
    , title : String
    , body : String
    , questions : String
    , why : String
    , tags : List String

    -- When it was last written (ms; 0: not known).
    , at : Int
    }


{-| The device's key for a doc's draft (`""`: the new doc's). Nobody
known: nothing is kept.
-}
key : { a | slug : String, readerId : String } -> String -> Maybe String
key config doc =
    if config.slug == "" || config.readerId == "" then
        Nothing

    else
        Just
            (prefix config
                ++ (if doc == "" then
                        "n"

                    else
                        "d-" ++ doc
                   )
            )


prefix : { a | slug : String, readerId : String } -> String
prefix config =
    "av-docdraft-" ++ config.slug ++ "-" ++ config.readerId ++ "-"


{-| The doc a key of this person's in this workspace is for (`""`: the
new doc's).
-}
docOf : { a | slug : String, readerId : String } -> String -> Maybe String
docOf config k =
    if config.slug /= "" && config.readerId /= "" && String.startsWith (prefix config) k then
        case String.dropLeft (String.length (prefix config)) k of
            "n" ->
                Just ""

            rest ->
                if String.startsWith "d-" rest && String.length rest > 2 then
                    Just (String.dropLeft 2 rest)

                else
                    Nothing

    else
        Nothing


{-| What the device is told after the person's input: the draft, or
nothing (which forgets the key) when the editor holds no more than what
is saved (`changed`: something but the why was typed) and no why.
-}
value : { changed : Bool } -> Kept -> String
value { changed } kept =
    if changed || String.trim kept.why /= "" then
        encode kept

    else
        ""


{-| Whether an editor takes the draft the device answered with: only one
its person has typed nothing in.
-}
takes : { changed : Bool, why : String } -> Bool
takes { changed, why } =
    not changed && why == ""


{-| The same words (whatever their base and their time).
-}
same : Kept -> Kept -> Bool
same a b =
    a.title == b.title && a.body == b.body && a.questions == b.questions && a.why == b.why && a.tags == b.tags


{-| A save answered: what is left to keep. Nothing when the editor holds
exactly what was sent. Words typed while the save was on its way are not
in the saved version: they stay, as a draft begun from that version (the
why that was sent has said its piece; one typed since is kept).
-}
after : { sent : Kept, now : Kept, version : Int } -> Maybe Kept
after a =
    if same a.sent a.now then
        Nothing

    else
        Just
            { base = a.version
            , title = a.now.title
            , body = a.now.body
            , questions = a.now.questions
            , tags = a.now.tags
            , why =
                if a.now.why == a.sent.why then
                    ""

                else
                    a.now.why
            , at = a.now.at
            }


{-| The device answered with a draft after its person had already typed
in the editor (the editor was on the page a frame before the answer):
nothing of either is lost. A field not typed in (`blank`: what the editor
opened with) is the draft's; one typed onto the end of what it opened
with is the draft's and then what was typed; anything else is the
draft's and then the field as typed, apart.
-}
joined : { blank : Kept, typed : Kept, kept : Kept } -> Kept
joined j =
    let
        field between get =
            if get j.typed == get j.blank then
                get j.kept

            else if String.startsWith (get j.blank) (get j.typed) then
                get j.kept ++ String.dropLeft (String.length (get j.blank)) (get j.typed)

            else if get j.kept == "" then
                get j.typed

            else
                get j.kept ++ between ++ get j.typed
    in
    { base = j.kept.base
    , title = field " " .title
    , body = field "\n\n" .body
    , questions = field "\n" .questions
    , why = field " " .why
    , tags =
        if j.typed.tags == j.blank.tags then
            j.kept.tags

        else
            j.typed.tags
    , at = j.kept.at
    }


{-| Whether a draft is old enough for the line to say when it was kept:
more than a day.
-}
old : { now : Int, at : Int } -> Bool
old { now, at } =
    at > 0 && now - at > 24 * 60 * 60 * 1000


{-| What an editor does on hearing that the device's copy went away in
another tab (saved there, or discarded).
-}
type Gone
    = -- showing that draft and not typed in here: the saved doc, read again
      Reread
      -- typed in here: its words are this tab's, and are written back
    | WriteBack
      -- nothing of its person's in it
    | Leave


{-| A write back cannot go round between tabs: a tab is told only of a
draft going (`workspace.js`), and what is written back is never nothing
(`value` of a draft typed in is its words).
-}
gone : { restored : Bool, touched : Bool, worded : Bool } -> Gone
gone g =
    if g.restored && not g.touched then
        Reread

    else if g.touched && g.worded then
        WriteBack

    else
        Leave


{-| The saved doc moved on since the draft began: from which version to
which. Nothing for a new doc's, and for one still at its base.
-}
moved : { base : Int, saved : Maybe Int } -> Maybe ( Int, Int )
moved { base, saved } =
    case saved of
        Just now ->
            if base > 0 && now /= base then
                Just ( base, now )

            else
                Nothing

        Nothing ->
            Nothing


encode : Kept -> String
encode k =
    E.encode 0
        (E.object
            [ ( "base", E.int k.base )
            , ( "title", E.string k.title )
            , ( "body", E.string k.body )
            , ( "questions", E.string k.questions )
            , ( "why", E.string k.why )
            , ( "tags", E.list E.string k.tags )
            , ( "at", E.int k.at )
            ]
        )


decode : String -> Maybe Kept
decode text =
    D.decodeString
        (D.map7 Kept
            (D.field "base" D.int)
            (D.field "title" D.string)
            (D.field "body" D.string)
            (D.field "questions" D.string)
            (D.field "why" D.string)
            (D.field "tags" (D.list D.string))
            (D.oneOf [ D.field "at" D.int, D.succeed 0 ])
        )
        text
        |> Result.toMaybe
