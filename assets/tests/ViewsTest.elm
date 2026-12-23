module ViewsTest exposing (suite)

{-| Saved views and the board (docs/client.md, "Views"): the addresses
with their query, the rail's title, the board's columns and their states,
the settings form, and Delete on a query's page.
-}

import Dict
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
import Workspace.Follow as Follow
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
        |> step (GotListing 0 (Ok { role = "member", me = "u-bo", shortcuts = [], records = [], threads = [], more = Nothing, people = [] }))
        |> step (DocsMsg (Docs.ViewsMsg (V.GotViews (Ok { views = [ workBoard ], total = Just 16, pins = { at = 0, found = [] } }))))


card : Int -> Board.Card
card i =
    { slug = "doc-" ++ String.fromInt i, title = "Doc " ++ String.fromInt i, tags = [ "status:todo", "area:ci" ], by = "Ann" }


withBoard : Page.Model
withBoard =
    boardOf Nothing


{-| Docs 1 and 2 to do (and more, or not), nothing in review.
-}
boardOf : Maybe String -> Page.Model
boardOf more =
    start (DocView "work-board" Nothing)
        |> step
            (DocsMsg
                (Docs.ViewsMsg
                    (V.GotBoard "work-board"
                        (Ok
                            { slug = "work-board"
                            , columns =
                                [ { tag = "status:todo", count = 2, docs = [ card 1, card 2 ], more = more }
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
        , test "a page asked for before a move is asked again after it, so no card is skipped; the one asked after is taken" <|
            \_ ->
                let
                    views msg =
                        step (DocsMsg (Docs.ViewsMsg msg))

                    first =
                        Maybe.map (.views >> .desk >> .turn) (boardOf Nothing).docs |> Maybe.withDefault 0

                    -- Asked after this many answers.
                    page n =
                        views (V.GotPage "work-board" "status:todo" (first + n) (Ok ( [ card 8 ], Nothing )))

                    asked =
                        boardOf (Just "1") |> views (V.ShowAll "status:todo")

                    dropped =
                        asked |> views (V.Hand (Board.Press "doc-1")) |> views (V.Hand Board.Lift) |> views (V.Hand (Board.Over (Just "status:review"))) |> views (V.Hand Board.Drop)

                    answered =
                        dropped |> page 0 |> views (V.Moved "doc-1" (Ok ( card 1, 2 )))

                    asking m =
                        m.docs |> Maybe.andThen (.views >> .paging >> Dict.get "status:todo")

                    has n =
                        Page.view >> Query.fromHtml >> Query.findAll [ id "av-move-doc-8" ] >> Query.count (Expect.equal n)
                in
                Expect.all
                    [ \_ -> asked |> page 0 |> has 1
                    , \_ -> dropped |> page 0 |> has 0
                    , \_ -> answered |> has 0
                    , \_ -> answered |> page 1 |> has 1
                    , \_ -> dropped |> views (V.Moved "doc-1" (Ok ( card 1, 2 ))) |> page 0 |> has 0

                    -- Asked again once the move is answered, not while it is out.
                    , \_ -> dropped |> page 0 |> asking |> Expect.equal (Just False)
                    , \_ -> answered |> asking |> Expect.equal (Just True)

                    -- Taken once; another board's, or one nobody waits for, is not.
                    , \_ -> boardOf (Just "1") |> page 0 |> has 0
                    , \_ -> asked |> views (V.GotPage "another" "status:todo" first (Ok ( [ card 8 ], Nothing ))) |> has 0
                    ]
                    ()
        , test "a menu's move that fails takes the focus back with it, but not out of another card's menu" <|
            \_ ->
                let
                    views msg =
                        step (DocsMsg (Docs.ViewsMsg msg))

                    box =
                        { scene = { width = 1280, height = 800 }, viewport = { x = 0, y = 0, width = 1280, height = 800 }, element = { x = 100, y = 100, width = 32, height = 32 } }

                    menuOf slug =
                        views (V.MoveAt slug (Ok ( box, { scene = box.scene, viewport = box.viewport } )))

                    sent =
                        boardOf Nothing |> menuOf "doc-1" |> views (V.MoveTo "status:review")

                    failed =
                        views (V.Moved "doc-1" (Err Api.NetworkError))

                    focus value =
                        Page.view >> Query.fromHtml >> Query.find [ id "av-board" ] >> Query.has [ attribute (Html.Attributes.attribute "data-focus" value) ]
                in
                Expect.all
                    [ \_ -> sent |> focus "1 doc-1"
                    , \_ -> sent |> failed |> focus "2 doc-1"
                    , \_ -> sent |> menuOf "doc-2" |> failed |> focus "1 doc-1"
                    , \_ -> sent |> failed |> views (V.CloseSaid True) |> focus "3 doc-1"
                    , \_ -> sent |> failed |> views (V.CloseSaid False) |> focus "2 doc-1"
                    ]
                    ()
        , test "the line about a move goes with its board; a move that fails after it is left is said on the next; the tab is guarded until it is answered" <|
            \_ ->
                let
                    views msg =
                        step (DocsMsg (Docs.ViewsMsg msg))

                    open route =
                        Page.open (Route.Docs route) >> Tuple.first

                    sent =
                        boardOf Nothing |> views (V.Hand (Board.Press "doc-1")) |> views (V.Hand Board.Lift) |> views (V.Hand (Board.Over (Just "status:review"))) |> views (V.Hand Board.Drop)

                    failed =
                        views (V.Moved "doc-1" (Err Api.NetworkError))

                    back =
                        open (DocView "work-board" Nothing)

                    loud n =
                        Page.view >> Query.fromHtml >> Query.findAll [ class "av-board-said", class "is-loud" ] >> Query.count (Expect.equal n)

                    guarded m =
                        Maybe.map Docs.unsaved m.docs
                in
                Expect.all
                    [ \_ -> sent |> failed |> loud 1
                    , \_ -> sent |> failed |> open (DocPage "doc-2") |> back |> loud 0
                    , \_ -> sent |> open (DocPage "doc-2") |> failed |> back |> loud 1
                    , \_ -> sent |> guarded |> Expect.equal (Just True)
                    , \_ -> sent |> failed |> guarded |> Expect.equal (Just False)
                    ]
                    ()
        , test "each card has its Move to; a dragged file is taken where a message is written, and nowhere else" <|
            \_ ->
                let
                    over types model =
                        model
                            |> Page.view
                            |> Query.fromHtml
                            |> Query.find [ class "av-pane" ]
                            |> Event.simulate (Event.custom "dragover" (Enc.object [ ( "dataTransfer", Enc.object [ ( "types", Enc.list Enc.string types ) ] ) ]))

                    at_ route =
                        withBoard |> Page.open route |> Tuple.first

                    refuses model =
                        over [ "Files" ] model |> Event.toResult |> Expect.err
                in
                Expect.all
                    [ \_ -> withBoard |> Page.view |> Query.fromHtml |> Query.find [ id "av-move-doc-1" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Move Doc 1 to") ]
                    , \_ -> at_ (Route.Thread 5) |> over [ "Files" ] |> Event.expect (DragOver True)
                    , \_ -> at_ Route.Inbox |> step NewThread |> over [ "Files" ] |> Event.expect (DragOver True)
                    , \_ -> at_ (Route.Thread 5) |> over [ "text/uri-list", "text/html" ] |> Event.toResult |> Expect.err
                    , \_ -> withBoard |> refuses
                    , \_ -> at_ Route.Inbox |> refuses
                    , \_ -> at_ (Route.Docs (DocEdit "doc-1")) |> refuses
                    , \_ -> at_ (Route.Thread 5) |> step (DragOver True) |> .dragging |> Expect.equal True
                    , \_ -> at_ (Route.Thread 5) |> step (DragOver True) |> Page.open Route.Inbox |> Tuple.first |> .dragging |> Expect.equal False
                    , \_ -> at_ Route.Releases |> refuses
                    , \_ -> at_ Route.Settings |> refuses
                    ]
                    ()
        , test "what others write: the board is asked for again, held while anything is going on at it" <|
            \_ ->
                let
                    views msg =
                        step (DocsMsg (Docs.ViewsMsg msg))

                    lobby kind more =
                        step (Incoming (Enc.object [ ( "type", Enc.string "activity" ), ( "payload", Enc.object (( "kind", Enc.string kind ) :: more) ) ]))

                    wrote slug version =
                        lobby "doc" [ ( "slug", Enc.string slug ), ( "version", Enc.int version ) ]

                    says type_ payload =
                        step (Incoming (Enc.object [ ( "type", Enc.string type_ ), ( "payload", payload ) ]))

                    joined =
                        says "lobby" (Enc.object [])

                    due model =
                        views (V.Due (the (.follow >> .turn) model |> Maybe.withDefault 0)) model

                    phase =
                        the (.follow >> .phase)

                    pending =
                        the (.follow >> .other)

                    to route =
                        Page.open route >> Tuple.first

                    noBoard =
                        views (V.GotBoard "work-board" (Err Api.NetworkError))

                    onBoard =
                        Route.Docs (DocView "work-board" Nothing)

                    the f model =
                        model.docs |> Maybe.map (.views >> f)

                    desk f =
                        the (.desk >> f)

                    -- Asked for now, or to be once it can.
                    state =
                        desk (\d -> ( d.asking, d.stale ))

                    asked =
                        Expect.equal (Just ( True, False ))

                    held =
                        Expect.equal (Just ( False, True ))

                    none =
                        Expect.equal (Just ( False, False ))

                    answer layout model =
                        views (V.BoardAgain "work-board" (desk .turn model |> Maybe.withDefault 0) (Ok layout)) model

                    -- Doc 1 in review, by someone else.
                    theirs =
                        { slug = "work-board"
                        , columns =
                            [ { tag = "status:todo", count = 1, docs = [ card 2 ], more = Nothing }
                            , { tag = "status:review", count = 1, docs = [ card 1 ], more = Nothing }
                            ]
                        , inScope = 2
                        }

                    in_ tag model =
                        model |> Page.view |> Query.fromHtml |> Query.find [ id ("av-board-col-" ++ tag) ] |> Query.has [ text "Doc 1" ]

                    press =
                        views (V.Hand (Board.Press "doc-1"))

                    lifted =
                        press >> views (V.Hand Board.Lift)

                    moved =
                        lifted >> views (V.Hand (Board.Over (Just "status:review"))) >> views (V.Hand Board.Drop)

                    box =
                        { x = 0, y = 0, width = 800, height = 600 }

                    menuUp =
                        views (V.MoveAt "doc-2" (Ok ( { scene = { width = 800, height = 600 }, viewport = box, element = box }, { scene = { width = 800, height = 600 }, viewport = box } )))

                    again name =
                        views (V.GotViews (Ok { views = [ { workBoard | name = name, sort = "title" } ], total = Just 16, pins = { at = 0, found = [] } }))

                    name_ =
                        the (\v -> V.current v "work-board" |> Maybe.map .name) >> Maybe.withDefault Nothing
                in
                Expect.all
                    [ \_ -> withBoard |> wrote "doc-1" 2 |> state |> none
                    , \_ -> withBoard |> wrote "doc-1" 2 |> due |> state |> asked
                    , \_ -> withBoard |> lobby "docs" [] |> due |> state |> asked
                    , \_ -> withBoard |> joined |> due |> state |> asked
                    , \_ -> withBoard |> wrote "doc-1" 2 |> due |> answer theirs |> Expect.all [ in_ "status:review", state >> none ]

                    -- Under the hand, a menu, a move: after it.
                    , \_ -> withBoard |> wrote "doc-1" 2 |> press |> due |> state |> held
                    , \_ -> withBoard |> wrote "doc-1" 2 |> lifted |> due |> state |> held
                    , \_ -> withBoard |> wrote "doc-1" 2 |> lifted |> due |> views (V.Hand Board.Cancel) |> state |> asked
                    , \_ -> withBoard |> wrote "doc-1" 2 |> menuUp |> due |> state |> held
                    , \_ -> withBoard |> wrote "doc-1" 2 |> menuUp |> due |> views V.CloseMove |> state |> asked
                    , \_ -> withBoard |> wrote "doc-9" 2 |> moved |> due |> state |> held
                    , \_ -> withBoard |> wrote "doc-9" 2 |> moved |> due |> views (V.Moved "doc-1" (Ok ( card 1, 2 ))) |> state |> asked

                    -- Lifted after it was asked for: the answer is not drawn.
                    , \_ -> withBoard |> wrote "doc-1" 2 |> due |> lifted |> answer theirs |> Expect.all [ in_ "status:todo", state >> held ]

                    -- One's own move is on the board already.
                    , \_ -> withBoard |> moved |> wrote "doc-1" 2 |> views (V.Moved "doc-1" (Ok ( card 1, 2 ))) |> due |> state |> none
                    , \_ -> withBoard |> moved |> wrote "doc-1" 3 |> views (V.Moved "doc-1" (Ok ( card 1, 2 ))) |> due |> state |> asked

                    -- One at a time, and one that fails is over.
                    , \_ -> withBoard |> wrote "doc-1" 2 |> due |> wrote "doc-1" 3 |> due |> state |> asked
                    , \_ -> withBoard |> wrote "doc-1" 2 |> due |> wrote "doc-1" 3 |> due |> answer theirs |> due |> state |> asked
                    , \_ -> withBoard |> wrote "doc-1" 2 |> due |> views (V.BoardAgain "work-board" 0 (Err Api.NetworkError)) |> Expect.all [ state >> none, in_ "status:todo" ]

                    -- Before the first board is here: after it.
                    , \_ -> start (DocView "work-board" Nothing) |> wrote "doc-1" 2 |> due |> views (V.GotBoard "work-board" (Ok theirs)) |> due |> state |> asked

                    -- Joined for the first time while the board is on its way:
                    -- that board once more when it is here, and no views or
                    -- tags; before the board is asked for, nothing more.
                    , \_ -> start (DocView "work-board" Nothing) |> joined |> views (V.GotBoard "work-board" (Ok theirs)) |> due |> Expect.all [ state >> asked, the .later >> Expect.equal (Just False), pending >> Expect.equal (Just False) ]
                    , \_ -> start (DocView "work-board" Nothing) |> joined |> due |> views (V.GotBoard "work-board" (Ok theirs)) |> due |> Expect.all [ state >> asked, the .later >> Expect.equal (Just False) ]
                    , \_ -> start (DocView "work-board" Nothing) |> joined |> views (V.GotBoard "work-board" (Ok theirs)) |> due |> answer theirs |> due |> state |> none
                    , \_ -> Page.init config onBoard |> Tuple.first |> joined |> again "Work board" |> views (V.GotBoard "work-board" (Ok theirs)) |> Expect.all [ state >> none, phase >> Expect.equal (Just Follow.Quiet) ]

                    -- The view changed: the board stays up, asked for again;
                    -- under the hand, the view as it was stays too.
                    , \_ -> withBoard |> again "Renamed" |> Expect.all [ state >> asked, name_ >> Expect.equal (Just "Renamed"), in_ "status:todo" ]
                    , \_ -> withBoard |> lifted |> again "Renamed" |> Expect.all [ name_ >> Expect.equal (Just "Work board"), the .later >> Expect.equal (Just True) ]
                    , \_ -> withBoard |> lifted |> again "Renamed" |> views (V.Hand Board.Cancel) |> the .later |> Expect.equal (Just False)

                    -- An ask that fails is made again, and again; a first
                    -- board that failed too, and the views.
                    , \_ -> withBoard |> joined |> due |> views (V.BoardAgain "work-board" 0 (Err Api.NetworkError)) |> due |> state |> asked
                    , \_ -> withBoard |> joined |> due |> views (V.BoardAgain "work-board" 0 (Err Api.NetworkError)) |> due |> the (.follow >> .fails) |> Expect.equal (Just 1)
                    , \_ -> start (DocView "work-board" Nothing) |> noBoard |> phase |> Expect.equal (Just Follow.Resting)
                    , \_ -> start (DocView "work-board" Nothing) |> noBoard |> due |> state |> asked
                    , \_ -> start (DocView "work-board" Nothing) |> noBoard |> due |> views (V.GotBoard "work-board" (Ok theirs)) |> Expect.all [ in_ "status:review", state >> none ]
                    , \_ -> start (DocView "work-board" Nothing) |> noBoard |> due |> noBoard |> due |> the (.follow >> .fails) |> Expect.equal (Just 2)
                    , \_ -> withBoard |> views (V.GotViews (Err Api.NetworkError)) |> due |> state |> asked

                    -- Asked as far as it is shown; a page that came since it
                    -- was asked for is not undone.
                    , \_ -> withBoard |> the V.rowsOf |> Expect.equal (Just "")
                    , \_ -> withBoard |> joined |> due |> answer { theirs | columns = [ { tag = "status:todo", count = 21, docs = List.map card (List.range 1 21), more = Nothing } ] } |> the V.rowsOf |> Expect.equal (Just "&rows=status%3Atodo%3A70")
                    , \_ ->
                        boardOf (Just "2")
                            |> joined
                            |> due
                            |> views (V.ShowAll "status:todo")
                            |> views (V.GotPage "work-board" "status:todo" (desk .turn (boardOf (Just "2")) |> Maybe.withDefault 0) (Ok ( [ card 3 ], Nothing )))
                            |> Expect.all [ desk .turn >> Expect.notEqual (desk .turn (boardOf (Just "2"))), Page.view >> Query.fromHtml >> Query.has [ text "Doc 3" ] ]

                    -- Nobody sees it: in a tab behind another from the start,
                    -- or with the Chat open. It is asked for when somebody does.
                    , \_ -> withBoard |> says "visible" (Enc.bool False) |> joined |> Expect.all [ phase >> Expect.equal (Just Follow.Quiet), pending >> Expect.equal (Just True) ]
                    , \_ -> withBoard |> says "visible" (Enc.bool False) |> joined |> says "visible" (Enc.bool True) |> phase |> Expect.equal (Just Follow.Gathering)
                    , \_ -> withBoard |> to Route.Inbox |> lobby "docs" [] |> phase |> Expect.equal (Just Follow.Quiet)

                    -- A view changed while a doc is read: the views are asked
                    -- again with the next address.
                    , \_ -> withBoard |> to (Route.Docs (DocPage "doc-1")) |> lobby "docs" [] |> Expect.all [ phase >> Expect.equal (Just Follow.Quiet), pending >> Expect.equal (Just True) ]
                    , \_ -> withBoard |> to (Route.Docs (DocPage "doc-1")) |> lobby "docs" [] |> to onBoard |> pending |> Expect.equal (Just False)

                    -- No board up, nothing to follow; the list behind one is
                    -- asked for when it is back.
                    , \_ -> start DocList |> wrote "doc-1" 2 |> the (.follow >> .phase) |> Expect.equal (Just Follow.Quiet)
                    , \_ -> withBoard |> wrote "doc-1" 2 |> .docs |> Maybe.map .old |> Expect.equal (Just True)
                    , \_ -> withBoard |> wrote "doc-1" 2 |> Page.open (Route.Docs (DocPage "doc-1")) |> Tuple.first |> .docs |> Maybe.map .old |> Expect.equal (Just False)
                    ]
                    ()
        , test "a view's order is said on its board and its list, unless it is the newest first" <|
            \_ ->
                let
                    shown sort layout =
                        start (DocView "work-board" (Just layout))
                            |> step (DocsMsg (Docs.ViewsMsg (V.GotViews (Ok { views = [ { workBoard | sort = sort } ], total = Just 16, pins = { at = 0, found = [] } }))))
                            |> Page.view
                            |> Query.fromHtml

                    line sort =
                        shown sort True |> Query.find [ class "av-board-line" ]

                    said sort =
                        shown sort False |> Query.find [ id "av-on" ]
                in
                Expect.all
                    [ \_ -> line "oldest" |> Query.has [ text "Grouped by status, oldest first" ]
                    , \_ -> line "title" |> Query.has [ text "Grouped by status, by title" ]
                    , \_ -> line "recent" |> Query.hasNot [ text "Grouped by status," ]
                    , \_ -> said "oldest" |> Query.has [ text "oldest first" ]
                    , \_ -> said "title" |> Query.has [ text "by title" ]
                    , \_ -> said "recent" |> Query.hasNot [ text "first" ]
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
                    |> step (DocsMsg (Docs.ViewsMsg (V.GotViews (Ok { views = [ workBoard ], total = Just 16, pins = { at = 0, found = [] } }))))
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
                    |> step (GotListing 0 (Ok { role = "member", me = "u-bo", shortcuts = [], records = [], threads = [], more = Nothing, people = [] }))
                    |> step (DocsMsg (Docs.ViewsMsg (V.Name "My board")))
                    |> step (DocsMsg (Docs.ViewsMsg (V.GotViews (Ok { views = [ workBoard ], total = Just 16, pins = { at = 0, found = [] } }))))
                    |> step (DocsMsg (Docs.GotTags (Ok [ { slug = "status:todo", description = "Not started.", color = "grey", position = Just 1, count = 0 } ])))
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.find [ id "av-view-name" ]
                    |> Query.has [ attribute (Html.Attributes.value "My board") ]
        , test "grouping by nothing leaves List alone" <|
            \_ ->
                start (ViewEdit "work-board")
                    |> step (DocsMsg (Docs.ViewsMsg (V.GotViews (Ok { views = [ workBoard ], total = Just 16, pins = { at = 0, found = [] } }))))
                    |> step (DocsMsg (Docs.ViewsMsg (V.GroupBy Nothing)))
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.find [ id "av-view-form" ]
                    |> Query.findAll [ text "Board" ]
                    |> Query.count (Expect.equal 0)
        , test "a query's page has a quiet Delete that asks why" <|
            \_ ->
                start (QueryPage "by-day")
                    |> step (DocsMsg (Docs.QueriesMsg (Q.GotQuery "by-day" (Ok { name = "by-day", description = "d", sql = "SELECT 1", version = 1, latest = 1, deleted = False, why = "w", by = { kind = "user", id = Nothing, name = "Ann", role = Nothing, for = Nothing }, atMs = 0, connection = "app", connectionGone = False }))))
                    |> step (DocsMsg (Docs.QueriesMsg (Q.AskDelete True)))
                    |> step (DocsMsg (Docs.QueriesMsg (Q.Delete "by-day")))
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.has [ text "Say why, in a line: it is kept in the query's history." ]
        ]
