module Workspace.Search.Api exposing (AgentSearch, Answer, FoundDoc, FoundMessage, FoundSkill, FoundThread, Hit(..), Matches, Read, Skill, agentSearch, agentSearchDecoder, answerDecoder, both, doc, hitWords, marked, matches, more, pickOf, plainWords, rows, sameAsked, search, searchUrl, skill, skillBody, words)

{-| The Search Desk's doors (docs/api.md, "Searching everything"): the
search of everything, a thread's matching messages, a doc or a skill to
read, and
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
    | SkillHit FoundSkill


{-| A thread found: its list row with what matched, how many of its
messages match, whether those hold only some of the words (`some`: the
thread holds the words between its messages, or the search fell back to
any word), and the best two.
-}
type alias FoundThread =
    { found : W.FoundThread
    , messageCount : Int
    , some : Bool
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


{-| A skill found: its name, what it is for (`described`: the words
around the match there, marked; none when it holds none), the commit of
the sync that last wrote it, and snippets of its text.
-}
type alias FoundSkill =
    { name : String

    -- the name with its matching words marked, when it holds any
    , named : Maybe (List String)
    , description : Maybe String
    , commit : String
    , matchedIn : List String
    , described : Maybe (List String)
    , snippets : List Found.Snippet

    -- it holds every word of the search (in an any-word answer: the
    -- skill whose text holds them all)
    , every : Bool
    }


{-| A skill to read in the pane: what it is for, the commit it was
synced from, and its text (`SKILL.md`, its frontmatter not drawn).
-}
type alias Skill =
    { name : String, description : Maybe String, commit : String, body : String }


{-| What the server read the search as: the words (`near`: the nearest
ones it searched for instead, when the words as typed found nothing;
`maybe`: another reading that holds every word, offered when the words
as typed found only some) and whose messages (`known`: the name is
somebody's here).
-}
type alias Read =
    { q : String
    , near : Maybe String
    , maybe : Maybe String
    , from : Maybe { written : String, known : Bool }

    -- The tags asked for that the workspace does not have.
    , noTags : List String

    -- Why no skill was searched ("from", "tag"), when a filter that
    -- says nothing of a skill is set.
    , skillsOut : Maybe String
    }


type alias Answer =
    { hits : List Hit
    , matched : String
    , count : Int
    , docs : Int
    , threads : Int
    , skills : Int
    , read : Read

    -- Where the results after these begin; `Nothing`: these are the last.
    , next : Maybe Int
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


{-| The address asks what the agent's search asked: the same words, in
the same place (a search of the docs' questions is one of the docs; one
of the skills, of the skills).
Only then is the Desk's banner true of what it shows.
-}
sameAsked : AgentSearch -> Address -> Bool
sameAsked asked address =
    String.trim asked.q
        == String.trim address.q
        && address.kinds
        == (case asked.place of
                "threads" ->
                    Address.Threads

                "skills" ->
                    Address.Skills

                _ ->
                    Address.Docs
           )


pickOf : Hit -> Pick
pickOf hit =
    case hit of
        ThreadHit t ->
            Thread t.found.thread.id

        DocHit d ->
            Doc d.slug

        SkillHit s ->
            Address.Skill s.name


{-| The words a doc's or a skill's hit marks: what the pane, and the
page it opens, mark in its text.
-}
hitWords : Hit -> List String
hitWords hit =
    case hit of
        ThreadHit t ->
            words (t.found.title :: List.map .parts t.messages)

        DocHit d ->
            words (List.map .parts d.snippets ++ d.questions)

        SkillHit s ->
            words (List.map .parts s.snippets ++ (s.described |> Maybe.map List.singleton |> Maybe.withDefault []))


{-| The plain words of a search, lowercase, each once: no typed form
(`from:x`), no word left out (`-draft`), quotes taken off. What a page
marks when it has nothing better, and besides what a row marks.
-}
plainWords : String -> List String
plainWords q =
    q
        |> String.toLower
        |> String.words
        |> List.filter (\w -> not (String.contains ":" w) && not (String.startsWith "-" w))
        |> List.map (String.filter (\c -> c /= '"'))
        |> List.filter ((/=) "")
        |> both []


{-| Two lists of words as one, each word once, the first list's first.
-}
both : List String -> List String -> List String
both first second =
    List.foldl
        (\w seen ->
            if List.member w seen then
                seen

            else
                seen ++ [ w ]
        )
        []
        (first ++ second)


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

                    SkillHit _ ->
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


{-| A text as parts (plain, marked, plain, ...), each whole word that is
one of `found` (lowercase) marked: a doc's title, which the server does
not mark, by the words it marked in the doc.
-}
marked : List String -> String -> List String
marked found text =
    let
        close run acc =
            if run == "" then
                acc

            else if List.member (String.toLower run) found then
                -- A marked part sits at an odd place.
                case acc of
                    plain :: rest ->
                        "" :: run :: plain :: rest

                    [] ->
                        [ "", run, "" ]

            else
                put run acc

        put chars acc =
            case acc of
                plain :: rest ->
                    (plain ++ chars) :: rest

                [] ->
                    [ chars ]

        ( last, parts ) =
            String.foldl
                (\c ( run, acc ) ->
                    if Char.isAlphaNum c then
                        ( run ++ String.fromChar c, acc )

                    else
                        ( "", put (String.fromChar c) (close run acc) )
                )
                ( "", [ "" ] )
                text
    in
    List.reverse (close last parts)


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
        ++ (if a.tags == [] then
                ""

            else
                "&tag=" ++ Url.percentEncode (String.join "," a.tags)
           )
        ++ (if a.exact then
                "&exact=1"

            else
                ""
           )


search : Config -> Address -> (Result Api.Error Answer -> msg) -> Cmd msg
search config address toMsg =
    Api.get config (searchUrl config.apiBase address) answerDecoder toMsg


{-| The results after the first `offset` of the same search.
-}
more : Config -> Address -> Int -> (Result Api.Error Answer -> msg) -> Cmd msg
more config address offset toMsg =
    Api.get config (searchUrl config.apiBase address ++ "&offset=" ++ String.fromInt offset) answerDecoder toMsg


answerDecoder : Decoder Answer
answerDecoder =
    D.map8 Answer
        (D.field "results" (D.list hitDecoder))
        (D.oneOf [ D.field "matched" D.string, D.succeed "all" ])
        (D.oneOf [ D.field "count" D.int, D.succeed 0 ])
        (D.oneOf [ D.at [ "counts", "docs" ] D.int, D.succeed 0 ])
        (D.oneOf [ D.at [ "counts", "threads" ] D.int, D.succeed 0 ])
        (D.oneOf [ D.at [ "counts", "skills" ] D.int, D.succeed 0 ])
        (D.oneOf
            [ D.field "read"
                (D.map6 Read
                    (D.oneOf [ D.field "q" D.string, D.succeed "" ])
                    (D.oneOf [ D.field "near" (D.nullable D.string), D.succeed Nothing ])
                    (D.oneOf [ D.field "maybe" (D.nullable D.string), D.succeed Nothing ])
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
                    (D.oneOf [ D.field "tags_unknown" (D.list D.string), D.succeed [] ])
                    (D.oneOf [ D.field "skills_out" (D.nullable D.string), D.succeed Nothing ])
                )
            , D.succeed { q = "", near = Nothing, maybe = Nothing, from = Nothing, noTags = [], skillsOut = Nothing }
            ]
        )
        (D.oneOf [ D.field "next" (D.nullable D.int), D.succeed Nothing ])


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

                else if kind == "skill" then
                    D.map8 FoundSkill
                        (D.field "name" D.string)
                        (D.oneOf [ D.field "name_parts" (D.nullable (D.list D.string)), D.succeed Nothing ])
                        (D.oneOf [ D.field "description" (D.nullable D.string), D.succeed Nothing ])
                        (D.oneOf [ D.field "commit" D.string, D.succeed "" ])
                        (D.oneOf [ D.field "matched_in" (D.list D.string), D.succeed [] ])
                        (D.oneOf [ D.field "description_parts" (D.nullable (D.list D.string)), D.succeed Nothing ])
                        Found.snippetsDecoder
                        (D.oneOf [ D.field "every" D.bool, D.succeed False ])
                        |> D.map SkillHit

                else
                    D.map4 FoundThread
                        W.foundThreadDecoder
                        (D.oneOf [ D.field "message_count" D.int, D.succeed 0 ])
                        (D.oneOf [ D.field "message_matched" (D.map ((==) "any") D.string), D.succeed False ])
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
words as the server read them; `prefix`, as the search was asked (the
last word its beginning too), never after a `near` answer.
-}
matches : Config -> Int -> { q : String, from : Maybe String, prefix : Bool } -> (Result Api.Error Matches -> msg) -> Cmd msg
matches config thread { q, from, prefix } toMsg =
    Api.get config
        (config.apiBase
            ++ "/threads/"
            ++ String.fromInt thread
            ++ "/matches?q="
            ++ Url.percentEncode q
            ++ (if prefix then
                    "&prefix=1"

                else
                    ""
               )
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


{-| A skill to read in the pane (`GET skills/<name>`).
-}
skill : Config -> String -> (Result Api.Error Skill -> msg) -> Cmd msg
skill config name toMsg =
    Api.get config
        (config.apiBase ++ "/skills/" ++ name)
        (D.field "skill"
            (D.map5 (\n description commit text line -> { name = n, description = description, commit = commit, body = skillBody line text })
                (D.field "name" D.string)
                (D.oneOf [ D.at [ "frontmatter", "description" ] (D.nullable D.string), D.succeed Nothing ])
                (D.oneOf [ D.at [ "sync", "commit" ] D.string, D.succeed "" ])
                (D.field "text" D.string)
                (D.oneOf [ D.field "body_line" D.int, D.succeed 1 ])
            )
        )
        toMsg


{-| A `SKILL.md` from the line its Markdown starts on (`body_line`: the
line after its frontmatter), as the Skills page draws it.
-}
skillBody : Int -> String -> String
skillBody line text =
    String.lines text
        |> List.drop (max 0 (line - 1))
        |> String.join "\n"
        |> (\drawn ->
                if String.startsWith "\u{FEFF}" drawn then
                    String.dropLeft 1 drawn

                else
                    drawn
           )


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
