module Workspace.Follow exposing (Follow, Heard(..), Phase(..), due, hear, look, own, start)

{-| Pure: data in, data out. When a board that follows what others write
is asked for again (docs/client.md, "A board follows").

The lobby says that something was written; nothing it says is drawn. What
is heard is gathered for a moment, so a burst is one ask; after an ask
nothing is asked for a while, and what was heard meanwhile is one more.
The caller keeps the time: a step answers how long to wait before `due`,
and `Nothing` when a wait is on its way already, so there is never more
than one.

-}

import Dict exposing (Dict)


{-| What the lobby says: this doc has this version now; or anything else a
board goes by (a tag, a view, or whatever was said while nobody listened).
-}
type Heard
    = Doc String Int
    | Other


{-| `Gathering` and `Resting` have a wait on its way.
-}
type Phase
    = Quiet
    | Gathering
    | Resting


{-| `docs` and `other`: heard and not asked for. `own`: the versions the
reader's own moves made, as the server answered them: on the board
already. `hidden`: nobody sees the page, so nothing is asked.
-}
type alias Follow =
    { docs : Dict String Int, other : Bool, own : Dict String Int, phase : Phase, hidden : Bool }


start : Follow
start =
    { docs = Dict.empty, other = False, own = Dict.empty, phase = Quiet, hidden = False }


{-| How long is gathered, in ms: so much, and up to so much more by who
reads, so the pages of a workspace do not all ask in the same moment.
-}
gather : String -> Float
gather reader =
    250 + toFloat (String.foldl (\c n -> modBy 500 (n * 31 + Char.toCode c)) 7 reader)


{-| How long nothing is asked after an ask, in ms.
-}
rest : Float
rest =
    3000


hear : String -> Heard -> Follow -> ( Follow, Maybe Float )
hear reader heard f =
    wake reader
        (case heard of
            Doc slug version ->
                { f | docs = Dict.insert slug (max version (Dict.get slug f.docs |> Maybe.withDefault 0)) f.docs }

            Other ->
                { f | other = True }
        )


{-| The page is seen again, or is not seen.
-}
look : String -> Bool -> Follow -> ( Follow, Maybe Float )
look reader seen f =
    wake reader { f | hidden = not seen }


wake : String -> Follow -> ( Follow, Maybe Float )
wake reader f =
    if f.phase == Quiet && not f.hidden && (f.other || not (Dict.isEmpty f.docs)) then
        ( { f | phase = Gathering }, Just (gather reader) )

    else
        ( f, Nothing )


{-| The server answered the reader's own move with this version.
-}
own : String -> Int -> Follow -> Follow
own slug version f =
    { f | own = Dict.insert slug version f.own }


{-| The wait is over: whether to ask now, and how long to wait next.
-}
due : Follow -> ( Follow, Bool, Maybe Float )
due f =
    let
        news =
            Dict.filter (\slug version -> version > (Dict.get slug f.own |> Maybe.withDefault 0)) f.docs
    in
    if f.hidden then
        ( { f | phase = Quiet }, False, Nothing )

    else if f.other || not (Dict.isEmpty news) then
        ( { f | docs = Dict.empty, other = False, phase = Resting }, True, Just rest )

    else
        ( { f | docs = Dict.empty, phase = Quiet }, False, Nothing )
