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
import Test.Html.Selector exposing (Selector, attribute, id, text)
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
        , tags
        , filterMenu
        , viewsMenu
        , saving
        ]


config : Config
config =
    Config.defaults


context : Docs.Context
context =
    { config = config, now = 1795000000000, focus = \_ -> Cmd.none, guard = \_ -> Cmd.none }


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
        |> step (ViewsMsg (V.GotViews (Ok ( [ view "api" "API" [ "area:api" ], view "runs" "Runbooks" [ "runbook" ] ], Just 30 ))))


item : Docs.Item
item =
    { slug = "deploys", title = "Deploys", tags = [ "area:api" ], version = 1, orientation = False, by = { kind = "user", name = "Ann", role = Nothing, for = Nothing }, atMs = 0, matchedQuestions = [], snippets = [] }


{-| The list's answer to its last ask.
-}
answer : List Docs.Item -> Maybe Tally -> Docs.Model -> Docs.Model
answer items tally model =
    step (GotList model.asked False (Ok { docs = items, more = Nothing, answers = [], tally = tally })) model


counts : Int -> Int -> List ( String, Int ) -> Maybe Tally
counts n total each =
    Just { count = n, total = total, tags = Dict.fromList each }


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
                        start (DocView "api" Nothing) |> answer [ item ] (counts 6 6 [])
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
            \_ -> start (DocPage "deploys") |> answer [ item ] (counts 30 30 []) |> Expect.all [ named "All docs", missing "av-on" ]
        , test "another view starts clean; the same one's docs keep what was added" <|
            \_ ->
                let
                    narrowed =
                        start (DocView "api" Nothing) |> answer [ item ] (counts 6 6 []) |> step (Filter "decision") |> step (Typed "x")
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


tags : Test
tags =
    describe "the tags on"
        [ test "a chip a tag, the line, Filter's number; a press takes one off, Clear every one and the words" <|
            \_ ->
                let
                    on =
                        start DocList |> step (Filter "decision") |> step (Filter "status:open") |> answer [ item ] (counts 5 30 [])
                in
                Expect.all
                    [ \_ -> on |> rail |> Query.find [ id "av-on" ] |> Query.has [ text "decision", text "status:open", text "5 of 30 docs", text "Save as view", text "Clear" ]
                    , \_ -> on |> rail |> Query.find [ id "av-filter" ] |> Query.has [ text "2", aria "label" "Filter by tag, 2 on" ]
                    , \_ -> on |> rail |> Query.find [ id "av-on-decision" ] |> Event.simulate Event.click |> Event.expect (Unfilter "decision")
                    , \_ -> on |> step (Unfilter "decision") |> .filter |> Expect.equal [ "status:open" ]
                    , \_ -> on |> step (Filter "status:done") |> .filter |> Expect.equal [ "decision", "status:done" ]
                    , \_ -> on |> step (Typed "x") |> step ClearFilter |> (\m -> ( m.filter, m.query )) |> Expect.equal ( [], "" )
                    ]
                    ()
        , test "while a change is asked the rows stay, marked busy; an older answer is dropped" <|
            \_ ->
                let
                    asked =
                        start DocList |> answer [ item ] (counts 30 30 []) |> step (Filter "decision")
                in
                Expect.all
                    [ rail >> Query.find [ id "av-docs-rows" ] >> Query.has [ aria "busy" "true", text "Deploys" ]
                    , \m -> m |> step (GotList (m.asked - 1) False (Ok { docs = [], more = Nothing, answers = [], tally = Nothing })) |> rail |> Query.find [ id "av-docs-rows" ] |> Query.has [ text "Deploys" ]
                    , answer [] (counts 0 30 []) >> rail >> Query.find [ id "av-docs-none" ] >> Query.has [ text "No doc matches." ]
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
        [ test "its groups, each tag its count; none left cannot be picked; the view's own is on and stays" <|
            \_ ->
                let
                    open =
                        start (DocView "api" Nothing) |> answer [ item ] (counts 6 6 [ ( "area:api", 6 ), ( "decision", 2 ) ]) |> step (OpenFilter False)

                    option slug =
                        rail >> Query.find [ id ("av-tag-opt-" ++ slug) ]
                in
                Expect.all
                    [ rail >> Query.find [ id "av-tagpick" ] >> Query.has [ text "area", text "status", text "Other", text "Manage tags" ]
                    , option "decision" >> Query.has [ text "2", aria "selected" "false", aria "disabled" "false" ]
                    , option "area:web" >> Query.has [ text "0", aria "disabled" "true" ]
                    , option "area:web" >> Event.simulate Event.click >> Event.expect Idle
                    , option "area:api" >> Query.has [ aria "selected" "true", aria "disabled" "true" ]
                    ]
                    open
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
                    [ .menu >> Expect.equal (Menus.ViewsOpen 0)
                    , step (MenuKey Up) >> .menu >> Expect.equal (Menus.ViewsOpen 3)
                    , step (MenuKey (Letter "r")) >> .menu >> Expect.equal (Menus.ViewsOpen 2)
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
                case Menus.choices narrowed.views narrowed.viewSlug of
                    first :: _ ->
                        narrowed |> step (PickView first) |> .filter |> Expect.equal []

                    [] ->
                        Expect.fail "no rows"
        ]


saving : Test
saving =
    describe "Save as view"
        [ test "a new view from the view's tags and the added ones; left, the next New view is blank" <|
            \_ ->
                let
                    asked =
                        start (DocView "api" Nothing) |> step (Filter "decision")

                    form =
                        .views >> .form >> Maybe.map (\f -> { name = f.name, tags = f.tags, days = f.editedDays, group = f.groupBy, sort = f.sort })
                in
                Expect.all
                    [ goes SaveAsView >> Expect.equal (Just "/workspace/docs/views/new")
                    , step SaveAsView >> visit ViewNew >> form >> Expect.equal (Just { name = "", tags = [ "area:api", "decision" ], days = Just 30, group = Just "status", sort = "title" })
                    , step SaveAsView >> visit ViewNew >> visit DocList >> visit ViewNew >> form >> Expect.equal (Just { name = "", tags = [], days = Nothing, group = Nothing, sort = "recent" })
                    ]
                    asked
        ]
