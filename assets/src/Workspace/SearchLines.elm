module Workspace.SearchLines exposing (Run, Search, all, count, decoder, join, named, noun, one, readAgain, runs, sentence, step, where_, words)

{-| An agent's searches in a thread (docs/client.md, "An agent's
searches"): each a quiet line where it happened ("The agent searched
docs for "zoom" · 1 found"), neighbours folded into one line that counts
them and unfolds. Pure: what is a neighbour, and what each line says.
-}

import Json.Decode as D exposing (Decoder)


{-| One search an agent ran for a thread: the words, where (`threads`,
`docs` or `questions`), how many it found then, who (`by`, the name on
the wire; `agent`, which agent: its kind and its key's row), when, and
the message it stands after (`afterId`; 0: before the first).
-}
type alias Search =
    { id : Int
    , threadId : Int
    , afterId : Int
    , q : String
    , place : String
    , found : Int
    , by : String
    , agent : String
    , at : Int
    }


decoder : Decoder Search
decoder =
    D.map8 Search
        (D.field "id" D.int)
        (D.field "thread_id" D.int)
        (D.oneOf [ D.field "after_id" D.int, D.succeed 0 ])
        (D.field "q" D.string)
        (D.field "in" D.string)
        (D.field "found" D.int)
        (D.at [ "by", "name" ] D.string)
        (D.map2 (\kind key -> kind ++ ":" ++ key)
            (D.at [ "by", "kind" ] D.string)
            (D.oneOf [ D.at [ "by", "agent_key_id" ] (D.map String.fromInt D.int), D.succeed "" ])
        )
        |> D.andThen (\s -> D.map s (D.field "at_ms" D.int))


{-| A line of the thread: one search, or the neighbours folded with it,
oldest first.
-}
type alias Run =
    { first : Search, rest : List Search }


one : Search -> Run
one s =
    { first = s, rest = [] }


all : Run -> List Search
all run =
    run.first :: run.rest


count : Run -> Int
count run =
    1 + List.length run.rest


{-| The row an arrow goes to in an open fold: the list is the keyboard's
one stop, and its rows (links to the Search Desk) are reached by the
arrows. From the list itself (no row focused) Down is the first row and
Up the last; from a row, the next or the one before, never past an end.
-}
step : Int -> Maybe Int -> Run -> Maybe Int
step by from run =
    let
        ids =
            List.map .id (all run)

        at =
            from |> Maybe.andThen (\id -> ids |> List.indexedMap Tuple.pair |> List.filter (\( _, x ) -> x == id) |> List.head |> Maybe.map Tuple.first)

        last =
            List.length ids - 1
    in
    (case at of
        Just i ->
            clamp 0 last (i + by)

        Nothing ->
            if by > 0 then
                0

            else
                last
    )
        |> (\i -> List.drop i ids |> List.head)


{-| The run with a search that comes next in the thread, when the two are
neighbours: the same agent's. (That nothing but searches lies between is
the caller's to know: it asks only for the line just before.)
-}
join : Run -> Search -> Maybe Run
join run s =
    if s.agent == run.first.agent then
        Just { run | rest = run.rest ++ [ s ] }

    else
        Nothing


{-| Searches in the thread's order with nothing else between them, as
lines: each agent's consecutive searches are one.
-}
runs : List Search -> List Run
runs searches =
    List.foldl
        (\s acc ->
            case acc of
                last :: before ->
                    case join last s of
                        Just longer ->
                            longer :: before

                        Nothing ->
                            one s :: acc

                [] ->
                    [ one s ]
        )
        []
        searches
        |> List.reverse


{-| A thread's quiet lines (searches, a doc's changes) after it was read
again: what the read found, and after them those held that the read could
not have found: newer than any it found (an id only grows) and standing
after its newest message (`last`), so heard on the channel while the read
was on its way. The read's answer, written before them, does not take
them away; one held from before the read's page (the thread moved on past
it, or it was dropped) does not stay on top of the newest page.
-}
readAgain : Int -> List { a | id : Int, afterId : Int } -> List { a | id : Int, afterId : Int } -> List { a | id : Int, afterId : Int }
readAgain last found held =
    let
        newest =
            List.map .id found |> List.maximum |> Maybe.withDefault 0
    in
    found ++ List.filter (\s -> s.id > newest && s.afterId >= last) held


{-| Where a search looked, as the line says it.
-}
where_ : String -> String
where_ place =
    case place of
        "threads" ->
            "threads"

        "questions" ->
            "questions"

        "skills" ->
            "skills"

        _ ->
            "docs"


{-| How many it found: "5 found", "nothing found".
-}
noun : Int -> String
noun found =
    if found <= 0 then
        "nothing found"

    else
        String.fromInt found ++ " found"


{-| What a folded line names: its first three different searches, each
cut at forty characters, and how many more there are.
-}
named : Run -> ( List String, Int )
named run =
    let
        different =
            List.foldl
                (\s acc ->
                    if List.member s.q acc then
                        acc

                    else
                        acc ++ [ s.q ]
                )
                []
                (all run)

        cut q =
            if String.length q > 40 then
                String.left 39 q ++ "…"

            else
                q
    in
    ( List.map cut (List.take 3 different), max 0 (List.length different - 3) )


{-| The words of a folded line ("crop, 44px, handle size, +2").
-}
words : Run -> String
words run =
    let
        ( shown, more ) =
            named run
    in
    String.join ", "
        (shown
            ++ (if more > 0 then
                    [ "+" ++ String.fromInt more ]

                else
                    []
               )
        )


{-| A line as one sentence, the agent named `who`: a single search says
what, where and how many; a fold says how many times and for what.
-}
sentence : String -> Run -> String
sentence who run =
    case run.rest of
        [] ->
            who ++ " searched " ++ where_ run.first.place ++ " for “" ++ run.first.q ++ "” · " ++ noun run.first.found

        _ ->
            who ++ " searched " ++ String.fromInt (count run) ++ " times: " ++ words run
