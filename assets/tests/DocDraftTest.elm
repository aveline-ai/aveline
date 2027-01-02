module DocDraftTest exposing (suite)

{-| A doc being written is kept on the device (docs/client.md, "A doc's
draft"): the rules (`Workspace.DocDraft`), and the editor taking a draft
back (`Workspace.DocsPane`).
-}

import Dict
import Expect
import Fuzz
import Html
import Html.Attributes
import Test exposing (Test, describe, fuzz, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, id, text)
import Workspace.Config as Config exposing (Config)
import Workspace.DocDraft as DocDraft
import Workspace.DocsPane as Docs exposing (Msg(..))
import Workspace.Http as Api
import Workspace.Route exposing (DocsAt(..))


suite : Test
suite =
    describe "A doc's draft" [ rules, editor ]


config : Config
config =
    let
        c =
            Config.defaults
    in
    { c | slug = "fern", readerId = "7" }


kept : DocDraft.Kept
kept =
    { base = 3, title = "Deploys", body = "How we ship.\n\n\"Quoted\" and a \\ slash", questions = "How do we ship?\nWho ships?", why = "Clearer", tags = [ "runbook", "area:api" ], at = 1794999000000 }


rules : Test
rules =
    describe "the rules"
        [ test "a key for each workspace, person and doc, and one for the new doc; nobody known, none" <|
            \_ ->
                [ DocDraft.key config "", DocDraft.key config "deploys", DocDraft.key { config | readerId = "8" } "deploys", DocDraft.key { config | slug = "moss" } "deploys", DocDraft.key { config | readerId = "" } "deploys" ]
                    |> Expect.equal [ Just "av-docdraft-fern-7-n", Just "av-docdraft-fern-7-d-deploys", Just "av-docdraft-fern-8-d-deploys", Just "av-docdraft-moss-7-d-deploys", Nothing ]
        , test "a key is read back to its doc, and only this person's in this workspace" <|
            \_ ->
                [ DocDraft.docOf config "av-docdraft-fern-7-n", DocDraft.docOf config "av-docdraft-fern-7-d-deploys", DocDraft.docOf config "av-docdraft-fern-7-d-n", DocDraft.docOf config "av-docdraft-fern-8-d-deploys", DocDraft.docOf config "av-draft-fern-7-3", DocDraft.docOf config "av-docdraft-fern-7-d-" ]
                    |> Expect.equal [ Just "", Just "deploys", Just "n", Nothing, Nothing, Nothing ]
        , fuzz (Fuzz.map2 Tuple.pair Fuzz.string Fuzz.string) "every word comes back as it was written" <|
            \( a, b ) ->
                let
                    k =
                        { kept | title = a, body = b, questions = b ++ "\n" ++ a, why = a }
                in
                DocDraft.decode (DocDraft.encode k) |> Expect.equal (Just k)
        , test "what is not a draft is none" <|
            \_ -> List.map DocDraft.decode [ "", "{}", "[1]", "words" ] |> Expect.equal [ Nothing, Nothing, Nothing, Nothing ]
        , test "the device is told the draft while there is something typed, a why alone too; else it forgets" <|
            \_ ->
                [ DocDraft.value { changed = True } kept == DocDraft.encode kept
                , DocDraft.value { changed = False } kept == DocDraft.encode kept
                , DocDraft.value { changed = False } { kept | why = "  " } == ""
                , DocDraft.value { changed = True } { kept | why = "" } /= ""
                ]
                    |> Expect.equal [ True, True, True, True ]
        , test "only an editor nothing was typed in takes a draft back" <|
            \_ ->
                [ DocDraft.takes { changed = False, why = "" }, DocDraft.takes { changed = True, why = "" }, DocDraft.takes { changed = False, why = "x" } ]
                    |> Expect.equal [ True, False, False ]
        , test "a save answered: the same words leave nothing; words typed meanwhile stay, begun from the new version, the why sent gone and one typed since kept" <|
            \_ ->
                [ DocDraft.after { sent = kept, now = { kept | base = 9, at = 5 }, version = 4 }
                , DocDraft.after { sent = kept, now = { kept | body = kept.body ++ " More." }, version = 4 }
                , DocDraft.after { sent = kept, now = { kept | why = "Another reason" }, version = 4 }
                , DocDraft.after { sent = kept, now = { kept | tags = [] }, version = 4 }
                ]
                    |> Expect.equal
                        [ Nothing
                        , Just { kept | base = 4, body = kept.body ++ " More.", why = "" }
                        , Just { kept | base = 4, why = "Another reason" }
                        , Just { kept | base = 4, tags = [], why = "" }
                        ]
        , test "a draft answered after a key was typed: both are kept, the draft first" <|
            \_ ->
                let
                    empty =
                        { base = 0, title = "", body = "", questions = "", why = "", tags = [], at = 0 }

                    was =
                        { empty | base = 3, title = "Saved", body = "Saved words." }
                in
                [ DocDraft.joined { blank = empty, typed = { empty | body = "x" }, kept = kept }
                , DocDraft.joined { blank = was, typed = { was | body = "Saved words.x" }, kept = kept }
                , DocDraft.joined { blank = was, typed = { was | title = "Other" }, kept = kept }
                , DocDraft.joined { blank = empty, typed = { empty | title = "T", tags = [ "a" ] }, kept = { kept | title = "" } }
                ]
                    |> Expect.equal
                        [ { kept | body = kept.body ++ "x" }
                        , { kept | body = kept.body ++ "x" }
                        , { kept | title = "Deploys Other" }
                        , { kept | title = "T", tags = [ "a" ] }
                        ]
        , fuzz (Fuzz.map2 Tuple.pair Fuzz.string Fuzz.string) "joined, no word of the draft or of what was typed is lost" <|
            \( a, b ) ->
                let
                    empty =
                        { base = 0, title = "", body = "", questions = "", why = "", tags = [], at = 0 }

                    j =
                        DocDraft.joined { blank = empty, typed = { empty | body = a }, kept = { kept | body = b } }
                in
                Expect.equal True (String.contains a j.body && String.contains b j.body)
        , test "a draft says when it was kept only when older than a day" <|
            \_ ->
                [ DocDraft.old { now = 1794000000000 + 23 * 3600000, at = 1794000000000 }, DocDraft.old { now = 1794000000000 + 25 * 3600000, at = 1794000000000 }, DocDraft.old { now = 1794000000000, at = 0 } ]
                    |> Expect.equal [ False, True, False ]
        , test "the device's copy gone in another tab: an editor showing it untouched reads the saved doc again; one typed in writes its words back; else nothing" <|
            \_ ->
                [ DocDraft.gone { restored = True, touched = False, worded = True }
                , DocDraft.gone { restored = True, touched = True, worded = True }
                , DocDraft.gone { restored = False, touched = True, worded = True }
                , DocDraft.gone { restored = False, touched = False, worded = False }
                , DocDraft.gone { restored = False, touched = True, worded = False }
                ]
                    |> Expect.equal [ DocDraft.Reread, DocDraft.WriteBack, DocDraft.WriteBack, DocDraft.Leave, DocDraft.Leave ]
        , fuzz (Fuzz.map2 Tuple.pair Fuzz.bool Fuzz.string) "a write back is never a removal, the one thing another tab hears: it cannot go round" <|
            \( changed, why ) ->
                let
                    worded =
                        changed || String.trim why /= ""
                in
                if DocDraft.gone { restored = True, touched = True, worded = worded } == DocDraft.WriteBack then
                    DocDraft.value { changed = changed } { kept | why = why } |> Expect.notEqual ""

                else
                    Expect.pass
        , test "the doc moved on since the draft began: said with both versions; a new doc's, or one at its base, not" <|
            \_ ->
                [ DocDraft.moved { base = 3, saved = Just 5 }, DocDraft.moved { base = 3, saved = Just 3 }, DocDraft.moved { base = 0, saved = Just 1 }, DocDraft.moved { base = 3, saved = Nothing } ]
                    |> Expect.equal [ Just ( 3, 5 ), Nothing, Nothing, Nothing ]
        ]


context : Docs.Context
context =
    { config = config, now = 1795000000000, focus = \_ -> Cmd.none, guard = \_ -> Cmd.none, stash = \_ -> Cmd.none, unstash = \_ -> Cmd.none, keep = Cmd.none, seen = True, faces = \p -> { id = p.id, name = p.name, src = Nothing, online = False } }


step : Msg -> Docs.Model -> Docs.Model
step msg model =
    let
        ( next, _, _ ) =
            Docs.update context msg model
    in
    next


doc : Int -> Docs.Doc
doc version =
    { slug = "deploys", title = "Deploys, saved", body = "Saved words.", tags = [ "runbook" ], version = version, latest = version, orientation = False, deleted = False, why = "", by = { kind = "user", id = Nothing, name = "Ann", role = Nothing, for = Nothing }, atMs = 0, questions = [ "Saved?" ], mentions = [], links = [], pinned = Nothing }


words : String -> Docs.Model -> Maybe ( String, String, ( String, String ) )
words key model =
    Dict.get key model.drafts |> Maybe.map (\d -> ( d.title, d.body, ( d.questions, d.why ) ))


line : Docs.Model -> Query.Single Msg
line model =
    Html.div [] (Docs.detailView context model) |> Query.fromHtml


editor : Test
editor =
    let
        editing =
            Docs.init context (DocEdit "deploys") |> Tuple.first

        got version =
            step (GotDoc ( "deploys", Nothing ) (Ok (doc version)))

        back k =
            step (Kept "deploys" (Just (DocDraft.encode k)))

        theirs =
            Just ( kept.title, kept.body, ( kept.questions, kept.why ) )

        saved =
            Just ( "Deploys, saved", "Saved words.", ( "Saved?", "" ) )
    in
    describe "the editor"
        [ test "a draft the device kept is what the editor opens with: title, text, answers, why, and the version it began from" <|
            \_ ->
                editing
                    |> got 3
                    |> back kept
                    |> Expect.all
                        [ words "deploys" >> Expect.equal theirs
                        , .drafts >> Dict.get "deploys" >> Maybe.map (\d -> ( d.base, d.tags, d.restored )) >> Expect.equal (Just ( 3, kept.tags, True ))
                        , line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "Your draft, kept on this device.", text "Discard draft" ]
                        ]
        , test "answered before the doc is read, it waits for the editor" <|
            \_ -> editing |> back kept |> got 3 |> words "deploys" |> Expect.equal theirs
        , test "nothing kept: the saved doc, and no line" <|
            \_ ->
                editing
                    |> got 3
                    |> step (Kept "deploys" Nothing)
                    |> Expect.all [ words "deploys" >> Expect.equal saved, line >> Query.hasNot [ id "av-doc-draft-kept" ] ]
        , test "an editor typed in before the device answered keeps both: the draft, then what was typed" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Saved words. And a key.")
                    |> back kept
                    |> words "deploys"
                    |> Expect.equal (Just ( kept.title, kept.body ++ " And a key.", ( kept.questions, kept.why ) ))
        , test "Close keeps the draft, and says so: the editor opened again has it, with its line" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Typed here.")
                    |> Expect.all
                        [ line >> Query.find [ id "av-doc-discard" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Close. Your draft is kept") ]
                        , step Discard >> words "deploys" >> Expect.equal (Just ( "Deploys, saved", "Typed here.", ( "Saved?", "" ) ))
                        , step Discard >> line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "Your draft, kept on this device.", text "Discard draft" ]
                        ]
        , test "Close with nothing typed keeps nothing" <|
            \_ ->
                editing
                    |> got 3
                    |> Expect.all
                        [ line >> Query.find [ id "av-doc-discard" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Close") ]
                        , step Discard >> words "deploys" >> Expect.equal Nothing
                        ]
        , test "Discard draft offers Undo, which puts every word back; a key typed after it ends the offer" <|
            \_ ->
                editing
                    |> got 3
                    |> back kept
                    |> step DiscardDraft
                    |> Expect.all
                        [ line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "Draft discarded.", text "Undo" ]
                        , step UndoDiscard >> words "deploys" >> Expect.equal theirs
                        , step UndoDiscard >> line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "Discard draft" ]
                        , step (DraftBody "New words.") >> line >> Query.hasNot [ id "av-doc-draft-kept" ]
                        , step (DraftBody "New words.") >> step UndoDiscard >> words "deploys" >> Expect.equal (Just ( "Deploys, saved", "New words.", ( "Saved?", "" ) ))
                        ]
        , test "Discard draft is not offered while the saved doc is not at hand, and does nothing: no words are lost" <|
            \_ ->
                editing
                    |> got 3
                    |> back kept
                    |> Docs.show context (DocEdit "deploys")
                    |> Tuple.first
                    |> Expect.all
                        [ line >> Query.find [ id "av-doc-draft-kept" ] >> Query.hasNot [ text "Discard draft" ]
                        , step DiscardDraft >> words "deploys" >> Expect.equal theirs
                        , got 3 >> line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "Discard draft" ]
                        ]
        , test "the doc moves on while the editor is open and typed in: the line says so, with the latest version, and Keep my words" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Typed here.")
                    |> got 4
                    |> Expect.all
                        [ words "deploys" >> Expect.equal (Just ( "Deploys, saved", "Typed here.", ( "Saved?", "" ) ))
                        , line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "It began from v3 and the doc is now at v4", text "Keep my words on v4" ]
                        , got 5 >> line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "It began from v3 and the doc is now at v5", text "Keep my words on v5" ]
                        , got 5 >> step KeepOnLatest >> .drafts >> Dict.get "deploys" >> Maybe.map .base >> Expect.equal (Just 5)
                        , line >> Query.hasNot [ id "av-doc-newer" ]
                        ]
        , test "told of a newer version and then reading it: the notice has nothing more to say, after Keep my words too" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Typed here.")
                    |> Docs.docChanged { slug = "deploys", version = 4 }
                    |> Expect.all
                        [ line >> Query.has [ id "av-doc-newer" ]
                        , got 4 >> line >> Query.hasNot [ id "av-doc-newer" ]
                        , got 4 >> step KeepOnLatest >> line >> Query.hasNot [ id "av-doc-newer" ]
                        ]
        , test "an editor nothing was typed in follows the doc read again" <|
            \_ ->
                editing |> got 3 |> got 4 |> .drafts |> Dict.get "deploys" |> Maybe.map (\d -> ( d.base, d.changed )) |> Expect.equal (Just ( 4, False ))
        , test "a save refused because the doc moved on, or was deleted, leaves the saying to the line" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Typed here.")
                    |> step (DraftWhy "Because")
                    |> step Save
                    |> Expect.all
                        [ step (Saved "deploys" (Err (Api.ApiError { code = "changed", message = "This doc changed since version 3" }))) >> .drafts >> Dict.get "deploys" >> Maybe.map (\d -> ( d.error, d.busy )) >> Expect.equal (Just ( Nothing, False ))
                        , step (Saved "deploys" (Err (Api.ApiError { code = "deleted", message = "That doc is deleted" }))) >> step (GotDoc ( "deploys", Nothing ) (Ok (doc 4 |> (\d -> { d | deleted = True })))) >> line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "This doc was deleted. Your draft is kept: copy what you need." ]
                        , step (Saved "deploys" (Err Api.NetworkError)) >> .drafts >> Dict.get "deploys" >> Maybe.andThen .error >> Expect.equal (Just "Lost the connection. Try again.")
                        ]
        , test "Save sends nothing while the doc has moved on, and a refused save is marked until the doc is read again" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Typed here.")
                    |> step (DraftWhy "Because")
                    |> Expect.all
                        [ got 4 >> step Save >> .drafts >> Dict.get "deploys" >> Maybe.map (\d -> ( d.busy, d.sent )) >> Expect.equal (Just ( False, Nothing ))
                        , got 4 >> step KeepOnLatest >> step Save >> .drafts >> Dict.get "deploys" >> Maybe.map .busy >> Expect.equal (Just True)
                        , step Save >> step (Saved "deploys" (Err (Api.ApiError { code = "changed", message = "" }))) >> .drafts >> Dict.get "deploys" >> Maybe.map .refused >> Expect.equal (Just True)
                        , step Save >> step (Saved "deploys" (Err (Api.ApiError { code = "changed", message = "" }))) >> got 4 >> .drafts >> Dict.get "deploys" >> Maybe.map .refused >> Expect.equal (Just False)
                        ]
        , test "an untouched editor on Preview stays on Preview when it follows the doc read again" <|
            \_ ->
                editing |> got 3 |> step (DraftPreview True) |> got 4 |> .drafts |> Dict.get "deploys" |> Maybe.map (\d -> ( d.base, d.preview )) |> Expect.equal (Just ( 4, True ))
        , test "words the device did not keep: Close says so, and the doc's page says Edit, not Edit draft" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Typed here.")
                    |> step (Wrote "deploys" False)
                    |> Expect.all
                        [ line >> Query.find [ id "av-doc-discard" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Close. Your draft is not saved on this device") ]
                        , step Discard >> Docs.show context (DocPage "deploys") >> Tuple.first >> got 3 >> line >> Query.find [ id "av-doc-edit" ] >> Query.hasNot [ text "Edit draft" ]
                        ]
        , test "only words the device did not keep are guarded, and the line says so" <|
            \_ ->
                editing
                    |> got 3
                    |> Expect.all
                        [ back kept >> Docs.unsaved >> Expect.equal False
                        , step (DraftBody "Typed here.") >> Docs.unsaved >> Expect.equal False
                        , step (DraftBody "Typed here.") >> step Discard >> Docs.unsaved >> Expect.equal False
                        , step (DraftBody "Typed here.") >> step (Wrote "deploys" False) >> Docs.unsaved >> Expect.equal True
                        , step (DraftBody "Typed here.") >> step (Wrote "deploys" False) >> line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "Your draft is not saved on this device: storage is full or blocked." ]
                        , step (DraftBody "Typed here.") >> step (Wrote "deploys" False) >> step (Wrote "deploys" True) >> Docs.unsaved >> Expect.equal False
                        , step (Wrote "deploys" False) >> Docs.unsaved >> Expect.equal False
                        ]
        , test "a doc's page says Edit draft when a draft of it is kept, on the device or in this visit" <|
            \_ ->
                let
                    reading =
                        Docs.init context (DocPage "deploys") |> Tuple.first |> got 3

                    edit =
                        line >> Query.find [ id "av-doc-edit" ]
                in
                Expect.all
                    [ \_ -> reading |> edit |> Query.has [ text "Edit" ]
                    , \_ -> reading |> edit |> Query.hasNot [ text "Edit draft" ]
                    , \_ -> reading |> back kept |> edit |> Query.has [ text "Edit draft" ]
                    , \_ -> reading |> back kept |> step (KeptGone "deploys") |> edit |> Query.hasNot [ text "Edit draft" ]
                    , \_ -> editing |> got 3 |> step (DraftBody "Typed here.") |> step Discard |> Docs.show context (DocPage "deploys") |> Tuple.first |> got 3 |> edit |> Query.has [ text "Edit draft" ]
                    ]
                    ()
        , test "words typed while a save is on its way stay in the editor, a draft begun from the version saved" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Sent words.")
                    |> step (DraftWhy "Because")
                    |> step Save
                    |> step (DraftBody "Sent words. And more.")
                    |> step (Saved "deploys" (Ok (doc 4)))
                    |> Expect.all
                        [ words "deploys" >> Expect.equal (Just ( "Deploys, saved", "Sent words. And more.", ( "Saved?", "" ) ))
                        , .drafts >> Dict.get "deploys" >> Maybe.map (\d -> ( d.base, d.busy, d.restored )) >> Expect.equal (Just ( 4, False, True ))
                        ]
        , test "a save answered with the editor as it was sent clears the draft" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Sent words.")
                    |> step (DraftWhy "Because")
                    |> step Save
                    |> step (Saved "deploys" (Ok (doc 4)))
                    |> words "deploys"
                    |> Expect.equal Nothing
        , test "a new doc saved with words typed meanwhile: they are the saved doc's draft from then on" <|
            \_ ->
                Docs.init context DocNew
                    |> Tuple.first
                    |> step (DraftTitle "T")
                    |> step (DraftWhy "First")
                    |> step Save
                    |> step (DraftBody "Late.")
                    |> step (Saved "" (Ok (doc 1)))
                    |> Expect.all [ words "" >> Expect.equal Nothing, words "deploys" >> Expect.equal (Just ( "T", "Late.", ( "", "" ) )) ]
        , test "the doc moved on since the draft began: said, and the draft keeps its old base so a save would be refused" <|
            \_ ->
                editing
                    |> got 5
                    |> back kept
                    |> Expect.all
                        [ .drafts >> Dict.get "deploys" >> Maybe.map .base >> Expect.equal (Just 3)
                        , line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "It began from v3 and the doc is now at v5", text "Read v5", text "Keep my words on v5", text "saving will then replace v5 with your draft" ]
                        , step KeepOnLatest >> .drafts >> Dict.get "deploys" >> Maybe.map (\d -> ( d.base, d.body )) >> Expect.equal (Just ( 5, kept.body ))
                        , step KeepOnLatest >> line >> Query.find [ id "av-doc-draft-kept" ] >> Query.hasNot [ text "Keep my words" ]
                        ]
        , test "a doc deleted since reads as deleted, the draft still there" <|
            \_ ->
                editing
                    |> step (GotDoc ( "deploys", Nothing ) (Ok (doc 5 |> (\d -> { d | deleted = True }))))
                    |> back kept
                    |> Expect.all
                        [ words "deploys" >> Expect.equal theirs
                        , line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "This doc was deleted. Your draft is kept: copy what you need." ]
                        ]
        , test "a draft older than a day says when it was kept" <|
            \_ ->
                editing
                    |> got 3
                    |> back { kept | at = 1795000000000 - 22 * 24 * 3600000 }
                    |> line
                    |> Query.find [ id "av-doc-draft-kept" ]
                    |> Query.has [ text "Your draft, kept on this device 3 wk ago." ]
        , test "the device's copy gone in another tab: an editor showing it untouched reads the saved doc again; one typed in is left" <|
            \_ ->
                editing
                    |> got 3
                    |> back kept
                    |> Expect.all
                        [ step (KeptGone "deploys") >> words "deploys" >> Expect.equal Nothing
                        , step (DraftBody "Mine now.") >> step (KeptGone "deploys") >> words "deploys" >> Expect.equal (Just ( kept.title, "Mine now.", ( kept.questions, kept.why ) ))
                        ]
        , test "Discard draft shows the saved version again, its line gone" <|
            \_ ->
                editing
                    |> got 5
                    |> back kept
                    |> step DiscardDraft
                    |> Expect.all
                        [ words "deploys" >> Expect.equal saved
                        , .drafts >> Dict.get "deploys" >> Maybe.map (\d -> ( d.base, d.changed, d.restored )) >> Expect.equal (Just ( 5, False, False ))
                        , line >> Query.find [ id "av-doc-draft-kept" ] >> Query.hasNot [ text "Discard draft" ]
                        ]
        , test "a new doc's draft is its own: another doc's is not taken into it" <|
            \_ ->
                Docs.init context DocNew
                    |> Tuple.first
                    |> back kept
                    |> step (Kept "" (Just (DocDraft.encode { kept | base = 0, title = "New one" })))
                    |> Expect.all
                        [ words "" >> Maybe.map (\( t, _, _ ) -> t) >> Expect.equal (Just "New one")
                        , step DiscardDraft >> words "" >> Expect.equal (Just ( "", "", ( "", "" ) ))
                        ]
        ]
