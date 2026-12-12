module Workspace.AgentSetup exposing (command, view)

{-| What a person does with an agent's key, shown once beside it (the
deployer's, `Workspace.DeployerKey`; a builder's, `Workspace.AgentPanel`):
the `aveline` CLI's login for this instance and workspace, then the key
pasted when it asks.
-}

import Html exposing (Html)
import Html.Attributes exposing (class, id)
import Workspace.Config exposing (Config)


{-| `aveline login --api-url <origin> --workspace <slug>`.
-}
command : Config -> String
command config =
    "aveline login --api-url " ++ config.origin ++ " --workspace " ++ config.slug


view : Config -> String -> List (Html msg)
view config idPrefix =
    [ Html.p [ class "av-agent-quiet" ] [ Html.text "Configure the agent with the aveline CLI, on the machine it runs on:" ]
    , Html.pre [ class "av-connect-lines", id (idPrefix ++ "-lines") ] [ Html.text (command config) ]
    , Html.p [ class "av-agent-quiet" ] [ Html.text "It asks for the key: paste this one. The CLI keeps it; nothing else needs it." ]
    ]
