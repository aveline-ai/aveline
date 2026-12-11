module Workspace.Actor exposing (Actor(..), agentName, chip, deployerLabel, sentence)

{-| Who did something, said plainly (Aveline's decision 12: traceability).
Every write is a person in a browser or an agent with a key, and the page
never lets the two look alike: a person's name wears PERSON (or the role
they wrote in, OWNER or MEMBER, in a thread's group head), an agent's
wears AGENT. A builder is named as the server names it, "<username>'s
agent"; the deployer by the workspace's name for it
(`Config.deployerName`, "the deployer").

Where it shows: a message's group head and the list's preview (with
`Workspace.Page`), a card's stamp ("Approved by Ann PERSON"), a form's
"Answered by Ann PERSON", a release's "Recorded by the deployer AGENT"
(`Workspace.Releases`), a status line ("The deployer: Deploying").

-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class)
import Workspace.Api as W
import Workspace.Config exposing (Config)


type Actor
    = Person
    | Agent


{-| The chip that says which: PERSON (quiet, outlined) or AGENT (the
agent's own colour).
-}
chip : Actor -> Html msg
chip actor =
    case actor of
        Person ->
            Html.span [ class "av-chip-person", attribute "aria-label" "a person" ] [ Html.text "PERSON" ]

        Agent ->
            Html.span [ class "av-chip-agent", attribute "aria-label" "an agent" ] [ Html.text "AGENT" ]


{-| An agent's name: a builder's own (the server's "<username>'s agent"),
or the workspace's name for its deployer.
-}
agentName : Config -> W.AgentRef -> String
agentName config agent =
    case agent.id of
        Just _ ->
            agent.name

        Nothing ->
            config.deployerName


{-| The deployer's name at the start of a line ("The deployer").
-}
deployerLabel : Config -> String
deployerLabel config =
    sentence config.deployerName


{-| Words with their first letter a capital, to start a line.
-}
sentence : String -> String
sentence words =
    case String.uncons words of
        Just ( first, rest ) ->
            String.cons (Char.toUpper first) rest

        Nothing ->
            words
