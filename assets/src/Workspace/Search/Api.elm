module Workspace.Search.Api exposing (AgentSearch, Answer, FoundDoc, FoundMessage, FoundThread, Hit(..), Matches, Read, agentSearch, agentSearchDecoder, answerDecoder, doc, matches, pickOf, rows, search, searchUrl, words)

{-| The Search Desk's doors (docs/api.md, "Searching everything"): the
search of everything, a thread's matching messages, a doc to read, and
the agent's search a Desk was opened from (docs/api.md, "An agent's
searches in a thread"). The decoders read the server's JSON as it is.
-}

import Json.Decode as D exposing (Decoder)
import Url
import Workspace.Api as W
import Workspace.Config exposing (Config)
import Workspace.Found as Found
import Workspace.Http as Api
import Workspace.Search.Address as Address exposing (Address, Pick(..))


type Hit
    = ThreadHit FoundThread
    | DocHit FoundDoc


{-| A thread found: its list row with what matched, how many of its
messages match and the best two.
-}
type alias FoundThread =
    { found : W.FoundThread
    , messageCount : Int
    , messages : List FoundMessage
    }


type alias FoundMessage =
    { id : Int
    , author : W.Author
    , at : Int
    , aside : Bool
    , parts : List String
    }


type alias FoundDoc =
    { slug : String
    , title : String
    , at : Int
    , matchedIn : List String
    , questions : List (List String)
    , snippets : List Found.Snippet
    }


