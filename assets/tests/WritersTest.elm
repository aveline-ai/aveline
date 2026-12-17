module WritersTest exposing (suite)

{-| Who wrote a version of a doc or a query, said plainly (decision 12),
and the Connections panel's test said in sentences.
-}

import Expect
import Html.Attributes
import Json.Decode as D
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, text)
import Workspace.Actor as Actor
import Workspace.Config as Config
import Workspace.Connections as Connections


writer : String -> Actor.Writer
writer json =
    D.decodeString Actor.writerDecoder json |> Result.withDefault { kind = "?", id = Nothing, name = "?", role = Nothing, for = Nothing }


drawn : Actor.Writer -> Query.Single msg
drawn w =
    Actor.writerView Config.defaults w |> Query.fromHtml


suite : Test
suite =
    describe "writers and connections"
        [ test "a person: their name, PERSON, their role then; never AGENT" <|
            \_ ->
                drawn (writer """{"kind":"user","id":"u1","name":"ann","role_at_write":"owner","agent_key_id":null,"for":null}""")
                    |> Expect.all [ Query.has [ text "ann", text "PERSON", text "owner" ], Query.hasNot [ text "AGENT" ] ]
        , test "the deployer: the workspace's name for it, AGENT, for whom" <|
            \_ ->
                drawn (writer """{"kind":"deployer","id":null,"name":"The agent","role_at_write":null,"agent_key_id":4,"for":{"id":"u1","name":"ann"}}""")
                    |> Expect.all [ Query.has [ text "the deployer", text "AGENT", text "for ann" ], Query.hasNot [ text "PERSON" ] ]
        , test "a builder: its name, AGENT" <|
            \_ ->
                drawn (writer """{"kind":"builder","id":7,"name":"bo's agent","role_at_write":null,"agent_key_id":7,"for":{"id":"u2","name":"bo"}}""")
                    |> Query.has [ text "bo's agent", text "AGENT", text "for bo" ]
        , test "the starter orientation: Aveline, neither chip" <|
            \_ ->
                drawn (writer """{"kind":"library","id":null,"name":"Aveline"}""")
                    |> Expect.all [ Query.has [ text "Aveline" ], Query.findAll [ class "av-chip-agent" ] >> Query.count (Expect.equal 0), Query.findAll [ class "av-chip-person" ] >> Query.count (Expect.equal 0) ]
        , test "in a doc's history: a person's picture, or their initial; the agents' own mark; Aveline's none" <|
            \_ ->
                let
                    seen json =
                        Actor.writerSeen Config.defaults
                            (\p ->
                                { id = p.id
                                , name = p.name
                                , src =
                                    if p.id == "u1" then
                                        Just "/photo/3"

                                    else
                                        Nothing
                                , online = False
                                }
                            )
                            (writer json)
                            |> Query.fromHtml

                    marks n =
                        Query.findAll [ class "av-av" ] >> Query.count (Expect.equal n)
                in
                Expect.all
                    [ \_ -> seen """{"kind":"user","id":"u1","name":"ann","role_at_write":"owner"}""" |> Expect.all [ Query.has [ class "is-person", attribute (Html.Attributes.src "/photo/3"), text "ann", text "PERSON" ], marks 1 ]
                    , \_ -> seen """{"kind":"user","id":"u2","name":"bo","role_at_write":"member"}""" |> Expect.all [ Query.has [ class "is-person", text "B" ], Query.hasNot [ class "has-photo" ] ]
                    , \_ -> seen """{"kind":"builder","id":7,"name":"bo's agent","for":{"id":"u1","name":"ann"}}""" |> Expect.all [ Query.has [ class "is-agent", text "bo's agent" ], Query.hasNot [ class "is-person" ], marks 1 ]
                    , \_ -> seen """{"kind":"deployer","id":null,"name":"The agent"}""" |> Expect.all [ Query.has [ class "is-agent" ], marks 1 ]
                    , \_ -> seen """{"kind":"library","id":null,"name":"Aveline"}""" |> marks 0
                    ]
                    ()
        , test "a connection's test, said in sentences: reached, over TLS or not, may run, the warnings" <|
            \_ ->
                Connections.testWords { reachable = True, tls = False, off = Nothing, warnings = [ "The role can call pg_logical_emit_message." ], server = Just "18.6", error = Nothing }
                    |> Expect.equal [ "Reached the database (18.6), without TLS.", "Queries may run on it: its login is read-only.", "The role can call pg_logical_emit_message." ]
        , test "unreachable: why; off: why" <|
            \_ ->
                [ Connections.testWords { reachable = False, tls = False, off = Nothing, warnings = [], server = Nothing, error = Just "connection refused" }
                , Connections.testWords { reachable = True, tls = True, off = Just "its role may write.", warnings = [], server = Nothing, error = Nothing }
                ]
                    |> Expect.equal [ [ "Could not reach the database: connection refused" ], [ "Reached the database, over TLS.", "Queries are off on it: its role may write." ] ]
        ]
