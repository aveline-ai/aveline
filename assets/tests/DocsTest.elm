module DocsTest exposing (suite)

{-| Docs (docs/client.md, "Docs"): the addresses and the old knowledge
base's; the list with the orientation pinned first; a doc with its why
under the title; an old version, read only, with Restore; the editor's
why before Save; the preview drawn as text; the orientation's
protections; a newer version said, nothing moved; the tags by scope.
-}

import Expect
import Html.Attributes
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Time
import Workspace.Config as Config exposing (Config)
import Workspace.DocsPane as Docs
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route exposing (DocsAt(..))


suite : Test
suite =
    describe "Docs"
        [ addresses
        , list
        , page
        , editor
        , tags
        ]


config : Config
config =
    let
        d =
            Config.defaults
    in
    { d | csrf = "tok" }


step : Page.Msg -> Page.Model -> Page.Model
step msg model =
    let
        ( next, _, _ ) =
            Page.update msg model
    in
    next


stepOut : Page.Msg -> Page.Model -> Page.Out
stepOut msg model =
    let
        ( _, _, out ) =
            Page.update msg model
    in
    out


now : Int
now =
    1795000000000


start : DocsAt -> Page.Model
start at =
    Page.init config (Route.Docs at)
        |> Tuple.first
        |> step (Tick (Time.millisToPosix now))
        |> step (GotListing (Ok { role = "member", me = "u-bo", shortcuts = [], threads = [], more = Nothing, people = [], skills = 0 }))


html : Page.Model -> Query.Single Page.Msg
html model =
    Page.view model |> Query.fromHtml


by : Docs.By
by =
    { kind = "user", name = "Ann" }


orientation : Docs.Item
orientation =
    { slug = "orientation", title = "Orientation: how we work here", tags = [], version = 1, orientation = True, by = { kind = "library", name = "The library" }, atMs = now - 3600000, matchedQuestions = [], snippets = [] }


item : String -> String -> Docs.Item
item slug title =
    { slug = slug, title = title, tags = [ "area:ci" ], version = 3, orientation = False, by = by, atMs = now - 7200000, matchedQuestions = [], snippets = [] }


doc : Int -> Int -> Docs.Doc
doc v latest =
    { slug = "deploys"
    , title = "Deploys"
    , body = "# Steps\n\nRun the gate. <script>x</script>"
    , tags = [ "area:ci", "ops" ]
    , version = v
    , latest = latest
    , orientation = False
    , deleted = False
    , why = "Added the gate step, as asked in #12."
    , by = by
    , atMs = now - 60000
    , questions = []
    , mentions = []
    , links = []
    }


theTags : List Docs.Tag
theTags =
    [ { slug = "area:ci", description = "The build.", color = "blue", position = Nothing, count = 1 }
    , { slug = "area:db", description = "The database.", color = "green", position = Nothing, count = 0 }
    , { slug = "runbook", description = "How to do a thing.", color = "grey", position = Nothing, count = 0 }
    ]


withList : Page.Model -> Page.Model
withList model =
    model
        |> step (DocsMsg (Docs.GotTags (Ok theTags)))
        |> step (DocsMsg (Docs.GotList 0 False (Ok ( [ orientation, item "deploys" "Deploys" ], Nothing, [] ))))


onDoc : Docs.Doc -> DocsAt -> Page.Model
onDoc d at =
    start at
        |> withList
        |> step
            (DocsMsg
                (Docs.GotDoc
                    ( "deploys"
                    , case at of
                        DocVersion _ n ->
                            Just n

                        _ ->
                            Nothing
                    )
                    (Ok d)
                )
            )


