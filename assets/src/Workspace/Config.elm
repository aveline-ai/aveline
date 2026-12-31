module Workspace.Config exposing (Asked, Config, From, Reader, defaults, deployerDefault, from, ownerRole, roleOf, roleWord)

{-| What the shell tells a workspace's page: everything the page would
otherwise read from the shell's own session, routes and design.

  - `csrf`: the page's CSRF token, sent as `x-csrf-token` on every request.
    Hand the page a fresh one with `Workspace.Page.withConfig` whenever the
    shell learns it.

  - `csrfRefresh`: where a write refused as forged (403, code `csrf`) asks
    for the token the session has now (a GET answering `{"csrf": "..."}`),
    before it is sent once more. `Nothing`: no second try.

  - `apiBase`: the workspace's people's API (`/papi/workspaces/<slug>`, no
    trailing slash).

  - `pageBase`: the workspace's page (`/w/<slug>`): the list is
    `pageBase`, a thread `pageBase ++ "/t/:id"`, the releases
    `pageBase ++ "/releases"`.

  - `topicPrefix`: the workspace's socket topics (`w:<workspace id>`): the
    lobby is `<prefix>:lobby`, a thread `<prefix>:t:<id>`.

  - `slug`, `origin`: the workspace's slug and the instance's address
    (`https://host`), for the lines "Connect agent" shows.

  - `reader`: who is reading and their role in THIS workspace, as the
    shell knows it (the server's answers say it again, and win).

  - `deployerName`: what the workspace calls its deployer wherever the
    page names who wrote (a builder is always "<username>'s agent", the
    server's words).

  - `sections`: which sections are drawn (`Workspace.Sections`; the shell
    passes `Sections.shipped`).

  - `ownerName`: the owner's name, for a member's "Waiting for ..." under a
    card. Give it only while the workspace has exactly one owner.
    `Nothing`: "Waiting for an owner", which fits whatever the names.

  - `visit`: which page since the app began this is, a number of its own
    each time a workspace is come to. What a page asks for goes out under
    it (`from`), so an answer that comes after the reader has gone on to
    another workspace is not taken for that one's.

-}

import Workspace.Menu exposing (Role(..))
import Workspace.Sections as Sections exposing (Section)


type alias Config =
    { csrf : String
    , csrfRefresh : Maybe String
    , apiBase : String
    , pageBase : String
    , topicPrefix : String
    , slug : String

    -- The workspace's id and name, for its tile where it has no logo
    , workspaceId : String
    , workspaceName : String
    , origin : String
    , reader : Reader

    -- The reader's account id: what is kept on the device for them alone
    -- is kept under it (the recent searches).
    , readerId : String
    , deployerName : String
    , sections : List Section
    , ownerName : Maybe String
    , visit : Int

    -- A few random characters made once when the page loaded: what tells
    -- this tab's messages from another tab's (`Composer.ref`).
    , tab : String
    }


{-| When a change of the reader's photo was asked for: on which page, and what
that page had counted then (`Workspace.Since`).
-}
type alias Asked =
    { visit : Int, at : Int }


{-| Whose a message is: the page it was asked by, and its workspace.
-}
type alias From =
    { visit : Int, slug : String }


from : Config -> From
from config =
    { visit = config.visit, slug = config.slug }


{-| Who is reading: their username and their role in this workspace.
-}
type alias Reader =
    { name : String
    , role : Role
    }


{-| The deployer's name where a workspace has not chosen one.
-}
deployerDefault : String
deployerDefault =
    "the deployer"


{-| The owner's role (`Reader.role`).
-}
ownerRole : Role
ownerRole =
    Owner


{-| A role from the server's word for it.
-}
roleOf : String -> Role
roleOf word =
    if word == "owner" then
        Owner

    else
        Member


{-| A role as the server's answers spell it.
-}
roleWord : Role -> String
roleWord role =
    case role of
        Owner ->
            "owner"

        Member ->
            "member"


{-| The tests' config: no token, every section shown, the API at
`/papi/workspace` and the page at `/workspace`. The shell builds its own
(`Main.workspaceConfig`), with `Sections.shipped`.
-}
defaults : Config
defaults =
    { csrf = ""
    , csrfRefresh = Nothing
    , apiBase = "/papi/workspace"
    , pageBase = "/workspace"
    , topicPrefix = "w:test"
    , slug = "demo"
    , workspaceId = ""
    , workspaceName = ""
    , origin = "http://localhost"
    , reader = { name = "", role = Member }
    , readerId = ""
    , deployerName = deployerDefault
    , sections = Sections.all
    , ownerName = Nothing
    , visit = 0
    , tab = ""
    }
