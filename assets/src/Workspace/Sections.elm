module Workspace.Sections exposing (Entry, Group(..), Section(..), Who(..), activeFor, all, allows, entries, forReader, isShown, shipped, visible)

{-| A workspace's sections: the one data-driven list of what is drawn
(each its label, its address, its icon), which later parts of Aveline v2
flip on as their server lands, and which the shell's sidebar (decision
14, its own PR) will draw instead of today's section bar.

  - `Chat`: the threads with the agents (the Workshop's inbox; never
    called Inbox where a person reads). `/w/<slug>` opens it.
  - `Releases`: what shipped.
  - `Docs`: the docs, their tags and views (PR 4).
  - `Queries`: saved queries and charts, today a column of Docs (PR 6).
  - `MyAgent`: "My agent", a builder's own agent (PR 5).
  - `Connect`: "Connect agent": an owner mints or rotates the deployer's
    key (the gear in the section bar; an owner's alone).

A section not shown has no tab, no gear and no address: the host draws
its unknown page there (`allows`). Telegram (not wanted) and the library's
skills (later) are not here at all: they are gone from the page.

-}

import Workspace.Route as Route exposing (Route)


type Section
    = Chat
    | Releases
    | Docs
    | Queries
    | MyAgent
    | Connect


{-| A section as the sidebar draws it (`Ui.Sidebar`): `key` names its
row's id (`side-<key>`; the chat keeps the Workshop's `inbox`), `icon`
one of the sheet's (`av-ico-<icon>`), `group` the sidebar's top or its
foot, `who` whether every member sees it or an owner alone.
-}
type alias Entry =
    { section : Section
    , key : String
    , label : String
    , route : Route
    , icon : String
    , group : Group
    , who : Who
    }


{-| Where in the sidebar: the sections at its top, or its foot.
-}
type Group
    = Top
    | Foot


{-| Who sees a section's row: every member, or an owner alone.
-}
type Who
    = Everyone
    | Owners


{-| Every section, in the order they are drawn.
-}
entries : List Entry
entries =
    [ { section = Chat, key = "inbox", label = "Chat", route = Route.Inbox, icon = "chat-bubble-left-right", group = Top, who = Everyone }
    , { section = Releases, key = "releases", label = "Releases", route = Route.Releases, icon = "rocket-launch", group = Top, who = Everyone }
    , { section = Docs, key = "docs", label = "Docs", route = Route.Docs Route.DocList, icon = "document-text", group = Top, who = Everyone }
    , { section = Queries, key = "queries", label = "Queries", route = Route.Docs Route.QueryList, icon = "chart-bar", group = Top, who = Everyone }
    , { section = MyAgent, key = "agent", label = "My agent", route = Route.MyAgent, icon = "sparkles", group = Foot, who = Everyone }
    , { section = Connect, key = "connect", label = "Connect agent", route = Route.Connect, icon = "cog-6-tooth", group = Foot, who = Owners }
    ]


{-| What this build shows: Chat, Releases and Connect agent.
-}
shipped : List Section
shipped =
    [ Chat, Releases, Connect ]


{-| Every section there is (the tests draw the page with all of them).
-}
all : List Section
all =
    List.map .section entries


isShown : List Section -> Section -> Bool
isShown shown section =
    List.member section shown


{-| The entries these sections show, in order.
-}
visible : List Section -> List Entry
visible shown =
    List.filter (\e -> isShown shown e.section) entries


{-| The entries a reader sees with these sections shown: an owner every
one, a member those for everyone.
-}
forReader : List Section -> Bool -> List Entry
forReader shown owner =
    visible shown |> List.filter (\e -> owner || e.who == Everyone)


{-| The section an address is in: the sidebar's row it lights.
-}
activeFor : Route -> Section
activeFor route =
    case route of
        Route.Inbox ->
            Chat

        Route.Thread _ ->
            Chat

        Route.Releases ->
            Releases

        Route.Release _ ->
            Releases

        Route.MyAgent ->
            MyAgent

        Route.Connect ->
            Connect

        Route.Docs at ->
            if isQuery at then
                Queries

            else
                Docs


{-| Whether an address is one the page answers with these sections shown.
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

        Route.Connect ->
            isShown shown Connect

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