addresses : Test
addresses =
    describe "the addresses"
        [ test "every docs address reads back as itself; reserved and odd slugs are no address" <|
            \_ ->
                let
                    round at =
                        Route.fromPath "/workspace" (Route.toPath "/workspace" (Route.Docs at)) |> Expect.equal (Just (Route.Docs at))
                in
                Expect.all
                    [ \_ -> round DocList
                    , \_ -> round DocTags
                    , \_ -> round DocNew
                    , \_ -> round (DocPage "deploys")
                    , \_ -> round (DocVersion "deploys" 4)
                    , \_ -> round (DocHistory "deploys")
                    , \_ -> round (DocEdit "deploys")
                    , \_ -> Route.toPath "/workspace" (Route.Docs (DocVersion "deploys" 4)) |> Expect.equal "/workspace/docs/deploys/v/4"
                    , \_ -> Route.fromPath "/workspace" "/workspace/docs/Deploys" |> Expect.equal Nothing
                    , \_ -> Route.fromPath "/workspace" "/workspace/docs/-x" |> Expect.equal Nothing
                    , \_ -> Route.fromPath "/workspace" "/workspace/docs/deploys/v/0" |> Expect.equal Nothing
                    , \_ -> Route.fromPath "/workspace" "/workspace/docs/deploys/v/x" |> Expect.equal Nothing
                    , \_ -> Route.fromPath "/workspace" "/workspace/docs/a/b" |> Expect.equal Nothing
                    ]
                    ()
        , test "an old knowledge base address shows the docs and is put right in place" <|
            \_ ->
                Expect.all
                    [ \_ -> Route.fromPath "/workspace" "/workspace/knowledge" |> Expect.equal (Just Route.OldKnowledge)
                    , \_ -> Route.fromPath "/workspace" "/workspace/knowledge/12" |> Expect.equal (Just Route.OldKnowledge)
                    , \_ -> Route.toPath "/workspace" Route.OldKnowledge |> Expect.equal "/workspace/docs"
                    , \_ ->
                        Page.init config Route.OldKnowledge
                            |> Tuple.first
                            |> html
                            |> Query.find [ id "av-tab-docs" ]
                            |> Query.has [ attribute (Html.Attributes.attribute "aria-selected" "true") ]
                    ]
                    ()
        ]