{-| What the server read the search as: the words (`near`: the nearest
ones it searched for instead, when the words as typed found nothing)
and whose messages (`known`: the name is somebody's here).
-}
type alias Read =
    { q : String
    , near : Maybe String
    , from : Maybe { written : String, known : Bool }
    }


type alias Answer =
    { hits : List Hit
    , matched : String
    , count : Int
    , docs : Int
    , threads : Int
    , read : Read
    }


{-| A thread's messages that match, oldest first, and the words to mark.
-}
type alias Matches =
    { ids : List Int, words : List String }


{-| An agent's search as its thread shows it.
-}
type alias AgentSearch =
    { id : Int
    , threadId : Int
    , q : String
    , place : String
    , found : Int
    , by : String
    , atMs : Int
    }


pickOf : Hit -> Pick
pickOf hit =
    case hit of
        ThreadHit t ->
            Thread t.found.thread.id

        DocHit d ->
            Doc d.slug


{-| The hits as the selection's rules read them (`Workspace.Search.Select`).
-}
rows : List Hit -> List { pick : Pick, messages : List Int }
rows =
    List.map
        (\hit ->
            { pick = pickOf hit
            , messages =
                case hit of
                    ThreadHit t ->
                        List.map .id t.messages

                    DocHit _ ->
                        []
            }
        )


{-| The words a hit's parts mark (its odd places), lowercase, each once:
what the pane marks in a doc.
-}
words : List (List String) -> List String
words =
    List.concatMap (List.indexedMap Tuple.pair >> List.filter (\( i, _ ) -> modBy 2 i == 1) >> List.map (Tuple.second >> String.toLower))
        >> List.foldl
            (\w seen ->
                if w == "" || List.member w seen then
                    seen

                else
                    seen ++ [ w ]
            )
            []


{-| The search's address at the server: the words and the filters. The
last word is searched as its beginning too (`prefix`), as it is typed.
-}
searchUrl : String -> Address -> String
searchUrl apiBase a =
    apiBase
        ++ "/search?prefix=1&q="
        ++ Url.percentEncode a.q
        ++ "&in="
        ++ Address.kindsWord a.kinds
        ++ "&state="
        ++ Address.stateWord a.state
        ++ (case a.from of
                Just from ->
                    "&from=" ++ Url.percentEncode from

                Nothing ->
                    ""
           )
        ++ (if a.exact then
                "&exact=1"

            else
                ""
           )


search : Config -> Address -> (Result Api.Error Answer -> msg) -> Cmd msg
search config address toMsg =
    Api.get config (searchUrl config.apiBase address) answerDecoder toMsg


answerDecoder : Decoder Answer
answerDecoder =
    D.map6 Answer
        (D.field "results" (D.list hitDecoder))
        (D.oneOf [ D.field "matched" D.string, D.succeed "all" ])
        (D.oneOf [ D.field "count" D.int, D.succeed 0 ])
        (D.oneOf [ D.at [ "counts", "docs" ] D.int, D.succeed 0 ])
        (D.oneOf [ D.at [ "counts", "threads" ] D.int, D.succeed 0 ])
        (D.oneOf
            [ D.field "read"
                (D.map3 Read
                    (D.oneOf [ D.field "q" D.string, D.succeed "" ])
                    (D.oneOf [ D.field "near" (D.nullable D.string), D.succeed Nothing ])
                    (D.oneOf
                        [ D.field "from"
                            (D.nullable
                                (D.map2 (\written kind -> { written = written, known = kind /= Nothing })
                                    (D.field "written" D.string)
                                    (D.field "kind" (D.nullable D.string))
                                )
                            )
                        , D.succeed Nothing
                        ]
                    )
                )
            , D.succeed { q = "", near = Nothing, from = Nothing }
            ]
        )


hitDecoder : Decoder Hit
hitDecoder =
    D.field "kind" D.string
        |> D.andThen
            (\kind ->
                if kind == "doc" then
                    D.map6 FoundDoc
                        (D.field "slug" D.string)
                        (D.field "title" D.string)
                        (D.oneOf [ D.field "at_ms" D.int, D.succeed 0 ])
                        (D.oneOf [ D.field "matched_in" (D.list D.string), D.succeed [] ])
                        Found.matchedQuestionsDecoder
                        Found.snippetsDecoder
                        |> D.map DocHit

                else
                    D.map3 FoundThread
                        W.foundThreadDecoder
                        (D.oneOf [ D.field "message_count" D.int, D.succeed 0 ])
                        (D.oneOf
                            [ D.field "found_messages"
                                (D.list
                                    (D.map5 FoundMessage
                                        (D.field "id" D.int)
                                        (D.field "author" W.authorDecoder)
                                        (D.field "at_ms" D.int)
                                        (D.oneOf [ D.field "aside" D.bool, D.succeed False ])
                                        (D.field "parts" (D.list D.string))
                                    )
                                )
                            , D.succeed []
                            ]
                        )
                        |> D.map ThreadHit
            )


{-| A thread's matching messages (`GET threads/:id/matches`), for the
words as the server read them.
-}
matches : Config -> Int -> { q : String, from : Maybe String } -> (Result Api.Error Matches -> msg) -> Cmd msg
matches config thread { q, from } toMsg =
    Api.get config
        (config.apiBase
            ++ "/threads/"
            ++ String.fromInt thread
            ++ "/matches?q="
            ++ Url.percentEncode q
            ++ (case from of
                    Just f ->
                        "&from=" ++ Url.percentEncode f

                    Nothing ->
                        ""
               )
        )
        (D.map2 Matches
            (D.field "ids" (D.list D.int))
            (D.oneOf [ D.field "words" (D.list D.string), D.succeed [] ])
        )
        toMsg


{-| A doc to read in the pane: its title and its text.
-}
doc : Config -> String -> (Result Api.Error { slug : String, title : String, body : String } -> msg) -> Cmd msg
doc config slug toMsg =
    Api.get config
        (config.apiBase ++ "/docs/" ++ slug)
        (D.field "doc"
            (D.map3 (\s t b -> { slug = s, title = t, body = b })
                (D.field "slug" D.string)
                (D.field "title" D.string)
                (D.field "body" D.string)
            )
        )
        toMsg


{-| The agent's search a Desk was opened from (`GET agent-searches/:id`).
An id that names nothing is the unknown answer (an error here): the Desk
then shows the search with no banner.
-}
agentSearch : Config -> Int -> (Result Api.Error AgentSearch -> msg) -> Cmd msg
agentSearch config id toMsg =
    Api.get config (config.apiBase ++ "/agent-searches/" ++ String.fromInt id) agentSearchDecoder toMsg


agentSearchDecoder : Decoder AgentSearch
agentSearchDecoder =
    D.field "search"
        (D.map7 AgentSearch
            (D.field "id" D.int)
            (D.field "thread_id" D.int)
            (D.field "q" D.string)
            (D.field "in" D.string)
            (D.field "found" D.int)
            (D.field "by"
                (D.map3
                    (\kind name for ->
                        case ( kind, for ) of
                            ( "deployer", _ ) ->
                                "The deployer"

                            ( _, Just person ) ->
                                person ++ "'s agent"

                            _ ->
                                name
                    )
                    (D.oneOf [ D.field "kind" D.string, D.succeed "" ])
                    (D.oneOf [ D.field "name" D.string, D.succeed "An agent" ])
                    (D.oneOf [ D.field "for" (D.nullable (D.field "name" D.string)), D.succeed Nothing ])
                )
            )
            (D.field "at_ms" D.int)
        )
