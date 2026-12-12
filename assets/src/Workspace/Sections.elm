module Workspace.Sections exposing (Entry, Section(..), activeFor, all, allows, entries, isShown, shipped, visible)

{-| A workspace's sections: the one data-driven list of the top-level
places in a workspace (each its label, its address, its icon), which later
parts of Aveline v2 flip on as their server lands. The shell draws it: the
top bar's entries on a wide screen (`Ui.Topbar`), the drawer's rows on a
phone (`Ui.Drawer`).

  - `Chat`: the threads with the agents (the Workshop's inbox; never
    called Inbox where a person reads). `/w/<slug>` opens it.
  - `Releases`: what shipped, a place of its own.
  - `Docs`: the docs, their tags and views.
  - `Queries`: saved queries and their runs (charts draw in docs and in
    the chat).
  - `MyAgent`: "My agent", a builder's own agent (PR 5). No entry: its
    place is to be a panel of the workspace's settings
    (`Workspace.Settings`); until then its address is shown or not here.

The workspace's settings (`<base>/settings`) are no section: the account
menu reaches them. A section not shown has no entry and no address: the
host draws its unknown page there (`allows`). Telegram (not wanted) and
the library's skills (later) are not here at all.

-}

import Workspace.Route as Route exposing (Route)


type Section
    = Chat
    | Releases
    | Docs
    | Queries
    | MyAgent


{-| A section as the shell draws it: `key` names its entry's id
(`nav-<key>`; the chat keeps the Workshop's `inbox`), `icon` one of the
sheet's (`av-ico-<icon>`).
-}
type alias Entry =
    { section : Section
    , key : String
    , label : String
    , route : Route
    , icon : String
    }


{-| Every section with an entry, in the order they are drawn.
-}
entries : List Entry
entries =
    [ { section = Chat, key = "inbox", label = "Chat", route = Route.Inbox, icon = "chat-bubble-left-right" }
    , { section = Releases, key = "releases", label = "Releases", route = Route.Releases, icon = "rocket-launch" }
    , { section = Docs, key = "docs", label = "Docs", route = Route.Docs Route.DocList, icon = "document-text" }
    , { section = Queries, key = "queries", label = "Queries", route = Route.Docs Route.QueryList, icon = "chart-bar" }
    ]


{-| What this build shows: Chat, Releases, Docs and Queries.
-}
shipped : List Section
shipped =
    [ Chat, Releases, Docs, Queries ]


{-| Every section there is (the tests draw the page with all of them).
-}
all : List Section
all =
    [ Chat, Releases, Docs, Queries, MyAgent ]


isShown : List Section -> Section -> Bool
isShown shown section =
    List.member section shown


{-| The entries these sections show, in order.
-}
visible : List Section -> List Entry
visible shown =
    List.filter (\e -> isShown shown e.section) entries


{-| The section an address is in: the entry it lights (the settings and
"My agent" light none).
-}
activeFor : Route -> Maybe Section
activeFor route =
    case route of
        Route.Inbox ->
            Just Chat

        Route.Thread _ ->
            Just Chat

        Route.Releases ->
            Just Releases

        Route.Release _ ->
            Just Releases

        Route.MyAgent ->
            Nothing

        Route.Settings ->
            Nothing

        Route.Docs at ->
            if isQuery at then
                Just Queries

            else
                Just Docs


{-| Whether an address is one the page answers with these sections shown.
The settings always are.
-}
allows : List Section -> Route -> Bool
allows shown route =
    case route of
        Route.Inbox ->
            isShown shown Chat

        Route.Thread _ ->
            isShown shown Chat

        Route.Releases ->
            isShown shown Releases

        Route.Release _ ->
            isShown shown Releases

        Route.MyAgent ->
            isShown shown MyAgent

        Route.Settings ->
            True

        Route.Docs at ->
            isShown shown Docs && (not (isQuery at) || isShown shown Queries)


isQuery : Route.DocsAt -> Bool
isQuery at =
    case at of
        Route.QueryList ->
            True

        Route.QueryNew ->
            True

        Route.QueryPage _ ->
            True

        Route.QueryEdit _ ->
            True

        Route.QueryHistory _ ->
            True

        _ ->
            False
