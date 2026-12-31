module Workspace.Search.Ask exposing (Step(..), echo, next, unasked)

{-| One search for one question (docs/client.md, "The Search Desk"): when
the Desk sends a search to the server, and when it does not.

Which answer is kept is the Desk's own count (`seq`): a newer ask
supersedes an older one, and a late answer to an old question is dropped.

-}


{-| What to do with a question about to be asked.
-}
type Step
    = -- ask the server
      Send
      -- the same question is already on its way: its answer is this one's
    | Wait


{-| A question identical to the one on its way is not asked again. `key`
is the search as the server reads it (`Address.searchKey`); `flying`, the
one on its way, if any.
-}
next : { key : String, flying : Maybe String } -> Step
next { key, flying } =
    if flying == Just key then
        Wait

    else
        Send


{-| Whether the address coming back as the Desk itself wrote it (an echo)
asks the search. With the Desk up it never does: what is typed is asked
when the typing rests, and the echo of words half typed, written to the
address meanwhile, is not a question. A Desk put away and come back to
at the same address asks, unless the rows it holds are that search's, one
is on its way, or there is nothing to ask.
-}
echo : { up : Bool, fresh : Bool, flying : Bool, empty : Bool } -> Bool
echo { up, fresh, flying, empty } =
    not (up || fresh || flying || empty)


{-| Whether a question has neither its answer shown nor an ask on its
way: someone must still ask it. A key typed that leaves the search the
same (a space after the word) takes the place of the rest that was to
ask it, so it waits for a rest of its own while this is so.
-}
unasked : { key : String, flying : Maybe String, shown : Maybe String } -> Bool
unasked { key, flying, shown } =
    flying /= Just key && shown /= Just key
