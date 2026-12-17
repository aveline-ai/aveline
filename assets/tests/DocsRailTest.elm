module DocsRailTest exposing (suite)

{-| The Docs rail (docs/client.md, "Docs"): its title is what filters the
list, whatever the address; the tags on, the line and Clear; the Filter
list and the views menu, open and closed; Save as view; a tag or a view
gone.
-}

import Dict
import Expect
import Html
import Html.Attributes
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (Selector, attribute, class, id, tag, text)
import Workspace.Config as Config exposing (Config)
import Workspace.DocsMenus as Menus
import Workspace.DocsPane as Docs exposing (Msg(..))
import Workspace.Http as Api
import Workspace.Route as Route exposing (DocsAt(..))
import Workspace.TagFilter exposing (Key(..), Tally)
import Workspace.Views as V


suite : Test
suite =
    describe "The Docs rail"
        [ truth
        , oneFilter
        , tags
        , filterMenu
        , viewsMenu
        , saving
        , saves
        , again
        ]


config : Config
config =
    Config.defaults


context : Docs.Context
context =
    { config = config, now = 1795000000000, focus = \_ -> Cmd.none, guard = \_ -> Cmd.none, keep = Cmd.none, seen = True, faces = \p -> { id = p.id, name = p.name, src = Nothing, online = False } }


step : Msg -> Docs.Model -> Docs.Model
step msg model =
    let
        ( next, _, _ ) =
            Docs.update context msg model
    in
    next


goes : Msg -> Docs.Model -> Maybe String
goes msg model =
    let
        ( _, _, to ) =
            Docs.update context msg model
    in
    to


visit : DocsAt -> Docs.Model -> Docs.Model
visit at model =
    Docs.show context at model |> Tuple.first


view : String -> String -> List String -> V.View
view slug name on =
    { slug = slug, name = name, tags = on, editedDays = Just 30, groupBy = Just "status", sort = "title", layout = "list", count = Just 6 }


theTags : List Docs.Tag
theTags =
    List.map (\s -> { slug = s, description = "About " ++ s, color = "blue", position = Nothing, count = 1 })
        [ "area:api", "area:web", "status:open", "status:done", "decision", "runbook" ]


start : DocsAt -> Docs.Model
start at =
    Docs.init context at
        |> Tuple.first
        |> step (GotTags (Ok theTags))
        |> step (ViewsMsg (V.GotViews (Ok { views = [ view "api" "API" [ "area:api" ], view "runs" "Runbooks" [ "runbook" ] ], total = Just 30, pins = { at = 0, found = [] } })))


item : Docs.Item
item =
    { slug = "deploys", title = "Deploys", tags = [ "area:api" ], version = 1, orientation = False, by = { kind = "user", id = Nothing, name = "Ann", role = Nothing, for = Nothing }, atMs = 0, matchedQuestions = [], snippets = [] }


{-| The list's answer to its last ask.
-}
answer : List Docs.Item -> Maybe Tally -> Docs.Model -> Docs.Model
answer items tally model =
    step (GotList model.asked False (Ok { docs = items, more = Nothing, answers = [], pins = Nothing, tally = tally, view = Nothing })) model


counts : Int -> Int -> Maybe Tally
counts n total =
    Just { count = n, total = total }


rail : Docs.Model -> Query.Single Msg
rail model =
    Html.div [] (Docs.columnView context model) |> Query.fromHtml


named : String -> Docs.Model -> Expect.Expectation
named name =
    rail >> Query.find [ id "av-views-button" ] >> Query.has [ text name ]


missing : String -> Docs.Model -> Expect.Expectation
missing it =
    rail >> Query.findAll [ id it ] >> Query.count (Expect.equal 0)


aria : String -> String -> Selector
aria name value =
    attribute (Html.Attributes.attribute ("aria-" ++ name) value)


