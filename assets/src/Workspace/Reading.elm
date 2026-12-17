module Workspace.Reading exposing (Pane, Step, What(..), follows, step)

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
            case ( pane.visible, new ) of
                ( False, Just n ) ->
                    still { pane | below = pane.below + n, unseen = pane.unseen || pane.atBottom }

                _ ->
                    read (Just "bottom") { pane | below = 0, atBottom = True }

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
