module Workspace.SearchAddress exposing (address, link)

{-| Where an agent's search opens: the Search Desk's address for it
(docs/client.md, "An agent's searches"):

    <base>/search?q=<words>&in=<threads|docs|skills>&agent_search=<id>

`q` the words (percent-encoded), `in` where the Desk looks (a search of
the docs' questions looks in the docs, one of the skills in the
skills), `agent_search` the search's id:
the Desk reads `GET agent-searches/<id>` for its banner (who searched,
when, in which thread, how many it found then).

-}

import Url
import Workspace.Route as Route


{-| The address, whether or not this page serves it.
-}
address : String -> { a | id : Int, q : String, place : String } -> String
address base s =
    path base
        ++ "?q="
        ++ Url.percentEncode s.q
        ++ "&in="
        ++ (case s.place of
                "threads" ->
                    "threads"

                "skills" ->
                    "skills"

                _ ->
                    "docs"
           )
        ++ "&agent_search="
        ++ String.fromInt s.id


{-| The address to link to: none while the page has no Search Desk (its
address is no address of the page yet), so a line never leads to the
unknown page.
-}
link : String -> { a | id : Int, q : String, place : String } -> Maybe String
link base s =
    Route.fromPath base (path base) |> Maybe.map (\_ -> address base s)


path : String -> String
path base =
    (if String.endsWith "/" base then
        String.dropRight 1 base

     else
        base
    )
        ++ "/search"
