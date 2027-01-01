module Workspace.DocDraft exposing (Kept, decode, docOf, encode, key, moved, takes, value)

{-| A doc being written, kept on the device (docs/client.md, "A doc's
draft"): the rules, pure. The words of an editor (a new doc's, or one
doc's) are written to the device as their person types them, under a key
of the workspace, the person and the doc, and read back when the editor
is opened again: after leaving it, after a reload. Forgotten when the doc
is saved, when the draft is discarded, and at log-out (`app.js`).

As the composer's (`Workspace.Composer`): a tab writes only on its own
person's input, never on hearing anything, and the page never hears
another tab's write at all; two tabs editing one doc keep the last
words typed, and the save's own conflict path decides between them.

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
            ]
        )


decode : String -> Maybe Kept
decode text =
    D.decodeString
        (D.map6 Kept
            (D.field "base" D.int)
            (D.field "title" D.string)
            (D.field "body" D.string)
            (D.field "questions" D.string)
            (D.field "why" D.string)
            (D.field "tags" (D.list D.string))
        )
        text
        |> Result.toMaybe
