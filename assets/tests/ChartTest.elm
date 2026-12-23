module ChartTest exposing (suite)

{-| Charts and saved queries (docs/client.md, "Charts", "Queries"): the
chart block's parser, each state a chart can be in, the shared run, the
query addresses and pages.
-}

import Expect
import Html
import Html.Attributes
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Time
import Workspace.Chart as Chart exposing (Cell(..), Draw(..), RunState(..))
import Workspace.Config as Config exposing (Config)
import Workspace.DocsPane as Docs
import Workspace.Http as WHttp
import Workspace.Markdown as Md
import Workspace.Page as Page exposing (Msg(..))
import Workspace.QueriesPane as Q
import Workspace.Route as Route exposing (DocsAt(..))


suite : Test
suite =
    describe "Charts"
        [ parser
        , states
        , pages
        ]


parser : Test
parser =
    describe "the chart block"
        [ test "table by default; line and bar need x and y; combo one to four series" <|
            \_ ->
                Expect.all
                    [ \_ -> Chart.parse "query: top-fish" |> Result.map .draw |> Expect.equal (Ok Table)
                    , \_ -> Chart.parse "query: by-day\ndraw: line\nx: day\ny: n" |> Result.map (\s -> ( s.draw, s.x, s.y )) |> Expect.equal (Ok ( Line, Just "day", Just "n" ))
                    , \_ -> Chart.parse "query: by-day\ndraw: bar\nx: day" |> Expect.equal (Err "A line or bar chart needs `x:` and `y:`.")
                    , \_ ->
                        Chart.parse "query: q\ndraw: combo\nx: day\nseries:\n  - bar pellets\n  - line fed_pct right\ntitle: Pellets"
                            |> Result.map (\s -> ( s.series, s.title ))
                            |> Expect.equal (Ok ( [ { kind = "bar", column = "pellets", right = False }, { kind = "line", column = "fed_pct", right = True } ], Just "Pellets" ))
                    , \_ -> Chart.parse "query: q\ndraw: combo\nx: d" |> Expect.err
                    , \_ -> Chart.parse "query: q\ndraw: combo\nx: d\nseries:\n- pie n" |> Expect.equal (Err "A series is a bar or a line, not pie.")
                    , \_ -> Chart.parse "draw: line" |> Expect.equal (Err "This chart names no query: add a line `query: <name>`.")
                    , \_ -> Chart.parse "query: q\ncolour: red" |> Expect.equal (Err "Unknown key in this chart: colour. The keys are query, draw, x, y, series and title.")
                    , \_ -> Chart.parse "query: q\ndraw: pie" |> Expect.equal (Err "Unknown draw: pie. It is table, line, bar or combo.")
                    ]
                    ()
        , test "only a fence marked chart is a chart; others stay code" <|
            \_ ->
                Md.blocks "```chart\nquery: q\n```\n\n```sql\nSELECT 1\n```"
                    |> Expect.equal [ Md.Chart "query: q", Md.Code "SELECT 1" ]
        ]


run : List String -> List (List Cell) -> Bool -> RunState
run columns rows truncated =
    Ran { columns = columns, rows = rows, truncated = truncated, ms = 12, atMs = 1000 }


draw : Maybe RunState -> String -> Query.Single ()
draw state body =
    Chart.view { now = 61000, onSeen = \_ -> (), onAgain = \_ -> (), run = \_ -> state } body
        |> Query.fromHtml


