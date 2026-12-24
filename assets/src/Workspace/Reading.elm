module Workspace.Reading exposing (Pane, Step, What(..), again, follows, join, keeps, missed, step)

{-| What of the open thread has been read, and where its pane goes (pure;
docs/client.md, "What is read"). Nothing is read by a page nobody is looking
at: behind another tab the pane stays where it was left, and what comes is
counted under it, as it is for a reader who has scrolled up.
-}


{-| `visible`: somebody sees the page. `atBottom`: the pane is at the newest
message, or was as the page was left. `below`: how many came under what was
last seen. `unseen`: something to mark read came with nobody looking, and
nothing of it is counted in `below`.
-}
type alias Pane a =
    { a | visible : Bool, atBottom : Bool, below : Int, unseen : Bool }


type What
    = -- A message; `quiet`: one not counted (a card's answer).
      Came { mine : Bool, quiet : Bool }
      -- The thread read (again): how many it has that were not here, or
      -- Nothing where the pane has no place to keep.
    | Landed (Maybe Int)
      -- The thread opened at a message a search found, not at its end:
      -- how many of it the reader has not read.
    | Sought Int
      -- Something of the reader's own has news (a reaction to their words).
    | Noted
    | Scrolled Bool
    | Jumped
    | Looked Bool


{-| `scroll`: what to tell the pane (`workspaceScroll`). `mark`: the thread is
read up to its newest message.
-}
type alias Step a =
    { pane : Pane a, scroll : Maybe String, mark : Bool }


{-| Whether the pane goes along with what is added to the thread.
-}
follows : Pane a -> Bool
follows pane =
    pane.visible && pane.atBottom && pane.below == 0


{-| Whether a thread read again has the pane stay where it is: something came
under it, or its reader had scrolled up.
-}
keeps : Maybe Int -> Pane a -> Bool
keeps new pane =
    case new of
        Just n ->
            not pane.atBottom || pane.below + n > 0

        Nothing ->
            False


{-| How many of a thread's newest page (`found`) came since and are not held,
of those `counts` says. Nothing where more came than the page has: between
what is held and the page there are others. `sure`: the newest held as the
socket dropped, since what came live after it may have others before it.
-}
missed : ({ m | id : Int } -> Bool) -> Maybe Int -> List { m | id : Int } -> List { m | id : Int } -> Maybe Int
missed counts sure held found =
    let
        here =
            List.map .id held

        joined =
            case sure of
                Just id ->
                    List.filter (\h -> h <= id) here

                Nothing ->
                    here
    in
    case ( List.minimum joined, List.minimum (List.map .id found) ) of
        ( Just oldest, Just first ) ->
            if first < oldest || List.member first joined then
                found
                    |> List.filter (\m -> m.id > oldest && not (List.member m.id here) && counts m)
                    |> List.length
                    |> Just

            else
                Nothing

        _ ->
            Nothing


{-| A thread's messages as it was read again (its newest page), with those
held that are newer: two reads can answer out of order, and one can come live
while a read is on its way. The older ones held stay too where the pane keeps
its place (`keeps`): without them everything on the screen would move.
-}
join : Bool -> List { m | id : Int } -> List { m | id : Int } -> List { m | id : Int }
join older held found =
    let
        ids =
            List.map .id found

        ( first, last ) =
            ( List.minimum ids |> Maybe.withDefault 0, List.maximum ids |> Maybe.withDefault 0 )
    in
    (if older then
        List.filter (\m -> m.id < first) held

     else
        []
    )
        ++ found
        ++ List.filter (\m -> m.id > last) held


{-| What is held with a page of it read again, the one before message
`before`: as the page has them, one that is no longer in it gone. None older
than what is held comes with it (the page may start before).
-}
again : { before : Int, more : Bool } -> List { m | id : Int } -> List { m | id : Int } -> List { m | id : Int }
again { before, more } held found =
    let
        oldest =
            List.map .id held |> List.minimum |> Maybe.withDefault before

        first =
            if more then
                List.map .id found |> List.minimum |> Maybe.withDefault before

            else
                oldest
    in
    List.filter (\m -> m.id < first) held
        ++ List.filter (\m -> m.id >= oldest) found
        ++ List.filter (\m -> m.id >= before) held


step : What -> Pane a -> Step a
step what pane =
    case what of
        Came { mine, quiet } ->
            if mine then
                -- The server read it as it was written.
                Step { pane | below = 0, atBottom = True, unseen = False } (Just "smooth") False

            else if follows pane then
                Step pane (Just "smooth") True

            else if quiet then
                still { pane | unseen = pane.unseen || (not pane.visible && pane.atBottom) }

            else
                still { pane | below = pane.below + 1 }

        Landed new ->
            case new of
                Just n ->
                    if not pane.visible then
                        still { pane | below = pane.below + n, unseen = pane.unseen || pane.atBottom }

                    else if not (keeps new pane) then
                        read (Just "bottom") pane

                    else if pane.atBottom then
                        -- A socket that blinked, or one not back before the
                        -- page was looked at: as when looked at again.
                        Step { pane | below = pane.below + n } (Just "return") False

                    else
                        Step { pane | below = pane.below + n } (Just "keep") False

                Nothing ->
                    read (Just "bottom") { pane | below = 0, atBottom = True }

        Sought unread ->
            -- As for one who has scrolled up: nothing is read, what is
            -- unread is counted under the pane, and is read at the bottom.
            Step { pane | atBottom = False, below = unread, unseen = False } Nothing False

        Noted ->
            read Nothing pane

        Scrolled at ->
            if at && pane.below > 0 then
                read Nothing { pane | atBottom = True, below = 0 }

            else
                still { pane | atBottom = at }

        Jumped ->
            read (Just "smooth") { pane | below = 0, atBottom = True }

        Looked visible ->
            if visible && not pane.visible then
                -- "return" says whether all that came is on the screen now
                -- (`Scrolled`): only then is it read.
                Step { pane | visible = True, unseen = False }
                    (if pane.atBottom then
                        Just "return"

                     else
                        Nothing
                    )
                    (pane.unseen && pane.below == 0)

            else
                still { pane | visible = visible }


still : Pane a -> Step a
still pane =
    Step pane Nothing False


{-| Read now, or once somebody looks.
-}
read : Maybe String -> Pane a -> Step a
read scroll pane =
    Step { pane | unseen = not pane.visible } scroll pane.visible