truth : Test
truth =
    describe "what it says filters the list"
        [ test "a doc opened from a view, its history and its editor keep the view" <|
            \_ ->
                let
                    on =
                        start (DocView "api" Nothing) |> answer [ item ] (counts 6 6)
                in
                Expect.all
                    [ \_ -> on |> named "API"
                    , \_ -> on |> visit (DocPage "deploys") |> named "API"
                    , \_ -> on |> visit (DocHistory "deploys") |> named "API"
                    , \_ -> on |> visit (DocPage "deploys") |> rail |> Query.find [ id "av-on" ] |> Query.has [ text "area:api", text "6 docs", text "edited within 30 days" ]
                    , \_ -> on |> visit (DocPage "deploys") |> visit DocList |> named "All docs"
                    , \_ -> on |> visit (DocPage "deploys") |> visit DocTags |> rail |> Query.find [ id "av-tags-back" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/docs?view=api") ]
                    ]
                    ()
        , test "a doc's address loaded afresh names no view: All docs" <|
            \_ -> start (DocPage "deploys") |> answer [ item ] (counts 30 30) |> Expect.all [ named "All docs", missing "av-on" ]
        , test "another view starts clean; the same one's docs keep what was added" <|
            \_ ->
                let
                    narrowed =
                        start (DocView "api" Nothing) |> answer [ item ] (counts 6 6) |> step (Filter "decision") |> step (Typed "x")
                in
                Expect.all
                    [ \_ -> narrowed |> visit (DocPage "deploys") |> .filter |> Expect.equal [ "decision" ]
                    , \_ -> narrowed |> visit (DocView "api" (Just True)) |> .filter |> Expect.equal [ "decision" ]
                    , \_ -> narrowed |> visit (DocView "runs" Nothing) |> (\m -> ( m.filter, m.query )) |> Expect.equal ( [], "" )
                    , \_ -> narrowed |> visit DocList |> (\m -> ( m.filter, m.query )) |> Expect.equal ( [], "" )
                    ]
                    ()
        , test "a view that is gone says so, with All docs to go to" <|
            \_ ->
                let
                    gone =
                        start (DocView "old" Nothing)
                            |> (\m -> step (GotList m.asked False (Err (Api.ApiError { code = "not_found", message = "No." }))) m)
                in
                Expect.all
                    [ named "No such view"
                    , rail >> Query.find [ id "av-docs-none" ] >> Query.has [ text "No view at this address. ", text "All docs" ]
                    ]
                    gone
        ]


{-| The same two views as `start`, but the API view asks for other tags
now, or is gone: what another page's edit leaves.
-}
viewsNow : List V.View -> Docs.Model -> Docs.Model
viewsNow views =
    step (ViewsMsg (V.GotViews (Ok { views = views, total = Just 30, pins = { at = 0, found = [] } })))


oneFilter : Test
oneFilter =
    let
        on =
            start (DocView "api" Nothing) |> answer [ item ] (counts 6 6) |> step OpenViews

        runs =
            view "runs" "Runbooks" [ "runbook" ]

        api =
            view "api" "API" [ "area:api" ]
    in
    describe "the rail and the rows come from one filter"
        [ test "a view changed elsewhere: its docs are asked again, the rows dimmed until they come" <|
            \_ ->
                [ { api | tags = [ "area:web" ] }, { api | editedDays = Nothing }, { api | sort = "recent" } ]
                    |> List.map (\v -> on |> viewsNow [ v, runs ] |> (\m -> ( m.asked - on.asked, m.settling )))
                    |> Expect.equal [ ( 1, True ), ( 1, True ), ( 1, True ) ]
        , test "the same view, whatever its count: nothing is asked" <|
            \_ -> on |> viewsNow [ { api | count = Just 9 }, { runs | tags = [] } ] |> (\m -> ( m.asked - on.asked, m.settling )) |> Expect.equal ( 0, False )
        , test "a view deleted elsewhere is No such view, with no docs of another list under it" <|
            \_ ->
                let
                    gone =
                        on |> viewsNow [ runs ]
                in
                Expect.all
                    [ \_ -> gone.asked - on.asked |> Expect.equal 1
                    , \_ -> gone |> named "No such view"
                    , \_ ->
                        step (GotList gone.asked False (Err (Api.ApiError { code = "not_found", message = "No." }))) gone
                            |> Expect.all [ named "No such view", missing "av-docs-rows" ]
                    ]
                    ()
        , test "a view its own list says is gone is No such view, though the menu has it still" <|
            \_ ->
                on
                    |> step (Filter "decision")
                    |> (\m -> step (GotList m.asked False (Err (Api.ApiError { code = "not_found", message = "No." }))) m)
                    |> Expect.all [ named "No such view", rail >> Query.find [ id "av-on" ] >> Query.hasNot [ text "area:api" ] ]
        , test "a docs list that names its view as it is now renames the rail; its count stays, and nothing more is asked" <|
            \_ ->
                let
                    told =
                        step (GotList on.asked False (Ok { docs = [ item ], more = Nothing, answers = [], pins = Nothing, tally = counts 2 2, view = Just { api | name = "The API", tags = [ "area:web" ], count = Nothing } })) on
                in
                Expect.all
                    [ named "The API"
                    , rail >> Query.find [ id "av-on" ] >> Query.has [ text "area:web", text "2 docs" ]
                    , rail >> Query.find [ id "av-views-view-api" ] >> Query.has [ text "6" ]
                    , .asked >> Expect.equal on.asked
                    ]
                    told
        ]


tags : Test
tags =
    describe "the tags on"
        [ test "a chip a tag, the line, Filter's number; a press takes one off, Clear every one and the words" <|
            \_ ->
                let
                    on =
                        start DocList |> step (Filter "decision") |> step (Filter "status:open") |> answer [ item ] (counts 5 30)
                in
                Expect.all
                    [ \_ -> on |> rail |> Query.find [ id "av-on" ] |> Query.has [ text "decision", text "status:open", text "5 of 30 docs", text "Save as view", text "Clear" ]
                    , \_ -> on |> rail |> Query.find [ id "av-filter" ] |> Query.has [ text "2", aria "label" "Filter by tag, 2 on" ]
                    , \_ -> on |> rail |> Query.find [ id "av-on-decision" ] |> Event.simulate Event.click |> Event.expect (Unfilter "decision")
                    , \_ -> on |> step (Unfilter "decision") |> .filter |> Expect.equal [ "status:open" ]
                    , \_ -> on |> step (Filter "status:done") |> .filter |> Expect.equal [ "decision", "status:open", "status:done" ]
                    , \_ -> on |> step (Typed "x") |> step ClearFilter |> (\m -> ( m.filter, m.query )) |> Expect.equal ( [], "" )
                    ]
                    ()
        , test "the tags and the days of the view they are on top of stay in sight, with nothing to take them off" <|
            \_ ->
                let
                    chips =
                        start (DocView "api" Nothing) |> step (Filter "decision") |> answer [ item ] (counts 2 6) |> rail |> Query.find [ id "av-on" ]
                in
                Expect.all
                    [ Query.has [ text "area:api", text "edited within 30 days", text "decision", text "2 of 6 docs" ]
                    , Query.findAll [ id "av-on-area:api" ] >> Query.count (Expect.equal 0)
                    , Query.findAll [ id "av-on-decision" ] >> Query.count (Expect.equal 1)
                    ]
                    chips
        , test "several of a scope are one chip, each taken off by itself; one left is a chip again" <|
            \_ ->
                let
                    on =
                        start DocList |> step (Filter "status:open") |> step (Filter "decision") |> step (Filter "status:done") |> answer [ item ] (counts 5 30)

                    line =
                        rail >> Query.find [ id "av-on" ]

                    chips name is =
                        line >> Query.findAll [ class name ] >> Query.count is
                in
                Expect.all
                    [ chips "av-on-any" (Expect.equal 1)
                    , chips "av-on-chip" (Expect.equal 1)
                    , line >> Query.find [ class "av-on-any" ] >> Query.has [ text "status: ", text "open", text " or ", text "done", aria "label" "status: open or done" ]
                    , line >> Query.find [ id "av-on-status:open" ] >> Query.has [ aria "label" "Remove status:open" ]
                    , line >> Query.find [ id "av-on-status:open" ] >> Event.simulate Event.click >> Event.expect (Unfilter "status:open")
                    , step (Unfilter "status:open") >> .filter >> Expect.equal [ "decision", "status:done" ]
                    , step (Unfilter "status:open") >> chips "av-on-any" (Expect.equal 0)
                    , step (Unfilter "status:open") >> line >> Query.find [ id "av-on-status:done" ] >> Query.has [ class "av-on-chip", text "status:done" ]
                    ]
                    on
        , test "a view's own several of a scope read the same, with nothing to press" <|
            \_ ->
                let
                    moving =
                        start (DocView "moving" Nothing) |> viewsNow [ view "moving" "Moving" [ "status:open", "status:done", "decision" ] ] |> answer [ item ] (counts 5 5)
                in
                Expect.all
                    [ rail >> Query.find [ class "av-on-any" ] >> Query.has [ text "status: ", text "open", text " or ", text "done" ]
                    , rail >> Query.find [ id "av-on" ] >> Query.findAll [ tag "button" ] >> Query.count (Expect.equal 0)
                    , step (Filter "area:api") >> rail >> Query.find [ class "av-on-any" ] >> Query.has [ class "is-own" ]
                    ]
                    moving
        , test "a number is never said of words it was not counted for" <|
            \_ ->
                let
                    on =
                        start DocList |> step (Filter "decision") |> answer (List.repeat 50 item) (counts 60 121)

                    said =
                        rail >> Query.find [ id "av-on-count" ]
                in
                Expect.all
                    [ said >> Query.has [ text "60 of 121 docs" ]
                    , step (Typed "c") >> said >> Query.has [ text "" ]
                    , step (Typed "c") >> rail >> Query.hasNot [ text "Best 50 of 60 docs" ]
                    , step (Typed "cache") >> answer (List.repeat 20 item) (Just { count = 36, total = 121 }) >> said >> Query.has [ text "Best 20 of 36 docs" ]
                    , step (Typed "cache") >> answer [ item ] (Just { count = 1, total = 121 }) >> step ClearFilter >> rail >> Query.hasNot [ text "1 of 121 docs" ]
                    ]
                    on
        , test "while a change is asked the rows stay, marked busy; an older answer is dropped" <|
            \_ ->
                let
                    asked =
                        start DocList |> answer [ item ] (counts 30 30) |> step (Filter "decision")
                in
                Expect.all
                    [ rail >> Query.find [ id "av-docs-rows" ] >> Query.has [ aria "busy" "true", text "Deploys" ]
                    , \m -> m |> step (GotList (m.asked - 1) False (Ok { docs = [], more = Nothing, answers = [], pins = Nothing, tally = Nothing, view = Nothing })) |> rail |> Query.find [ id "av-docs-rows" ] |> Query.has [ text "Deploys" ]
                    , answer [] (counts 0 30) >> rail >> Query.find [ id "av-docs-none" ] >> Query.has [ text "No doc matches." ]
                    ]
                    asked
        , test "a tag deleted or renamed here follows in what is on; the others stay" <|
            \_ ->
                let
                    picked slug =
                        start DocList
                            |> step (Filter "decision")
                            |> step (Filter "runbook")
                            |> step (PickTag { slug = slug, description = "", color = "grey", position = Nothing, count = 0 })
                in
                Expect.all
                    [ \_ -> picked "decision" |> step (TagDeleted (Ok ())) |> .filter |> Expect.equal [ "runbook" ]
                    , \_ -> picked "decision" |> step (TagSaved (Ok { slug = "choice", description = "", color = "grey", position = Nothing, count = 0 })) |> .filter |> Expect.equal [ "choice", "runbook" ]
                    ]
                    ()
        , test "an older server sends no counts: the tags and Clear, no number" <|
            \_ -> start DocList |> step (Filter "decision") |> answer [ item ] Nothing |> rail |> Query.find [ id "av-on-count" ] |> Query.has [ text "" ]
        ]


filterMenu : Test
filterMenu =
    describe "the Filter list"
        [ test "its groups and names, no number; any tag can be picked, but what every doc of the view carries" <|
            \_ ->
                let
                    open =
                        start (DocView "api" Nothing) |> answer [ item ] (counts 6 6) |> step (OpenFilter False)

                    option slug =
                        rail >> Query.find [ id ("av-tag-opt-" ++ slug) ]
                in
                Expect.all
                    [ rail >> Query.find [ id "av-tagpick" ] >> Query.has [ text "area", text "status", text "Other", text "Manage tags" ]
                    , rail >> Query.find [ id "av-tagpick" ] >> Query.findAll [ class "av-rail-count" ] >> Query.count (Expect.equal 0)
                    , option "decision" >> Query.has [ aria "selected" "false", aria "disabled" "false" ]
                    , option "area:web" >> Event.simulate Event.click >> Event.expect (Filter "area:web")
                    , option "area:api" >> Query.has [ aria "selected" "true", aria "disabled" "true", text " in this view" ]
                    , option "area:api" >> Event.simulate Event.click >> Event.expect Idle
                    , step (FindTag "area:api") >> step (MenuKey Press) >> .filter >> Expect.equal []
                    ]
                    open
        , test "the ticks of a scope stack, by a press or a key, with a search on too" <|
            \_ ->
                start DocList
                    |> step (Typed "cache")
                    |> step (OpenFilter False)
                    |> step (Filter "status:open")
                    |> step (FindTag "done")
                    |> step (MenuKey Press)
                    |> step (FindTag "")
                    |> Expect.all
                        [ .filter >> Expect.equal [ "status:open", "status:done" ]
                        , rail >> Query.find [ id "av-tag-opt-status:open" ] >> Query.has [ aria "selected" "true" ]
                        , rail >> Query.find [ id "av-tag-opt-status:done" ] >> Query.has [ aria "selected" "true" ]
                        ]
        , test "a doc's own tags do not stack: another of a scope takes its place" <|
            \_ ->
                start DocNew
                    |> step (DraftTag "status:open")
                    |> step (DraftTag "decision")
                    |> step (DraftTag "status:done")
                    |> .drafts
                    |> Dict.values
                    |> List.map .tags
                    |> Expect.equal [ [ "status:done", "decision" ] ]
        , test "of several the view asks for, one can be picked: it narrows the view" <|
            \_ ->
                start (DocView "moving" Nothing)
                    |> viewsNow [ view "moving" "Moving" [ "status:open", "status:done" ] ]
                    |> step (OpenFilter False)
                    |> Expect.all
                        [ rail >> Query.find [ id "av-tag-opt-status:open" ] >> Query.has [ aria "selected" "false", aria "disabled" "false", text " in this view" ]
                        , rail >> Query.find [ id "av-tag-opt-decision" ] >> Query.hasNot [ text " in this view" ]
                        , step (Filter "status:open") >> rail >> Query.find [ id "av-tag-opt-status:open" ] >> Query.has [ aria "selected" "true", text " in this view" ]
                        , step (Filter "status:open") >> .filter >> Expect.equal [ "status:open" ]
                        ]
        , test "sixteen at most: the list says so, takes no other, and lets one go" <|
            \_ ->
                let
                    sixteen =
                        List.foldl (\n -> step (Filter ("t" ++ String.fromInt n))) (start DocList |> step (Filter "decision") |> step (OpenFilter False)) (List.range 1 15)

                    said =
                        rail >> Query.find [ id "av-tagpick-full" ]
                in
                Expect.all
                    [ said >> Query.has [ text "Sixteen tags at most." ]
                    , rail >> Query.find [ id "av-tag-opt-runbook" ] >> Query.has [ aria "disabled" "true" ]
                    , rail >> Query.find [ id "av-tag-opt-runbook" ] >> Event.simulate Event.click >> Event.expect Idle
                    , step (FindTag "runbook") >> step (MenuKey Press) >> .filter >> List.length >> Expect.equal 16
                    , rail >> Query.find [ id "av-tag-opt-decision" ] >> Event.simulate Event.click >> Event.expect (Filter "decision")
                    , step (Filter "decision") >> Expect.all [ .filter >> List.length >> Expect.equal 15, said >> Query.hasNot [ text "Sixteen tags at most." ] ]
                    ]
                    sixteen
        , test "a tag made elsewhere since is there once the list is opened" <|
            \_ ->
                start DocList
                    |> step (OpenFilter False)
                    |> step (GotTags (Ok ({ slug = "new", description = "", color = "grey", position = Nothing, count = 0 } :: theTags)))
                    |> rail
                    |> Query.has [ id "av-tag-opt-new" ]
        , test "words find a tag; Enter picks the first; the list stays open and nothing in it moves" <|
            \_ ->
                let
                    found =
                        start DocList |> answer [ item ] Nothing |> step (OpenFilter False) |> step (FindTag "deci") |> step (MenuKey Press)
                in
                Expect.all
                    [ .filter >> Expect.equal [ "decision" ]
                    , .menu >> Expect.equal (Menus.FilterOpen { find = "deci", at = Just 0, pinned = [] })
                    , step (FindTag "zzz") >> rail >> Query.find [ id "av-tagpick-note" ] >> Query.has [ text "No tag matches." ]
                    , step (FindTag "") >> step (MenuKey Down) >> step (MenuKey Press) >> .filter >> Expect.equal [ "decision", "area:api" ]
                    ]
                    found
        , test "Escape, a press outside or another address closes it" <|
            \_ ->
                let
                    open =
                        start DocList |> step (OpenFilter False)
                in
                Expect.all
                    [ step (MenuKey Away) >> missing "av-tagpick"
                    , rail >> Query.find [ id "av-rail-scrim" ] >> Event.simulate Event.click >> Event.expect (CloseMenu True)
                    , visit (DocPage "deploys") >> missing "av-tagpick"
                    ]
                    open
        , test "with no tags at all it says so and offers one" <|
            \_ ->
                Docs.init context DocList
                    |> Tuple.first
                    |> step (GotTags (Ok []))
                    |> step (OpenFilter False)
                    |> rail
                    |> Query.find [ id "av-tagpick" ]
                    |> Query.has [ text "No tags yet.", id "av-tagpick-new" ]
        ]


viewsMenu : Test
viewsMenu =
    describe "the views menu"
        [ test "All docs and each view with its count, the one shown marked, New view, and Edit view on one" <|
            \_ ->
                let
                    open =
                        start (DocView "api" Nothing) |> visit (DocPage "deploys") |> step OpenViews
                in
                Expect.all
                    [ rail >> Query.find [ id "av-views-all" ] >> Query.has [ text "30" ]
                    , rail >> Query.find [ id "av-views-view-api" ] >> Query.has [ text "API", text "6", aria "current" "page" ]
                    , rail >> Query.find [ id "av-view-edit" ] >> Query.has [ attribute (Html.Attributes.href "/workspace/docs/views/api/edit") ]
                    , rail >> Query.find [ id "av-view-new" ] >> Query.has [ attribute (Html.Attributes.href "/workspace/docs/views/new") ]
                    ]
                    open
        , test "on All docs there is no view to edit" <|
            \_ -> start DocList |> step OpenViews |> missing "av-view-edit"
        , test "the arrows move, a letter finds, Space goes there" <|
            \_ ->
                let
                    open =
                        start DocList |> step OpenViews
                in
                Expect.all
                    [ .menu >> Expect.equal (Menus.ViewsOpen { at = 0, pin = False })
                    , step (MenuKey Up) >> .menu >> Expect.equal (Menus.ViewsOpen { at = 3, pin = False })
                    , step (MenuKey (Letter "r")) >> .menu >> Expect.equal (Menus.ViewsOpen { at = 2, pin = False })
                    , step (MenuKey Down) >> goes (MenuKey Press) >> Expect.equal (Just "/workspace/docs?view=api")
                    , step (MenuKey Away) >> missing "av-views-menu"
                    ]
                    open
        , test "the view shown, picked again, is its own docs: what was added goes" <|
            \_ ->
                let
                    narrowed =
                        start DocList |> step (Filter "decision") |> step OpenViews
                in
                case Menus.choices narrowed.views narrowed.viewPins narrowed.viewSlug of
                    first :: _ ->
                        narrowed |> step (PickView first) |> .filter |> Expect.equal []

                    [] ->
                        Expect.fail "no rows"
        ]


saving : Test
saving =
    let
        asked =
            start (DocView "api" Nothing) |> step (Filter "decision")

        form =
            .views >> .form >> Maybe.map (\f -> { name = f.name, tags = f.tags, days = f.editedDays, group = f.groupBy, sort = f.sort, layout = f.layout })

        prefilled =
            { name = "", tags = [ "area:api", "decision" ], days = Just 30, group = Just "status", sort = "title", layout = "list" }

        blank =
            { name = "", tags = [], days = Nothing, group = Nothing, sort = "recent", layout = "list" }

        typed name =
            step (ViewsMsg (V.Name name))

        pane =
            Docs.detailView context >> Html.div [] >> Query.fromHtml
    in
    describe "Save as view"
        [ test "a new view from the view's own settings and the added tags; left as it came, the next New view is blank" <|
            \_ ->
                Expect.all
                    [ goes SaveAsView >> Expect.equal (Just "/workspace/docs/views/new")
                    , step SaveAsView >> visit ViewNew >> form >> Expect.equal (Just prefilled)
                    , step SaveAsView >> visit ViewNew >> visit DocList >> visit ViewNew >> form >> Expect.equal (Just blank)
                    ]
                    asked
        , test "of a scope in both, the tags in both; none, and there is no view to save" <|
            \_ ->
                let
                    on =
                        start (DocView "two" Nothing) |> viewsNow [ view "two" "Two" [ "area:api", "area:web" ] ]
                in
                Expect.all
                    [ step (Filter "area:web") >> step (Filter "status:open") >> step (Filter "status:done") >> step SaveAsView >> form >> Maybe.map .tags >> Expect.equal (Just [ "area:web", "status:open", "status:done" ])
                    , step (Filter "area:web") >> rail >> Query.has [ id "av-on-save" ]
                    , step (Filter "area:ops") >> missing "av-on-save"
                    , step (Filter "area:ops") >> goes SaveAsView >> Expect.equal Nothing
                    ]
                    on
        , test "a board's copy is a board" <|
            \_ ->
                let
                    api =
                        view "api" "API" [ "area:api" ]
                in
                asked |> viewsNow [ { api | layout = "board" } ] |> step SaveAsView |> form |> Maybe.map .layout |> Expect.equal (Just "board")
        , test "a new view half typed is there again after a doc, prefilled or not" <|
            \_ ->
                Expect.all
                    [ visit ViewNew >> typed "Mine" >> visit (DocPage "deploys") >> visit ViewNew >> form >> Expect.equal (Just { blank | name = "Mine" })
                    , step SaveAsView >> visit ViewNew >> typed "Mine" >> visit (DocPage "deploys") >> visit ViewNew >> form >> Expect.equal (Just { prefilled | name = "Mine" })
                    ]
                    asked
        , test "Save as view never writes over an edited one: it stays, says so, and gives way when told" <|
            \_ ->
                let
                    kept =
                        asked |> visit ViewNew |> typed "Mine" |> visit (DocPage "deploys") |> step SaveAsView |> visit ViewNew
                in
                Expect.all
                    [ form >> Expect.equal (Just { blank | name = "Mine" })
                    , pane >> Query.find [ id "av-view-kept" ] >> Query.has [ text "You had started this view." ]
                    , pane >> Query.find [ id "av-view-replace" ] >> Event.simulate Event.click >> Event.expect (ViewsMsg V.Replace)
                    , step (ViewsMsg V.Replace) >> form >> Expect.equal (Just prefilled)
                    , step (ViewsMsg V.Replace) >> typed "Named" >> visit DocList >> visit (DocView "api" Nothing) >> step (Filter "decision") >> step SaveAsView >> pane >> Query.findAll [ id "av-view-kept" ] >> Query.count (Expect.equal 0)
                    , step (ViewsMsg V.Replace) >> pane >> Query.findAll [ id "av-view-kept" ] >> Query.count (Expect.equal 0)
                    ]
                    kept
        , test "an edit of a saved view half typed outlives Save as view and New view" <|
            \_ ->
                let
                    edited =
                        asked |> visit (ViewEdit "runs") |> typed "Run books"
                in
                Expect.all
                    [ step SaveAsView >> visit ViewNew >> form >> Expect.equal (Just prefilled)
                    , step SaveAsView >> visit ViewNew >> visit (ViewEdit "runs") >> form >> Maybe.map .name >> Expect.equal (Just "Run books")
                    , visit ViewNew >> visit (ViewEdit "runs") >> form >> Maybe.map .name >> Expect.equal (Just "Run books")
                    ]
                    edited
        ]


{-| Edit a view, Save, and another form before the answer.
-}
saves : Test
saves =
    let
        typed name =
            step (ViewsMsg (V.Name name))

        sent =
            start (ViewEdit "runs") |> typed "Run books" |> step (ViewsMsg V.Save)

        n =
            sent.views.saves

        aside =
            sent |> visit ViewNew |> typed "Mine"

        form =
            .views >> .form >> Maybe.map (\f -> ( f.name, f.busy, f.error ))

        ok =
            ViewsMsg (V.Saved n (Ok (view "runs" "Run books" [ "runbook" ])))

        refused =
            ViewsMsg (V.Saved n (Err (Api.ApiError { code = "taken", message = "Taken." })))
    in
    describe "a save answered after another form is opened"
        [ test "saved: the form open keeps its words and can be saved, nobody is moved, and the saved one is done" <|
            \_ ->
                Expect.all
                    [ form >> Expect.equal (Just ( "Mine", False, Nothing ))
                    , step ok >> form >> Expect.equal (Just ( "Mine", False, Nothing ))
                    , goes ok >> Expect.equal Nothing
                    , step ok >> .views >> .kept >> Expect.equal []
                    ]
                    aside
        , test "set aside, it is not stuck saving" <|
            \_ -> aside |> visit (ViewEdit "runs") |> form |> Expect.equal (Just ( "Run books", False, Nothing ))
        , test "refused: said on its own form, not the one open" <|
            \_ ->
                Expect.all
                    [ step refused >> form >> Expect.equal (Just ( "Mine", False, Nothing ))
                    , step refused >> visit (ViewEdit "runs") >> form >> Expect.equal (Just ( "Run books", False, Just "Taken." ))
                    ]
                    aside
        , test "with its own form still open it goes to the view; changed meanwhile, the words stay" <|
            \_ ->
                Expect.all
                    [ goes ok >> Expect.equal (Just "/workspace/docs?view=runs")
                    , step ok >> form >> Expect.equal Nothing
                    , typed "Run books 2" >> goes ok >> Expect.equal (Just "/workspace/docs/views/runs/edit")
                    , typed "Run books 2" >> step ok >> form >> Expect.equal (Just ( "Run books 2", False, Nothing ))
                    , step refused >> form >> Expect.equal (Just ( "Run books", False, Just "Taken." ))
                    ]
                    sent
        , test "answered while a doc is read, it moves nobody" <|
            \_ -> sent |> visit (DocPage "deploys") |> Expect.all [ goes ok >> Expect.equal Nothing, step ok >> form >> Expect.equal Nothing ]
        , test "a view deleted takes its own form alone" <|
            \_ ->
                Expect.all
                    [ step (ViewsMsg (V.Deleted "runs" (Ok ()))) >> form >> Expect.equal (Just ( "Mine", False, Nothing ))
                    , goes (ViewsMsg (V.Deleted "runs" (Ok ()))) >> Expect.equal Nothing
                    , step (ViewsMsg (V.Deleted "runs" (Ok ()))) >> .views >> .kept >> Expect.equal []
                    ]
                    aside
        ]


again : Test
again =
    let
        failed at =
            start at |> (\m -> step (GotList m.asked False (Err Api.NetworkError)) m)
    in
    describe "asked again"
        [ test "a list that did not come has Retry, and waits again once pressed" <|
            \_ ->
                let
                    model =
                        failed DocList
                in
                Expect.all
                    [ \_ -> model |> rail |> Query.find [ id "av-docs-retry" ] |> Event.simulate Event.click |> Event.expect Retry
                    , \_ -> model |> step Retry |> .asked |> Expect.equal (model.asked + 1)
                    , \_ -> model |> step Retry |> missing "av-docs-error"
                    ]
                    ()
        , test "a list refused for what it asks says why, with no Retry" <|
            \_ ->
                start DocList
                    |> (\m -> step (GotList m.asked False (Err (Api.ApiError { code = "validation_failed", message = "Sixteen tags at most." }))) m)
                    |> Expect.all [ rail >> Query.find [ id "av-docs-error" ] >> Query.has [ text "Sixteen tags at most." ], missing "av-docs-retry" ]
        , test "the view shown, picked again when its docs did not come, asks; when they did, it does not" <|
            \_ ->
                let
                    pick m =
                        Menus.choices m.views m.viewPins m.viewSlug |> List.filter .current |> List.head |> Maybe.map (\c -> (step (PickView c) m).asked - m.asked)
                in
                Expect.all
                    [ \_ -> failed (DocView "api" Nothing) |> pick |> Expect.equal (Just 1)
                    , \_ -> start (DocView "api" Nothing) |> answer [ item ] (counts 1 1) |> pick |> Expect.equal (Just 0)
                    ]
                    ()
        ]