states : Test
states =
    let
        line =
            "query: by-day\ndraw: line\nx: day\ny: n"
    in
    describe "each state"
        [ test "waiting: the head and a box of fixed height, and the element that says when it is seen" <|
            \_ ->
                Expect.all
                    [ Query.has [ text "by-day", text "Run again" ]
                    , Query.find [ tag "av-chart" ] >> Query.has [ class "is-table" ]
                    , Query.has [ class "av-chart-skel" ]
                    ]
                    (draw Nothing line)
        , test "drawn: the element carries the draw, columns and rows; when it ran" <|
            \_ ->
                draw (Just (run [ "day", "n" ] [ [ CText "2026-12-01", CNum 3 "3" ] ] False)) line
                    |> Expect.all
                        [ Query.find [ tag "av-chart" ]
                            >> Query.has
                                [ attribute
                                    (Html.Attributes.attribute "spec"
                                        (E.encode 0
                                            (E.object
                                                [ ( "draw", E.string "line" )
                                                , ( "x", E.string "day" )
                                                , ( "y", E.string "n" )
                                                , ( "series", E.list identity [] )
                                                , ( "columns", E.list E.string [ "day", "n" ] )
                                                , ( "rows", E.list identity [ E.list identity [ E.string "2026-12-01", E.float 3 ] ] )
                                                ]
                                            )
                                        )
                                    )
                                ]
                        , Query.has [ text "by-day · ran 1 min ago · " ]
                        ]
        , test "no rows; a missing column; the query's failure; the door's refusal; a broken block" <|
            \_ ->
                Expect.all
                    [ \_ -> draw (Just (run [ "day", "n" ] [] False)) line |> Query.has [ text "No rows." ]
                    , \_ -> draw (Just (run [ "day" ] [ [ CText "x" ] ] False)) line |> Query.has [ text "The result has no column n. It has day." ]
                    , \_ -> draw (Just (Chart.Failed "relation \"x\" does not exist" 1000)) line |> Query.has [ text "The query failed: relation \"x\" does not exist" ]
                    , \_ -> draw (Just (Refused "No saved query is named by-day.")) line |> Query.has [ text "No saved query is named by-day." ]
                    , \_ -> draw (Just (Off "Queries are switched off for this app.")) line |> Query.has [ text "Queries are switched off for this app." ]
                    , \_ -> draw (Just (Off "Queries are switched off for this app.")) line |> Query.hasNot [ text "Run again" ]
                    , \_ -> draw Nothing "query: q\ndraw: pie" |> Query.has [ class "is-error", text "Unknown draw: pie. It is table, line, bar or combo." ]
                    ]
                    ()
        , test "a table result is a ruled table of text, numbers to the right; a cut result says so" <|
            \_ ->
                draw (Just (run [ "name", "grams" ] [ [ CText "<b>Pip</b>", CNum 12 "12" ], [ CNull, CText "4.50" ] ] True)) "query: top-fish"
                    |> Expect.all
                        [ Query.findAll [ tag "tr" ] >> Query.count (Expect.equal 3)
                        , Query.has [ text "<b>Pip</b>" ]
                        , Query.findAll [ tag "b" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ class "is-num" ] >> Query.count (Expect.equal 2)
                        , Query.has [ text "The first 1,000 rows: the query has more." ]
                        ]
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


start : DocsAt -> Page.Model
start at =
    Page.init config (Route.Docs at)
        |> Tuple.first
        |> step (Tick (Time.millisToPosix 1795000000000))
        |> step (GotListing 0 (Ok { role = "member", me = "u-bo", shortcuts = [], records = [], threads = [], more = Nothing, people = [] }))


q : String -> Q.Msg -> Page.Msg
q _ m =
    DocsMsg (Docs.QueriesMsg m)


offError : WHttp.Error
offError =
    WHttp.ApiError { code = "queries_off", message = "Queries are switched off for this app." }


aQuery : Q.Query
aQuery =
    { name = "by-day", description = "Three days.", sql = "SELECT g FROM generate_series(1, 3) g", version = 2, latest = 2, deleted = False, why = "Newest first.", by = { kind = "user", id = Nothing, name = "Ann", role = Nothing, for = Nothing }, atMs = 1795000000000 - 120000, connection = "app", connectionGone = False }


pages : Test
pages =
    describe "the queries' pages"
        [ test "every query address reads back as itself; queries is never a doc's slug" <|
            \_ ->
                Expect.all
                    (List.map
                        (\at _ -> Route.fromPath "/workspace" (Route.toPath "/workspace" (Route.Docs at)) |> Expect.equal (Just (Route.Docs at)))
                        [ QueryList, QueryNew, QueryPage "by-day", QueryEdit "by-day", QueryHistory "by-day" ]
                        ++ [ \_ -> Route.fromPath "/workspace" "/workspace/docs/queries/By-day" |> Expect.equal Nothing
                           , \_ -> Route.fromPath "/workspace" "/workspace/docs/queries/1day" |> Expect.equal Nothing
                           ]
                    )
                    ()
        , test "the list: Queries a section of its own (no Docs | Tags), New query, a row a query with its connection and how many docs use it" <|
            \_ ->
                start QueryList
                    |> step (q "" (Q.GotList (Ok { items = [ { name = "by-day", description = "Three days.", connection = "app", docs = 2, deleted = False } ], off = Nothing, warnings = [] })))
                    |> Page.view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ id "av-docs-docs" ] >> Query.count (Expect.equal 0)
                        , Query.find [ id "av-query-new" ] >> Query.has [ text "New query", attribute (Html.Attributes.href "/workspace/docs/queries/new") ]
                        , Query.find [ id "av-query-row-by-day" ] >> Query.has [ text "by-day", text "Three days.", text "on app", text "· in 2 docs" ]
                        , Query.has [ text "1 queries · read-only, each on a connection" ]
                        ]
        , test "queries off on this database role: the reason, for everyone; an owner's warning beside it" <|
            \_ ->
                start QueryList
                    |> step (q "" (Q.GotList (Ok { items = [], off = Just "Queries are off: this app connects to its database as a superuser. See docs/host.md, Fencing queries.", warnings = [ "This app's database role can call pg_logical_emit_message." ] })))
                    |> Page.view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ id "av-queries-off" ] >> Query.has [ text "Queries are off: this app connects to its database as a superuser." ]
                        , Query.find [ class "av-queries-warning" ] >> Query.has [ text "pg_logical_emit_message" ]
                        ]
        , test "queries off: the query's page offers no Run" <|
            \_ ->
                start (QueryPage "by-day")
                    |> step (q "" (Q.GotQuery "by-day" (Ok aQuery)))
                    |> step (q "by-day" (Q.GotRun "by-day" (Err offError)))
                    |> Page.view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ id "av-query-run" ]
                        , Query.find [ id "av-query-off" ] >> Query.has [ text "Queries are switched off for this app." ]
                        ]
        , test "a query's page: its SQL, Run the one primary action, its rows as a table, where it is used" <|
            \_ ->
                start (QueryPage "by-day")
                    |> step (q "" (Q.GotQuery "by-day" (Ok aQuery)))
                    |> step (q "" (Q.GotRun "by-day" (Ok (run [ "g" ] [ [ CNum 1 "1" ], [ CNum 2 "2" ] ] False))))
                    |> step (q "" (Q.GotDocs "by-day" (Ok [ ( "feeding", "Feeding" ) ])))
                    |> Page.view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ id "av-query-sql" ] >> Query.has [ text "SELECT g FROM generate_series(1, 3) g" ]
                        , Query.find [ id "av-query-run" ] >> Query.has [ class "av-btn-primary", text "Run" ]
                        , Query.findAll [ class "av-btn-primary" ] >> Query.count (Expect.equal 2)
                        , Query.find [ id "av-query-result" ] >> Query.findAll [ tag "tr" ] >> Query.count (Expect.equal 3)
                        , Query.find [ id "av-query-used" ] >> Query.has [ text "Feeding", attribute (Html.Attributes.href "/workspace/docs/feeding") ]
                        ]
        , test "the editor: no why, no save; the sentence says so" <|
            \_ ->
                start (QueryEdit "by-day")
                    |> step (q "" (Q.GotQuery "by-day" (Ok aQuery)))
                    |> step (q "" (Q.DraftSql "SELECT 1"))
                    |> step (q "" Q.Save)
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.find [ id "av-query-save-error" ]
                    |> Query.has [ text "Say why, in a line: it is kept in the query's history." ]
        , test "a doc's chart blocks share their query's run" <|
            \_ ->
                let
                    doc =
                        { slug = "feeding", title = "Feeding", body = "```chart\nquery: by-day\n```\n\n```chart\nquery: by-day\ndraw: bar\nx: g\ny: g\n```", tags = [], version = 1, latest = 1, orientation = False, deleted = False, why = "w", by = { kind = "user", id = Nothing, name = "Ann", role = Nothing, for = Nothing }, atMs = 0, questions = [], mentions = [], links = [], pinned = Nothing }
                in
                start (DocPage "feeding")
                    |> step (DocsMsg (Docs.GotDoc ( "feeding", Nothing ) (Ok doc)))
                    |> step (q "" (Q.GotRun "by-day" (Ok (run [ "g" ] [ [ CNum 1 "1" ] ] False))))
                    |> Page.view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ class "av-chart" ] >> Query.count (Expect.equal 2)
                        , Query.findAll [ class "av-chart-table" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ attribute (Html.Attributes.attribute "data-query" "by-day") ] >> Query.count (Expect.equal 2)
                        ]
        ]
