module Workspace.Config exposing (Config, Reader, defaults, deployerDefault, roleWord)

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
  - `agentSetup`: what the "My agent" panel tells a reader to do with a
    new token: the file it goes in (`envFile`), the line's name
    (`tokenName`) and the command (`command`).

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
    , origin : String
    , reader : Reader
    , deployerName : String
    , sections : List Section
    , ownerName : Maybe String
    , agentSetup : { envFile : String, tokenName : String, command : String }
    }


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
    , origin = "http://localhost"
    , reader = { name = "", role = Member }
    , deployerName = deployerDefault
    , sections = Sections.all
    , ownerName = Nothing
    , agentSetup = { envFile = "~/.config/aveline/agent.env", tokenName = "AVELINE_AGENT_TOKEN", command = "bin/workshop" }
    }
