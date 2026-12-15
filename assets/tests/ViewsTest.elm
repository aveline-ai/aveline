module ViewsTest exposing (suite)

{-| Saved views and the board (docs/client.md, "Views"): the addresses
with their query, the rail's title, the board's columns and their states,
the settings form, and Delete on a query's page.
-}

import Expect
import Html.Attributes
import Json.Encode as Enc
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, text)
import Time
import Url
import Workspace.Board as Board
import Workspace.Config as Config exposing (Config)
import Workspace.DocsPane as Docs
import Workspace.Http as Api
import Workspace.Page as Page exposing (Msg(..))
import Workspace.QueriesPane as Q
import Workspace.Route as Route exposing (DocsAt(..))
import Workspace.Views as V


suite : Test
suite =
    describe "Views"
        [ addresses
        , board
        , form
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


at : String -> Maybe Route.Route
at path =
    Url.fromString ("https://app.example.com" ++ path) |> Maybe.andThen (Route.fromUrl "/workspace")


addresses : Test
addresses =
    describe "the addresses"
        [ test "a view and its layout are the docs' address with a query; they read back" <|
            \_ ->
                Expect.all
                    [ \_ -> at "/workspace/docs?view=work-board&layout=board" |> Expect.equal (Just (Route.Docs (DocView "work-board" (Just True))))
                    , \_ -> at "/workspace/docs?view=work-board" |> Expect.equal (Just (Route.Docs (DocView "work-board" Nothing)))
                    , \_ -> at "/workspace/docs?view=Bad!" |> Expect.equal (Just (Route.Docs DocList))
                    , \_ -> Route.toPath "/workspace" (Route.Docs (DocView "work-board" (Just False))) |> Expect.equal "/workspace/docs?view=work-board&layout=list"
                    , \_ -> at "/workspace/docs/views/new" |> Expect.equal (Just (Route.Docs ViewNew))
                    , \_ -> at "/workspace/docs/views/work-board/edit" |> Expect.equal (Just (Route.Docs (ViewEdit "work-board")))
                    , \_ -> at "/workspace/docs/views" |> Expect.equal Nothing
                    ]
                    ()
        ]


workBoard : V.View
workBoard =
    { slug = "work-board", name = "Work board", tags = [], editedDays = Nothing, groupBy = Just "status", sort = "recent", layout = "board", count = Just 16 }


start : DocsAt -> Page.Model
start route =
    Page.init config (Route.Docs route)
        |> Tuple.first
        |> step (Tick (Time.millisToPosix 1795000000000))
        |> step (GotListing (Ok { role = "member", me = "u-bo", shortcuts = [], threads = [], more = Nothing, people = [] }))
        |> step (DocsMsg (Docs.ViewsMsg (V.GotViews (Ok ( [ workBoard ], Just 16 )))))


card : Int -> Board.Card
card i =
    { slug = "doc-" ++ String.fromInt i, title = "Doc " ++ String.fromInt i, tags = [ "status:todo", "area:ci" ], by = "Ann" }


{-| Doc 1 to do, nothing in review.
-}
withBoard : Page.Model
withBoard =
    start (DocView "work-board" Nothing)
        |> step
            (DocsMsg
                (Docs.ViewsMsg
                    (V.GotBoard "work-board"
                        (Ok
                            { slug = "work-board"
                            , columns =
                                [ { tag = "status:todo", count = 1, docs = [ card 1 ], more = Nothing }
                                , { tag = "status:review", count = 0, docs = [], more = Nothing }
                                ]
                            , inScope = 2
                            }
                        )
                    )
                )
            )


board : Test
board =
    describe "the board"
        [ test "a column a tag in order, then none; counts; an empty column says so; Show all past three; the title names the view" <|
            \_ ->
                start (DocView "work-board" Nothing)
                    |> step
                        (DocsMsg
                            (Docs.ViewsMsg
                                (V.GotBoard "work-board"
                                    (Ok
                                        { slug = "work-board"
                                        , columns =
                                            [ { tag = "status:todo", count = 15, docs = List.map card (List.range 1 15), more = Nothing }
                                            , { tag = "status:review", count = 0, docs = [], more = Nothing }
                                            , { tag = "none", count = 1, docs = [ card 99 ], more = Nothing }
                                            ]
                                        , inScope = 2
                                        }
                                    )
                                )
                            )
                        )
                    |> Page.view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ class "av-board-col" ] >> Query.count (Expect.equal 3)
                        , Query.find [ id "av-board-col-status:todo" ] >> Query.has [ text "15", text "Show all 15" ]
                        , Query.find [ id "av-board-col-status:review" ] >> Query.has [ text "Nothing here." ]
                        , Query.find [ id "av-board-col-none" ] >> Query.has [ text "none", text "Doc 99" ]
                        , Query.find [ id "av-views-button" ] >> Query.has [ text "Work board" ]
                        , Query.find [ id "av-layout-board" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-current" "page") ]
                        , Query.find [ id "av-board-layout-board" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-current" "page") ]
                        , Query.find [ id "av-board-layout-list" ] >> Query.has [ attribute (Html.Attributes.href "/workspace/docs?view=work-board&layout=list") ]
                        , Query.has [ text "Grouped by status" ]
                        , Query.hasNot [ id "av-board-capped" ]
                        ]
        , test "a scope past the board's 50 columns says so" <|
            \_ ->
                start (DocView "work-board" Nothing)
                    |> step
                        (DocsMsg
                            (Docs.ViewsMsg
                                (V.GotBoard "work-board"
                                    (Ok
                                        { slug = "work-board"
                                        , columns =
                                            List.map (\i -> { tag = "step:s" ++ String.fromInt i, count = 0, docs = [], more = Nothing }) (List.range 1 50)
                                                ++ [ { tag = "none", count = 0, docs = [], more = Nothing } ]
                                        , inScope = 53
                                        }
                                    )
                                )
                            )
                        )
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.find [ id "av-board-capped" ]
                    |> Query.has [ text "Showing the first 50 of 53" ]
        , test "a card dropped on a column is there at once, and back with a reason when the save fails" <|
            \_ ->
                let
                    hand sign =
                        step (DocsMsg (Docs.ViewsMsg (V.Hand sign)))

                    dropped =
                        withBoard
                            |> hand (Board.Press "doc-1")
                            |> hand Board.Lift
                            |> hand (Board.Over (Just "status:review"))

                    col tag =
                        Page.view >> Query.fromHtml >> Query.find [ id ("av-board-col-" ++ tag) ]
                in
                Expect.all
                    [ \_ -> dropped |> Page.view |> Query.fromHtml |> Query.find [ class "is-gap" ] |> Query.has [ text "Doc 1" ]
                    , \_ -> dropped |> Page.view |> Query.fromHtml |> Query.find [ class "is-over" ] |> Query.has [ text "status:review" ]
                    , \_ -> dropped |> hand Board.Drop |> col "status:review" |> Query.has [ text "Doc 1" ]
                    , \_ -> dropped |> hand Board.Cancel |> col "status:review" |> Query.has [ text "Nothing here." ]
                    , \_ ->
                        dropped
                            |> hand Board.Drop
                            |> step (DocsMsg (Docs.ViewsMsg (V.Moved "doc-1" (Err Api.NetworkError))))
                            |> Expect.all
                                [ col "status:review" >> Query.has [ text "Nothing here." ]
                                , Page.view >> Query.fromHtml >> Query.find [ id "av-board-said", class "is-loud" ] >> Query.has [ text "Doc 1", text " was not moved. Lost the connection. Try again." ]
                                ]
                    ]
                    ()
        , test "each card has its Move to; the page takes a drag only when it carries files" <|
            \_ ->
                let
                    over types =
                        withBoard
                            |> Page.view
                            |> Query.fromHtml
                            |> Query.find [ class "av-pane" ]
                            |> Event.simulate (Event.custom "dragover" (Enc.object [ ( "dataTransfer", Enc.object [ ( "types", Enc.list Enc.string types ) ] ) ]))
                in
                Expect.all
                    [ \_ -> withBoard |> Page.view |> Query.fromHtml |> Query.find [ id "av-move-doc-1" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Move Doc 1 to") ]
                    , \_ -> over [ "Files" ] |> Event.expect (DragOver True)
                    , \_ -> over [ "text/uri-list", "text/html" ] |> Event.toResult |> Expect.err
                    ]
                    ()
        , test "the list layout of the same view shows no board" <|
            \_ ->
                start (DocView "work-board" (Just False))
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.findAll [ id "av-board" ]
                    |> Query.count (Expect.equal 0)
        ]


form : Test
form =
    describe "the settings"
        [ test "a view's form: its name, Board only while it groups, Save view, Delete" <|
            \_ ->
                start (ViewEdit "work-board")
                    |> step (DocsMsg (Docs.ViewsMsg (V.GotViews (Ok ( [ workBoard ], Just 16 )))))
                    |> Page.view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ id "av-view-name" ] >> Query.has [ attribute (Html.Attributes.value "Work board") ]
                        , Query.has [ text "Board", text "Save view" ]
                        , Query.find [ id "av-view-delete" ] >> Query.has [ text "Delete this view" ]
                        ]
        , test "on a direct load of a new view, a name typed before the views and the tags arrive stays" <|
            \_ ->
                Page.init config (Route.Docs ViewNew)
                    |> Tuple.first
                    |> step (Tick (Time.millisToPosix 1795000000000))
                    |> step (GotListing (Ok { role = "member", me = "u-bo", shortcuts = [], threads = [], more = Nothing, people = [] }))
                    |> step (DocsMsg (Docs.ViewsMsg (V.Name "My board")))
                    |> step (DocsMsg (Docs.ViewsMsg (V.GotViews (Ok ( [ workBoard ], Just 16 )))))
                    |> step (DocsMsg (Docs.GotTags (Ok [ { slug = "status:todo", description = "Not started.", color = "grey", position = Just 1, count = 0 } ])))
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.find [ id "av-view-name" ]
                    |> Query.has [ attribute (Html.Attributes.value "My board") ]
        , test "grouping by nothing leaves List alone" <|
            \_ ->
                start (ViewEdit "work-board")
                    |> step (DocsMsg (Docs.ViewsMsg (V.GotViews (Ok ( [ workBoard ], Just 16 )))))
                    |> step (DocsMsg (Docs.ViewsMsg (V.GroupBy Nothing)))
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.find [ id "av-view-form" ]
                    |> Query.findAll [ text "Board" ]
                    |> Query.count (Expect.equal 0)
        , test "a query's page has a quiet Delete that asks why" <|
            \_ ->
                start (QueryPage "by-day")
                    |> step (DocsMsg (Docs.QueriesMsg (Q.GotQuery "by-day" (Ok { name = "by-day", description = "d", sql = "SELECT 1", version = 1, latest = 1, deleted = False, why = "w", by = { kind = "user", name = "Ann", role = Nothing, for = Nothing }, atMs = 0, connection = "app", connectionGone = False }))))
                    |> step (DocsMsg (Docs.QueriesMsg (Q.AskDelete True)))
                    |> step (DocsMsg (Docs.QueriesMsg (Q.Delete "by-day")))
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.has [ text "Say why, in a line: it is kept in the query's history." ]
        ]
