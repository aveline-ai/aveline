module Workspace.Sections exposing (Section(..), all, allows, isShown, shipped)

{-| Which sections of a workspace's page are drawn: the one list a later
part of Aveline v2 flips on as its server lands.

The Inbox (and every thread) and Releases are always there. The rest:

  - `Docs`: the docs, their tags and views (PR 4).
  - `Queries`: saved queries and charts, a column of Docs (PR 6).
  - `MyAgent`: "My agent", the gear in the section bar (PR 5).

A section not shown has no tab, no gear and no address: the host draws
its unknown page there (`allows`). Telegram (not wanted) and the library's
skills (later) are not here at all: they are gone from the page.

-}

import Workspace.Route as Route exposing (Route)


type Section
    = Docs
    | Queries
    | MyAgent


{-| What this build shows: nothing beyond the Inbox and Releases yet.
-}
shipped : List Section
shipped =
    []


{-| Every section there is (the tests draw the page with all of them).
-}
all : List Section
all =
    [ Docs, Queries, MyAgent ]


isShown : List Section -> Section -> Bool
isShown shown section =
    List.member section shown


{-| Whether an address is one the page answers with these sections shown.
-}
allows : List Section -> Route -> Bool
allows shown route =
    case route of
        Route.Inbox ->
            True

        Route.Thread _ ->
            True

        Route.Releases ->
            True

        Route.Release _ ->
            True

        Route.MyAgent ->
            isShown shown MyAgent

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
