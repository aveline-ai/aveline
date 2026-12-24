module Workspace.Search.Address exposing (Address, Kinds(..), Pick(..), State(..), empty, fromQuery, isEmpty, kindsOf, kindsWord, sameSearch, sameWords, searchKey, stateWord, tagOf, toQuery, typed)

{-| The Search Desk's address (docs/client.md, "The Search Desk"):

    <base>/search?q=<words>&in=<threads|docs|skills>&state=<open|archived>&from=<name>
        &tag=<tag>&thread=<id>&m=<message id>&doc=<slug>&skill=<name>&pane=1&exact=1&agent_search=<id>

Every part is optional, and a part with a value the Desk does not know
is as if it were absent. `q` the words (percent-encoded; `+` is a
space); `in` which kinds (absent: all); `state` which threads (absent:
open and archived); `from` whose messages; `tag` the one tag the docs
found carry (docs alone then); `thread` (with `m`, the message in it)
or `doc` or `skill`, the result picked; `pane`, on a narrow screen, that the
result is being read (the second step, with a history entry of its own
so the browser's Back is the results); `exact`, the words as typed
and not their nearest; `agent_search`, the agent's search this one was
opened from (the Desk reads its door for the banner and trusts nothing
else of the address about it).

Reload and Back read the same Desk from it. Pure: text in, text out.

-}

import Url


type Kinds
    = All
    | Threads
    | Docs
    | Skills


type State
    = Any
    | Open
    | Archived


{-| The result picked: a thread, a doc or a skill (by its name).
-}
type Pick
    = Thread Int
    | Doc String
    | Skill String


type alias Address =
    { q : String
    , kinds : Kinds
    , state : State
    , from : Maybe String
    , tags : List String
    , pick : Maybe Pick
    , message : Maybe Int
    , exact : Bool
    , agentSearch : Maybe Int
    , reading : Bool
    }


empty : Address
empty =
    { q = "", kinds = All, state = Any, from = Nothing, tags = [], pick = Nothing, message = Nothing, exact = False, agentSearch = Nothing, reading = False }


{-| No words: nothing to search for.
-}
isEmpty : Address -> Bool
isEmpty a =
    String.trim a.q == ""


kindsWord : Kinds -> String
kindsWord kinds =
    case kinds of
        All ->
            "all"

        Threads ->
            "threads"

        Docs ->
            "docs"

        Skills ->
            "skills"


stateWord : State -> String
stateWord state =
    case state of
        Any ->
            "all"

        Open ->
            "open"

        Archived ->
            "archived"


{-| What the server is asked: the words and the filters, without what is
picked. Two addresses with the same key show the same results.
-}
searchKey : Address -> String
searchKey a =
    String.join "\u{0000}"
        [ String.trim a.q
        , kindsWord a.kinds
        , stateWord a.state
        , Maybe.withDefault "" a.from
        , String.join "," a.tags
        , if a.exact then
            "1"

          else
            ""
        ]


{-| Two searches (their keys) are of the same words, read the same way:
they differ by a filter at most.
-}
sameWords : String -> String -> Bool
sameWords a b =
    let
        words key =
            case String.split "\u{0000}" key of
                q :: rest ->
                    ( q, rest |> List.reverse |> List.head )

                [] ->
                    ( "", Nothing )
    in
    words a == words b


sameSearch : Address -> Address -> Bool
sameSearch a b =
    searchKey a == searchKey b


{-| The address's query, without its `?` ("" for the empty Desk). The
order is fixed, so the same Desk is always the same text.
-}
toQuery : Address -> String
toQuery a =
    let
        text name value =
            if value == "" then
                Nothing

            else
                Just (name ++ "=" ++ Url.percentEncode value)

        number name value =
            Maybe.map (\n -> name ++ "=" ++ String.fromInt n) value
    in
    [ text "q" a.q
    , if a.kinds == All then
        Nothing

      else
        text "in" (kindsWord a.kinds)
    , if a.state == Any then
        Nothing

      else
        text "state" (stateWord a.state)
    , a.from |> Maybe.andThen (text "from")
    , text "tag" (String.join "," a.tags)
    , case a.pick of
        Just (Thread id) ->
            number "thread" (Just id)

        Just (Doc slug) ->
            text "doc" slug

        Just (Skill name) ->
            text "skill" name

        Nothing ->
            Nothing
    , case a.pick of
        Just (Thread _) ->
            number "m" a.message

        _ ->
            Nothing
    , if a.reading && a.pick /= Nothing then
        Just "pane=1"

      else
        Nothing
    , if a.exact then
        Just "exact=1"

      else
        Nothing
    , number "agent_search" a.agentSearch
    ]
        |> List.filterMap identity
        |> String.join "&"


{-| The Desk a query names. Never fails: what it cannot read it leaves
out.
-}
fromQuery : String -> Address
fromQuery query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\pair ->
                        case String.split "=" pair of
                            name :: rest ->
                                String.join "=" rest
                                    |> String.replace "+" " "
                                    |> Url.percentDecode
                                    |> Maybe.map (Tuple.pair name)

                            [] ->
                                Nothing
                    )

        get name =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second

        positive name =
            get name
                |> Maybe.andThen String.toInt
                |> Maybe.andThen
                    (\n ->
                        if n > 0 then
                            Just n

                        else
                            Nothing
                    )

        pick =
            case ( positive "thread", get "doc" |> Maybe.andThen slugOf, get "skill" |> Maybe.andThen skillOf ) of
                ( Just id, _, _ ) ->
                    Just (Thread id)

                ( Nothing, Just s, _ ) ->
                    Just (Doc s)

                ( Nothing, Nothing, Just name ) ->
                    Just (Skill name)

                _ ->
                    Nothing
    in
    { q = get "q" |> Maybe.withDefault "" |> String.left 200
    , kinds =
        case get "in" of
            Just "threads" ->
                Threads

            Just "docs" ->
                Docs

            Just "skills" ->
                Skills

            _ ->
                All
    , state =
        case get "state" of
            Just "open" ->
                Open

            Just "archived" ->
                Archived

            _ ->
                Any
    , from =
        get "from"
            |> Maybe.map String.trim
            |> Maybe.andThen
                (\f ->
                    if f == "" || String.length f > 64 then
                        Nothing

                    else
                        Just f
                )
    , tags = get "tag" |> Maybe.map tagsOf |> Maybe.withDefault []
    , pick = pick
    , message =
        case pick of
            Just (Thread _) ->
                positive "m"

            _ ->
                Nothing
    , exact = get "exact" == Just "1"
    , agentSearch = positive "agent_search"
    , reading = get "pane" == Just "1" && pick /= Nothing
    }


