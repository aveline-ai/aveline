module Workspace.Sections exposing (Entry, Section(..), activeFor, all, allows, entries, isShown, label, shipped, visible)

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
  - `Team`: the workspace's members (`Workspace.Team`).
  - `Skills`: the skills the project's repository holds, sent up by the
    workspace's deployer, read only (`Workspace.Skills`).
  - `MyAgent`: "My agent", a builder's own agent. No entry: it is a panel
    of the workspace's settings (`Workspace.Settings`), and its address
    (the bell's agent events link there) shows the settings.

The workspace's settings (`<base>/settings`) are no section: the account
menu reaches them. A section not shown has no entry and no address: the
host draws its unknown page there (`allows`). Telegram (not wanted) is
not here at all.

-}

import Workspace.Route as Route exposing (Route)


type Section
    = Chat
    | Releases
    | Docs
    | Queries
    | Team
    | Skills
    | Search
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
    , { section = Team, key = "team", label = "Team", route = Route.Team, icon = "users" }
    , { section = Skills, key = "skills", label = "Skills", route = Route.Skills, icon = "sparkles" }
    , { section = Search, key = "search", label = "Search", route = Route.Search "", icon = "magnifying-glass" }
    ]


{-| What this build shows: Chat, Releases, Docs, Queries, Team and
Skills; and "My agent", which lives in the settings (its address shows
them).
-}
shipped : List Section
shipped =
    [ Chat, Releases, Docs, Queries, Team, Skills, Search, MyAgent ]


{-| Every section there is (the tests draw the page with all of them).
-}
all : List Section
all =
    [ Chat, Releases, Docs, Queries, Team, Skills, Search, MyAgent ]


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

        Route.Team ->
            Just Team

        Route.TeamMember _ ->
            Just Team

        Route.Skills ->
            Just Skills

        Route.Skill _ ->
            Just Skills

        Route.Search _ ->
            Just Search

        Route.Docs at ->
            if isQuery at then
                Just Queries

            else
                Just Docs


{-| What an address is called in the tab's title (`Route.title`): its
section's label, whatever is open in it (a thread, a doc, a query, a
skill: the title never names it). The settings, and "My agent" (a panel of
theirs), are no section and say "Settings".
-}
label : Route -> String
label route =
    case activeFor route of
        Just section ->
            entries
                |> List.filter (\e -> e.section == section)
                |> List.head
                |> Maybe.map .label
                |> Maybe.withDefault "Settings"

        Nothing ->
            "Settings"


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

        Route.Team ->
            isShown shown Team

        Route.TeamMember _ ->
            isShown shown Team

        Route.Skills ->
            isShown shown Skills

        Route.Skill _ ->
            isShown shown Skills

        Route.Search _ ->
            isShown shown Search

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