list : Test
list =
    describe "the list"
        [ test "the orientation first, saying agents read it first; a row a doc, a link to it" <|
            \_ ->
                let
                    h =
                        start DocList |> withList |> html
                in
                Expect.all
                    [ \_ -> h |> Query.findAll [ class "av-doc-row" ] |> Query.first |> Query.has [ id "av-doc-row-orientation", text "Agents read this first" ]
                    , \_ -> h |> Query.find [ id "av-doc-row-deploys" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/docs/deploys"), text "Deploys", text "area:ci", text "Ann, 2 h ago" ]
                    , \_ -> h |> Query.find [ id "av-doc-new" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/docs/new"), text "New doc" ]
                    , \_ -> h |> Query.find [ id "av-docs-docs" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-current" "page") ]
                    , \_ -> h |> Query.findAll [ class "av-doc-filter" ] |> Query.count (Expect.equal 3)
                    , \_ -> h |> Query.find [ id "av-docs-pick" ] |> Query.has [ text "Pick a doc to read it" ]
                    ]
                    ()
        , test "a search or a tag asks again; an answer to an older ask is dropped" <|
            \_ ->
                let
                    typed =
                        start DocList |> withList |> step (DocsMsg (Docs.Typed "gate"))
                in
                Expect.all
                    [ \_ ->
                        typed
                            |> step (DocsMsg (Docs.GotList 0 False (Ok ( [], Nothing, [] ))))
                            |> html
                            |> Query.findAll [ class "av-doc-row" ]
                            |> Query.count (Expect.equal 2)
                    , \_ ->
                        typed
                            |> step (DocsMsg (Docs.GotList 1 False (Ok ( [], Nothing, [] ))))
                            |> html
                            |> Query.find [ id "av-docs-none" ]
                            |> Query.has [ text "No doc matches." ]
                    , \_ ->
                        start DocList
                            |> withList
                            |> html
                            |> Query.findAll [ class "av-doc-filter" ]
                            |> Query.first
                            |> Event.simulate Event.click
                            |> Event.expect (DocsMsg (Docs.Filter "area:ci"))
                    ]
                    ()
        ]


page : Test
page =
    describe "a doc"
        [ test "the title, its tags, the version with History, and the latest version's why under it; the words drawn as text" <|
            \_ ->
                let
                    h =
                        onDoc (doc 3 3) (DocPage "deploys") |> html
                in
                Expect.all
                    [ \_ -> h |> Query.find [ id "av-doc-title" ] |> Query.has [ text "Deploys" ]
                    , \_ -> h |> Query.find [ id "av-doc-version" ] |> Query.has [ text "v3", text "History (3)" ]
                    , \_ -> h |> Query.find [ id "av-doc-history" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/docs/deploys/history") ]
                    , \_ -> h |> Query.find [ id "av-doc-why-line" ] |> Query.has [ text "Added the gate step, as asked in #12." ]
                    , \_ -> h |> Query.find [ id "av-doc-edit" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/docs/deploys/edit"), class "av-btn-primary" ]
                    , \_ -> h |> Query.find [ id "av-doc-body" ] |> Query.findAll [ tag "script" ] |> Query.count (Expect.equal 0)
                    , \_ -> h |> Query.find [ id "av-doc-body" ] |> Query.has [ text "Run the gate. <script>x</script>" ]
                    , \_ -> h |> Query.find [ id "av-doc-delete" ] |> Query.has [ text "Delete this doc" ]
                    , \_ -> h |> Query.findAll [ class "is-gone" ] |> Query.count (Expect.equal 1)
                    ]
                    ()
        , test "an old version reads only: it says which, why, Restore, and the way back; no Edit, no Delete" <|
            \_ ->
                let
                    h =
                        onDoc (doc 2 3) (DocVersion "deploys" 2) |> html
                in
                Expect.all
                    [ \_ -> h |> Query.find [ id "av-doc-old" ] |> Query.has [ text "You are reading v2 of 3", text "Added the gate step, as asked in #12." ]
                    , \_ -> h |> Query.find [ id "av-doc-restore" ] |> Query.has [ text "Restore v2", class "av-btn-primary" ]
                    , \_ -> h |> Query.find [ id "av-doc-latest" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/docs/deploys") ]
                    , \_ -> h |> Query.findAll [ id "av-doc-edit" ] |> Query.count (Expect.equal 0)
                    , \_ -> h |> Query.findAll [ id "av-doc-delete" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "the orientation says it cannot be deleted, and wears Agents read this first" <|
            \_ ->
                let
                    h =
                        onDoc { doc_ | orientation = True } (DocPage "deploys") |> html

                    doc_ =
                        doc 1 1
                in
                Expect.all
                    [ \_ -> h |> Query.findAll [ id "av-doc-delete" ] |> Query.count (Expect.equal 0)
                    , \_ -> h |> Query.find [ id "av-doc-kept" ] |> Query.has [ text "The orientation cannot be deleted: every app has one, and the agents read it first." ]
                    , \_ -> h |> Query.find [ class "av-doc-tags" ] |> Query.has [ text "Agents read this first" ]
                    ]
                    ()
        , test "a save elsewhere says a newer version exists; nothing else moves" <|
            \_ ->
                let
                    event v slug =
                        Incoming (E.object [ ( "type", E.string "activity" ), ( "payload", E.object [ ( "kind", E.string "doc" ), ( "slug", E.string slug ), ( "version", E.int v ), ( "deleted", E.bool False ) ] ) ])

                    opened =
                        onDoc (doc 3 3) (DocPage "deploys")
                in
                Expect.all
                    [ \_ -> opened |> step (event 4 "deploys") |> html |> Query.find [ id "av-doc-newer" ] |> Query.has [ text "A newer version exists (v4). " ]
                    , \_ -> opened |> step (event 4 "deploys") |> html |> Query.find [ id "av-doc-body" ] |> Query.has [ text "Run the gate. <script>x</script>" ]
                    , \_ -> opened |> step (event 3 "deploys") |> html |> Query.findAll [ id "av-doc-newer" ] |> Query.count (Expect.equal 0)
                    , \_ -> opened |> step (event 9 "other") |> html |> Query.findAll [ id "av-doc-newer" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "the history: each version's why its main line, the newest marked now, the others open" <|
            \_ ->
                let
                    h =
                        start (DocHistory "deploys")
                            |> withList
                            |> step
                                (DocsMsg
                                    (Docs.GotHistory "deploys"
                                        (Ok
                                            { slug = "deploys"
                                            , title = "Deploys"
                                            , latest = 2
                                            , versions =
                                                [ { version = 2, deleted = False, why = "The flag.", by = { kind = "builder", name = "Bo's agent" }, atMs = now - 60000 }
                                                , { version = 1, deleted = False, why = "A start.", by = by, atMs = now - 120000 }
                                                ]
                                            , more = Nothing
                                            }
                                        )
                                    )
                                )
                            |> html
                in
                Expect.all
                    [ \_ -> h |> Query.findAll [ class "av-doc-ver-why" ] |> Query.count (Expect.equal 2)
                    , \_ -> h |> Query.find [ id "av-doc-ver-2" ] |> Query.has [ text "The flag.", text "now", text "Bo's agent, 1 min ago" ]
                    , \_ -> h |> Query.find [ id "av-doc-ver-2" ] |> Query.findAll [ class "av-doc-ver-open" ] |> Query.count (Expect.equal 0)
                    , \_ -> h |> Query.find [ id "av-doc-ver-1" ] |> Query.find [ class "av-doc-ver-open" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/docs/deploys/v/1") ]
                    ]
                    ()
        ]


editor : Test
editor =
    describe "the editor"
        [ test "a draft from the latest version; Save says the version it makes; the preview is the same renderer, as text" <|
            \_ ->
                let
                    m =
                        onDoc (doc 3 3) (DocEdit "deploys")
                in
                Expect.all
                    [ \_ -> m |> html |> Query.find [ id "av-doc-save" ] |> Query.has [ text "Save v4" ]
                    , \_ -> m |> html |> Query.find [ id "av-doc-title-input" ] |> Query.has [ attribute (Html.Attributes.value "Deploys") ]
                    , \_ -> m |> html |> Query.find [ id "av-doc-preview" ] |> Query.findAll [ tag "script" ] |> Query.count (Expect.equal 0)
                    , \_ -> m |> html |> Query.find [ id "av-doc-preview" ] |> Query.has [ text "Steps" ]
                    , \_ -> m |> html |> Query.find [ id "av-doc-head-sub" ] |> Query.has [ text "Deploys · from v3" ]
                    ]
                    ()
        , test "no why, no save: the sentence says why one is needed; the draft stays" <|
            \_ ->
                let
                    m =
                        onDoc (doc 3 3) (DocEdit "deploys") |> step (DocsMsg (Docs.DraftBody "Changed.")) |> step (DocsMsg Docs.Save)
                in
                Expect.all
                    [ \_ -> m |> html |> Query.find [ id "av-doc-save-error" ] |> Query.has [ text "Say why, in a line: it is kept in the doc's history." ]
                    , \_ -> m |> html |> Query.find [ id "av-doc-body-input" ] |> Query.has [ attribute (Html.Attributes.value "Changed.") ]
                    , \_ -> Expect.equal True (Maybe.map Docs.unsaved m.docs == Just True)
                    ]
                    ()
        , test "the words survive leaving the editor and coming back; Close drops them" <|
            \_ ->
                let
                    typed =
                        onDoc (doc 3 3) (DocEdit "deploys") |> step (DocsMsg (Docs.DraftBody "Mine."))

                    back =
                        typed
                            |> Page.open (Route.Docs (DocPage "deploys"))
                            |> Tuple.first
                            |> Page.open (Route.Docs (DocEdit "deploys"))
                            |> Tuple.first
                            |> step (DocsMsg (Docs.GotDoc ( "deploys", Nothing ) (Ok (doc 3 3))))
                in
                Expect.all
                    [ \_ -> back |> html |> Query.find [ id "av-doc-body-input" ] |> Query.has [ attribute (Html.Attributes.value "Mine.") ]
                    , \_ -> stepOut (DocsMsg Docs.Discard) typed |> Expect.equal (Page.Go "/workspace/docs/deploys")
                    , \_ -> typed |> step (DocsMsg Docs.Discard) |> .docs |> Maybe.map Docs.unsaved |> Expect.equal (Just False)
                    ]
                    ()
        , test "a new doc: an empty draft, Save" <|
            \_ ->
                start DocNew |> withList |> html |> Query.find [ id "av-doc-save" ] |> Query.has [ text "Save" ]
        ]


tags : Test
tags =
    describe "the tags"
        [ test "Tags in the column, by scope, each with what it means and how many docs; New tag; a pick opens its form" <|
            \_ ->
                let
                    m =
                        start DocTags |> withList
                in
                Expect.all
                    [ \_ -> m |> html |> Query.find [ id "av-docs-tags" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-current" "page") ]
                    , \_ -> m |> html |> Query.find [ id "av-tag-new" ] |> Query.has [ text "New tag" ]
                    , \_ -> m |> html |> Query.findAll [ class "av-tags-group" ] |> Query.count (Expect.equal 2)
                    , \_ -> m |> html |> Query.find [ id "av-tag-row-area:ci" ] |> Query.has [ text "The build.", text "1 doc" ]
                    , \_ ->
                        m
                            |> step (DocsMsg (Docs.PickTag { slug = "area:ci", description = "The build.", color = "blue", position = Nothing, count = 1 }))
                            |> html
                            |> Query.find [ id "av-tag-slug" ]
                            |> Query.has [ attribute (Html.Attributes.value "area:ci") ]
                    , \_ ->
                        m
                            |> step (DocsMsg (Docs.PickTag { slug = "area:ci", description = "The build.", color = "blue", position = Just 2, count = 1 }))
                            |> html
                            |> Query.find [ id "av-tag-position" ]
                            |> Query.has [ attribute (Html.Attributes.value "2"), attribute (Html.Attributes.attribute "inputmode" "numeric") ]
                    , \_ ->
                        m
                            |> step (DocsMsg Docs.NewTag)
                            |> step (DocsMsg (Docs.TagPosition "1x2"))
                            |> html
                            |> Query.find [ id "av-tag-position" ]
                            |> Query.has [ attribute (Html.Attributes.value "12") ]
                    ]
                    ()
        ]
