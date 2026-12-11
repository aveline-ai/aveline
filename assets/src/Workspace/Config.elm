module Workspace.Config exposing (Config, defaults)

{-| What the host app tells the Workspace: everything the page would
otherwise read from the host's own session, routes and design.

  - `csrf`: the page's CSRF token, sent as `x-csrf-token` on every request.
    Hand the page a fresh one with `Workspace.Page.withConfig` whenever the
    host learns it.
  - `csrfRefresh`: where a write refused as forged (403, code `csrf`) asks
    for the token the session has now (a GET answering `{"csrf": "..."}`),
    before it is sent once more. `Nothing`: no second try.
  - `apiBase`: the people's API (`/papi/workspace`, no trailing slash).
  - `pageBase`: the page's own address (`/workspace`): the list is
    `pageBase`, a thread `pageBase ++ "/t/:id"`, the releases
    `pageBase ++ "/releases"`.
  - `ownerName`: the owner's name, for a member's "Waiting for ..." under a
    card. Give it only while the Workspace has exactly one owner. `Nothing`
    (several owners, none, or the host does not say): "Waiting for an
    owner", which fits whatever the names.
  - `agentSetup`: what the "My agent" panel tells a reader to do with a
    new token: the file it goes in (`envFile`), the line's name
    (`tokenName`) and the command (`command`). The defaults are the
    library's own names; a host that wraps `bin/workspace` gives its own.

-}


type alias Config =
    { csrf : String
    , csrfRefresh : Maybe String
    , apiBase : String
    , pageBase : String
    , ownerName : Maybe String
    , agentSetup : { envFile : String, tokenName : String, command : String }
    }


{-| The defaults: no token yet, no refresh, the API at `/papi/workspace`
and the page at `/workspace`. A host sets at least `csrf`:

    { defaults | csrf = flags.csrf, csrfRefresh = Just "/papi/me" }

-}
defaults : Config
defaults =
    { csrf = ""
    , csrfRefresh = Nothing
    , apiBase = "/papi/workspace"
    , pageBase = "/workspace"
    , ownerName = Nothing
    , agentSetup = { envFile = "~/.config/workspace/workspace.env", tokenName = "WORKSHOP_TOKEN", command = "bin/workspace" }
    }
