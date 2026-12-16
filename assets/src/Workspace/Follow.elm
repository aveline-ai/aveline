module Workspace.Follow exposing (At, Follow, Heard(..), Out(..), Phase(..), due, failed, hear, opened, own, read, start, wake)

{-| Pure: data in, data out. When a board that follows what others write
is asked for again (docs/client.md, "A board follows").

The lobby says that something was written; nothing it says is drawn. What
is heard is gathered for a moment, so a burst is one ask; after an ask
nothing is asked for a while, and what was heard meanwhile is one more. An
ask that failed is heard again, and each failure in a row doubles the
while. What is heard while nobody sees a board is kept for when one does.

The caller keeps the time: a step answers how long to wait before `due`,
which is told the wait's `turn`; only the last one counts.

-}

import Dict exposing (Dict)


{-| What the lobby says: this doc has this version now; anything else a
board goes by (a tag or a view); that it is joined for the first time
since the page began; that it is, with the board asked for and not here
(`opened`); or that it is joined again, so whatever was said before was
said to nobody, and the server answers.
-}
type Heard
    = Doc String Int
    | Other
    | Opened
    | Overtaken
    | Joined


{-| What the page asked for as it began that is not here yet: the views
(and so the board, which is asked for after them), the board, or nothing.
-}
type Out
    = ViewsOut
    | BoardOut
    | NothingOut


{-| `Gathering` and `Resting` have a wait on its way.
-}
type Phase
    = Quiet
    | Gathering
    | Resting


{-| Who reads, whether they see a board now, and whether one is being
asked for.
-}
type alias At =
    { reader : String, seen : Bool, asking : Bool }


{-| `docs` and `other`: heard and not asked for; `board`: the board alone
may be older than what was said to nobody. `own`: the versions the
reader's own moves made, as the server answered them: on the board
already. `fails`: how many asks failed in a row before the last one;
`failed`: the last one did.
-}
type alias Follow =
    { docs : Dict String Int, other : Bool, board : Bool, own : Dict String Int, phase : Phase, fails : Int, failed : Bool, turn : Int }


start : Follow
start =
    { docs = Dict.empty, other = False, board = False, own = Dict.empty, phase = Quiet, fails = 0, failed = False, turn = 0 }


{-| 0 to 1 by who reads, so the pages of a workspace do not all ask in the
same moment.
-}
spread : At -> Float
spread at =
    toFloat (String.foldl (\c n -> modBy 500 (n * 31 + Char.toCode c)) 7 at.reader) / 500


{-| How long is gathered, in ms: 250 to 750.
-}
gather : At -> Float
gather at =
    250 + 500 * spread at


{-| How long nothing is asked after an ask, in ms: 3 s; after failures 6,
12, 24, 48, then 60, each up to a quarter longer.
-}
rest : At -> Int -> Float
rest at fails =
    if fails == 0 then
        3000

    else
        min 60000 (3000 * 2 ^ toFloat (min fails 5)) * (1 + spread at / 4)


waiting : Phase -> Float -> Follow -> ( Follow, Maybe Float )
waiting phase ms f =
    ( { f | phase = phase, turn = f.turn + 1 }, Just ms )


{-| What the first join means. What was written between the server's
reading something for this page and the join was said to nobody, so a
board on its way then may be old already: it is read once more. One not
asked for yet will be asked for after the join, and is not.
-}
opened : Out -> Maybe Heard
opened out =
    case out of
        ViewsOut ->
            Nothing

        BoardOut ->
            Just Overtaken

        NothingOut ->
            Just Opened


hear : At -> Heard -> Follow -> ( Follow, Maybe Float )
hear at heard f =
    wake at
        (case heard of
            Doc slug version ->
                { f | docs = Dict.insert slug (max version (Dict.get slug f.docs |> Maybe.withDefault 0)) f.docs }

            Other ->
                { f | other = True }

            Opened ->
                { f | other = True }

            Overtaken ->
                { f | board = True }

            Joined ->
                -- The server is back: no waiting out a failure's while.
                { f
                    | other = True
                    , fails = 0
                    , failed = False
                    , phase =
                        if f.fails > 0 || f.failed then
                            Quiet

                        else
                            f.phase
                }
        )


{-| What was heard is asked for soon, if somebody sees the board.
-}
wake : At -> Follow -> ( Follow, Maybe Float )
wake at f =
    if f.phase == Quiet && at.seen && (f.other || f.board || not (Dict.isEmpty f.docs)) then
        waiting Gathering (gather at) f

    else
        ( f, Nothing )


{-| The server answered the reader's own move with this version.
-}
own : String -> Int -> Follow -> Follow
own slug version f =
    { f | own = Dict.insert slug version f.own }


{-| An ask failed: heard again, to be asked again after a while.
-}
failed : At -> Follow -> ( Follow, Maybe Float )
failed at f =
    let
        next =
            { f | other = True, failed = True }
    in
    if f.phase == Quiet && at.seen then
        waiting Resting (rest at f.fails) next

    else
        ( next, Nothing )


{-| Everything was asked for just now, by another way.
-}
read : Follow -> Follow
read f =
    { f | docs = Dict.empty, other = False, board = False }


{-| A wait is over: whether to ask now, and how long to wait next.
-}
due : At -> Int -> Follow -> ( Follow, Bool, Maybe Float )
due at turn f =
    let
        news =
            Dict.filter (\slug version -> version > (Dict.get slug f.own |> Maybe.withDefault 0)) f.docs

        fails =
            if f.failed then
                f.fails + 1

            else
                0

        then_ ask ( next, wait ) =
            ( next, ask, wait )
    in
    if turn /= f.turn then
        ( f, False, Nothing )

    else if not at.seen then
        ( { f | phase = Quiet }, False, Nothing )

    else if at.asking then
        waiting Resting (rest at f.fails) f |> then_ False

    else if f.other || f.board || not (Dict.isEmpty news) then
        read { f | fails = fails, failed = False } |> waiting Resting (rest at fails) |> then_ True

    else
        ( { f | docs = Dict.empty, phase = Quiet, fails = 0 }, False, Nothing )
