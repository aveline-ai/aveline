module SidebarTest exposing (suite)

{-| The workspace's sidebar (decision 14): a view over the ONE sections
list. Which rows it draws, per the reader's role and per what the build
ships; the row an address lights; what a row counts; collapsed, a tip
names each icon; and the frame's own state (the phone's drawer, the
collapse), message by message.
-}

import Expect
import Html
import Html.Attributes
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, text)
import Ui.Chrome as Chrome
import Ui.Sidebar as Sidebar
import Workspace.Route as Route
import Workspace.Sections as Sections exposing (Section(..))


config : { owner : Bool, shown : List Section, at : Route.Route, collapsed : Bool } -> Sidebar.Config Section
config c =
    { pageBase = "/w/acme"
    , entries = Sections.forReader c.shown c.owner
    , active = Sections.activeFor c.at
    , count = Sidebar.counts { unread = 3, live = Just "v12" }
    , nested = always []
    , collapsed = c.collapsed
    , onPick = identity
    , switcher = Html.text ""
    , account = Html.text ""
    }


keys : { top : List Sidebar.Row, foot : List Sidebar.Row } -> ( List String, List String )
keys groups =
    ( List.map (.entry >> .key) groups.top, List.map (.entry >> .key) groups.foot )


base : { owner : Bool, shown : List Section, at : Route.Route, collapsed : Bool }
base =
    { owner = True, shown = Sections.shipped, at = Route.Inbox, collapsed = False }


suite : Test
suite =
    describe "the sidebar"
        [ describe "which rows, from the one list"
            [ test "an owner, this build: Chat and Releases, Connect agent at the foot" <|
                \_ -> Sidebar.rows (config base) |> keys |> Expect.equal ( [ "inbox", "releases" ], [ "connect" ] )
            , test "a member, this build: Chat and Releases, nothing at the foot" <|
                \_ -> Sidebar.rows (config { base | owner = False }) |> keys |> Expect.equal ( [ "inbox", "releases" ], [] )
            , test "every section shipped: Docs and Queries join the top, My agent the foot" <|
                \_ -> Sidebar.rows (config { base | shown = Sections.all }) |> keys |> Expect.equal ( [ "inbox", "releases", "docs", "queries" ], [ "agent", "connect" ] )
            , test "a member with every section shipped: no Connect agent" <|
                \_ -> Sidebar.rows (config { base | shown = Sections.all, owner = False }) |> keys |> Expect.equal ( [ "inbox", "releases", "docs", "queries" ], [ "agent" ] )
            , test "a section not shipped is not drawn" <|
                \_ -> Sidebar.rows (config { base | shown = [ Chat ] }) |> keys |> Expect.equal ( [ "inbox" ], [] )
            ]
        , describe "the row an address lights"
            [ test "each address its section" <|
                \_ ->
                    [ Route.Inbox, Route.Thread 7, Route.Releases, Route.Release "v1", Route.Connect, Route.MyAgent, Route.Docs Route.DocList, Route.Docs (Route.DocPage "x"), Route.Docs Route.QueryList ]
                        |> List.map Sections.activeFor
                        |> Expect.equal [ Chat, Chat, Releases, Releases, Connect, MyAgent, Docs, Docs, Queries ]
            , test "one row lit, the thread's under Chat" <|
                \_ ->
                    Sidebar.rows (config { base | at = Route.Thread 7 })
                        |> .top
                        |> List.filter .active
                        |> List.map (.entry >> .key)
                        |> Expect.equal [ "inbox" ]
            , test "drawn: the lit row says so" <|
                \_ ->
                    Sidebar.view (config { base | at = Route.Releases })
                        |> Query.fromHtml
                        |> Query.find [ id "side-releases" ]
                        |> Query.has [ class "is-on", attribute (Html.Attributes.attribute "aria-current" "page") ]
            ]
        , describe "what a row counts"
            [ test "Chat its unread threads, Releases the live version, nothing else" <|
                \_ ->
                    List.map (Sidebar.counts { unread = 3, live = Just "v12" }) [ Chat, Releases, Docs, Connect ]
                        |> Expect.equal [ Just "3", Just "v12", Nothing, Nothing ]
            , test "nothing unread: no count; past nine: 9+" <|
                \_ ->
                    [ Sidebar.counts { unread = 0, live = Nothing } Chat, Sidebar.counts { unread = 12, live = Nothing } Chat ]
                        |> Expect.equal [ Nothing, Just "9+" ]
            , test "the count's room is drawn when it is empty, so the label never moves" <|
                \_ ->
                    Sidebar.view (config base)
                        |> Query.fromHtml
                        |> Query.find [ id "side-releases-count" ]
                        |> Query.has [ text "v12" ]
            ]
        , describe "collapsed"
            [ test "each row names itself in a tip" <|
                \_ ->
                    Sidebar.view (config { base | collapsed = True })
                        |> Query.fromHtml
                        |> Query.find [ id "side-inbox" ]
                        |> Query.has [ attribute (Html.Attributes.attribute "data-tip" "Chat") ]
            , test "expanded, no tips (the label is there)" <|
                \_ ->
                    Sidebar.view (config base)
                        |> Query.fromHtml
                        |> Query.find [ id "side-inbox" ]
                        |> Query.hasNot [ attribute (Html.Attributes.attribute "data-tip" "Chat") ]
            ]
        , describe "the frame's state (Ui.Chrome)"
            [ test "the drawer opens with focus on the switcher; Escape closes it and gives focus back to the menu button" <|
                \_ ->
                    let
                        ( opened, onOpen ) =
                            Chrome.update Chrome.OpenDrawer (Chrome.init False)

                        ( closed, onClose ) =
                            Chrome.update Chrome.PressedEscape opened
                    in
                    ( ( opened.drawer, onOpen ), ( closed.drawer, onClose ) )
                        |> Expect.equal ( ( True, Chrome.FocusOn "workspace-button" ), ( False, Chrome.FocusOn "nav-open" ) )
            , test "a tap beside it closes it too" <|
                \_ ->
                    Chrome.update Chrome.OpenDrawer (Chrome.init False)
                        |> Tuple.first
                        |> Chrome.update Chrome.CloseDrawer
                        |> Tuple.mapFirst .drawer
                        |> Expect.equal ( False, Chrome.FocusOn "nav-open" )
            , test "choosing a section, or any move, closes it" <|
                \_ ->
                    let
                        open =
                            Chrome.update Chrome.OpenDrawer (Chrome.init False) |> Tuple.first
                    in
                    [ Chrome.update Chrome.Picked open, Chrome.update Chrome.Navigated open ]
                        |> List.map (Tuple.mapFirst .drawer)
                        |> Expect.equal [ ( False, Chrome.NoEffect ), ( False, Chrome.NoEffect ) ]
            , test "Escape with the drawer shut changes nothing" <|
                \_ -> Chrome.update Chrome.PressedEscape (Chrome.init True) |> Expect.equal ( Chrome.init True, Chrome.NoEffect )
            , test "the collapse flips and is remembered, both ways" <|
                \_ ->
                    let
                        ( once, first ) =
                            Chrome.update Chrome.ToggledCollapse (Chrome.init False)

                        ( twice, second ) =
                            Chrome.update Chrome.ToggledCollapse once
                    in
                    ( ( once.collapsed, first ), ( twice.collapsed, second ) )
                        |> Expect.equal ( ( True, Chrome.Remember True ), ( False, Chrome.Remember False ) )
            , test "the browser's memory is where it starts" <|
                \_ -> [ Chrome.init True, Chrome.init False ] |> List.map .collapsed |> Expect.equal [ True, False ]
            ]
        ]