{-| The tags of `tag=a,b` (the docs' list's own filter): each a tag as
tags are written, each once, sixteen at most; anything else is none.
-}
tagsOf : String -> List String
tagsOf s =
    let
        asked =
            s |> String.toLower |> String.split "," |> List.map String.trim |> List.filter ((/=) "")

        found =
            List.filterMap tagOf asked
                |> List.foldl
                    (\t kept ->
                        if List.member t kept then
                            kept

                        else
                            kept ++ [ t ]
                    )
                    []
    in
    if List.length (List.filterMap tagOf asked) == List.length asked && List.length found <= 16 then
        found

    else
        []


{-| A tag as tags are written (`runbook`, `status:todo`), or nothing.
-}
tagOf : String -> Maybe String
tagOf s =
    let
        part p =
            p /= "" && String.length p <= 32 && String.all (\c -> Char.isLower c || Char.isDigit c || c == '-') p && not (String.startsWith "-" p)
    in
    case String.split ":" s of
        [ a ] ->
            if part a then
                Just s

            else
                Nothing

        [ a, b ] ->
            if part a && part b then
                Just s

            else
                Nothing

        _ ->
            Nothing


{-| What the words themselves say, as the server reads them (a form
typed among the words, outside quotes, wins over the Desk's own
filters): `in:docs`, `in:threads`, `in:skills`, `in:all` (the last one
typed is the one), and `tag:x`, once for each tag (docs alone).
-}
typed : String -> { kinds : Maybe Kinds, tags : List String }
typed q =
    let
        read word ( inQuote, found ) =
            let
                quotes =
                    String.length (String.filter (\c -> c == '"') word)

                closes =
                    if modBy 2 quotes == 1 then
                        not inQuote

                    else
                        inQuote

                low =
                    String.toLower word
            in
            if inQuote || quotes > 0 then
                ( closes, found )

            else if String.startsWith "tag:" low then
                case tagOf (String.dropLeft 4 low) of
                    Just t ->
                        ( closes
                        , if List.member t found.tags then
                            found

                          else
                            { found | tags = found.tags ++ [ t ] }
                        )

                    Nothing ->
                        ( closes, found )

            else
                case low of
                    "in:docs" ->
                        ( closes, { found | kinds = Just Docs } )

                    "in:doc" ->
                        ( closes, { found | kinds = Just Docs } )

                    "in:threads" ->
                        ( closes, { found | kinds = Just Threads } )

                    "in:thread" ->
                        ( closes, { found | kinds = Just Threads } )

                    "in:messages" ->
                        ( closes, { found | kinds = Just Threads } )

                    "in:skills" ->
                        ( closes, { found | kinds = Just Skills } )

                    "in:skill" ->
                        ( closes, { found | kinds = Just Skills } )

                    "in:all" ->
                        ( closes, { found | kinds = Just All } )

                    _ ->
                        ( closes, found )
    in
    String.words q |> List.foldl read ( False, { kinds = Nothing, tags = [] } ) |> Tuple.second


{-| The kinds the search is of: what the words say, else the Desk's own
filter; docs alone with a tag (a thread has none).
-}
kindsOf : Address -> Kinds
kindsOf a =
    let
        said =
            typed a.q
    in
    if a.tags /= [] || said.tags /= [] then
        Docs

    else
        Maybe.withDefault a.kinds said.kinds


{-| A skill's name as the server takes one: lowercase letters, digits
and hyphens, a letter or a digit first, 64 at most.
-}
skillOf : String -> Maybe String
skillOf s =
    if s /= "" && String.length s <= 64 && String.all (\c -> Char.isLower c || Char.isDigit c || c == '-') s && not (String.startsWith "-" s) then
        Just s

    else
        Nothing


slugOf : String -> Maybe String
slugOf s =
    if s /= "" && String.length s <= 60 && String.all (\c -> Char.isLower c || Char.isDigit c || c == '-') s then
        Just s

    else
        Nothing
