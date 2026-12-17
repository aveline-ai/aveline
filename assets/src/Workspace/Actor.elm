module Workspace.Actor exposing (Actor(..), Writer, agentName, chip, deployerLabel, sentence, writerDecoder, writerName, writerSeen, writerView)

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
import Json.Decode as D
import Ui.Person as Person
import Workspace.Api as W
import Workspace.Config exposing (Config)
import Workspace.Icon as Icon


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


{-| Who wrote a version of a doc or a query (`by` on the wire): a person
(`user`, their role when they wrote it; `id` theirs), the deployer or a builder (an
agent, the person behind it), or Aveline itself (`library`: the starter
orientation).
-}
type alias Writer =
    { kind : String
    , id : Maybe String
    , name : String
    , role : Maybe String
    , for : Maybe String
    }


writerDecoder : D.Decoder Writer
writerDecoder =
    D.map5 Writer
        (D.field "kind" D.string)
        (D.oneOf [ D.field "id" (D.nullable D.string), D.succeed Nothing ])
        (D.field "name" D.string)
        (D.oneOf [ D.field "role_at_write" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "for" (D.nullable (D.field "name" D.string)), D.succeed Nothing ])


{-| A writer's name in words: the deployer by the workspace's name for it.
-}
writerName : Config -> Writer -> String
writerName config w =
    if w.kind == "deployer" then
        config.deployerName

    else
        w.name


{-| A writer as a line: the name and what they are (PERSON with their role
then, or AGENT and for whom), never one passing for the other.
-}
writerView : Config -> Writer -> Html msg
writerView config w =
    Html.span [ class "av-writer" ]
        ([ Html.span [ class "av-writer-name" ] [ Html.text (writerName config w) ] ]
            ++ (case w.kind of
                    "user" ->
                        [ chip Person
                        , case w.role of
                            Just role ->
                                Html.span [ class "av-writer-role" ] [ Html.text role ]

                            Nothing ->
                                Html.text ""
                        ]

                    "library" ->
                        []

                    _ ->
                        [ chip Agent
                        , case w.for of
                            Just person ->
                                Html.span [ class "av-writer-for" ] [ Html.text ("for " ++ person) ]

                            Nothing ->
                                Html.text ""
                        ]
               )
        )


{-| The same, with who it is in front: a person's picture (`faces`:
the people as the page knows them), the agent's mark. All of a person's
line opens their card, which so stands clear of their name.
-}
writerSeen : Config -> Person.Faces -> Writer -> Html msg
writerSeen config faces w =
    Html.span
        (class "av-writer is-seen"
            :: (case ( w.kind, w.id ) of
                    ( "user", Just person ) ->
                        Person.hovers { id = person, name = w.name }

                    _ ->
                        []
               )
        )
        [ case ( w.kind, w.id ) of
            ( "user", Just person ) ->
                Person.view Person.S20 (faces { id = person, name = w.name, photo = Nothing })

            ( "user", Nothing ) ->
                Html.text ""

            ( "library", _ ) ->
                Html.text ""

            _ ->
                Html.span [ class "av-av is-agent is-20", attribute "aria-hidden" "true" ] [ Icon.icon "sparkles" Icon.S12 ]
        , writerView config w
        ]
