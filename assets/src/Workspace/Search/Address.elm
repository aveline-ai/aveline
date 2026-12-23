module Workspace.Search.Address exposing (Address, Kinds(..), Pick(..), State(..), empty, fromQuery, isEmpty, kindsWord, sameSearch, searchKey, stateWord, toQuery)

{-| The Search Desk's address (docs/client.md, "The Search Desk"):

    <base>/search?q=<words>&in=<threads|docs>&state=<open|archived>&from=<name>
        &thread=<id>&m=<message id>&doc=<slug>&exact=1&agent_search=<id>

Every part is optional, and a part with a value the Desk does not know
is as if it were absent. `q` the words (percent-encoded; `+` is a
space); `in` which kinds (absent: all); `state` which threads (absent:
open and archived); `from` whose messages; `thread` (with `m`, the
message in it) or `doc`, the result picked; `exact`, the words as typed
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


type State
    = Any
    | Open
    | Archived


{-| The result picked: a thread or a doc.
-}
type Pick
    = Thread Int
    | Doc String


type alias Address =
    { q : String
    , kinds : Kinds
    , state : State
    , from : Maybe String
    , pick : Maybe Pick
    , message : Maybe Int
    , exact : Bool
    , agentSearch : Maybe Int
    }


empty : Address
empty =
    { q = "", kinds = All, state = Any, from = Nothing, pick = Nothing, message = Nothing, exact = False, agentSearch = Nothing }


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
        , if a.exact then
            "1"

          else
            ""
        ]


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
    , case a.pick of
        Just (Thread id) ->
            number "thread" (Just id)

        Just (Doc slug) ->
            text "doc" slug

        Nothing ->
            Nothing
    , case a.pick of
        Just (Thread _) ->
            number "m" a.message

        _ ->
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
            case ( positive "thread", get "doc" |> Maybe.andThen slugOf ) of
                ( Just id, _ ) ->
                    Just (Thread id)

                ( Nothing, Just s ) ->
                    Just (Doc s)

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
    , pick = pick
    , message =
        case pick of
            Just (Thread _) ->
                positive "m"

            _ ->
                Nothing
    , exact = get "exact" == Just "1"
    , agentSearch = positive "agent_search"
    }


slugOf : String -> Maybe String
slugOf s =
    if s /= "" && String.length s <= 60 && String.all (\c -> Char.isLower c || Char.isDigit c || c == '-') s then
        Just s

    else
        Nothing
