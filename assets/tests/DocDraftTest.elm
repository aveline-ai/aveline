module DocDraftTest exposing (suite)

{-| A doc being written is kept on the device (docs/client.md, "A doc's
draft"): the rules (`Workspace.DocDraft`), and the editor taking a draft
back (`Workspace.DocsPane`).
-}

import Dict
import Expect
import Fuzz
import Html
import Test exposing (Test, describe, fuzz, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (id, text)
import Workspace.Config as Config exposing (Config)
import Workspace.DocDraft as DocDraft
import Workspace.DocsPane as Docs exposing (Msg(..))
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
    { base = 3, title = "Deploys", body = "How we ship.\n\n\"Quoted\" and a \\ slash", questions = "How do we ship?\nWho ships?", why = "Clearer", tags = [ "runbook", "area:api" ] }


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
        , test "an editor already typed in keeps what was typed" <|
            \_ ->
                editing
                    |> got 3
                    |> step (DraftBody "Typed here.")
                    |> back kept
                    |> words "deploys"
                    |> Expect.equal (Just ( "Deploys, saved", "Typed here.", ( "Saved?", "" ) ))
        , test "the doc moved on since the draft began: said, and the draft keeps its old base so the save is refused as ever" <|
            \_ ->
                editing
                    |> got 5
                    |> back kept
                    |> Expect.all
                        [ .drafts >> Dict.get "deploys" >> Maybe.map .base >> Expect.equal (Just 3)
                        , line >> Query.find [ id "av-doc-draft-kept" ] >> Query.has [ text "It began from v3 and the doc is now at v5" ]
                        ]
        , test "Discard draft shows the saved version again, with no line" <|
            \_ ->
                editing
                    |> got 5
                    |> back kept
                    |> step DiscardDraft
                    |> Expect.all
                        [ words "deploys" >> Expect.equal saved
                        , .drafts >> Dict.get "deploys" >> Maybe.map (\d -> ( d.base, d.changed, d.restored )) >> Expect.equal (Just ( 5, False, False ))
                        , line >> Query.hasNot [ id "av-doc-draft-kept" ]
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
