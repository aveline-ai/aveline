module Workspace.Search.Back exposing (To(..), escape, opened)

{-| What Escape in the Search Desk goes back to (docs/client.md, "The
Search Desk"). Pure.

The Desk is drawn over the page, which stays as it was under it (the
thread, its scroll place, the words in its composer). So going back is
only a matter of the address:

  - Opened from a page of this visit: the browser's own Back, one step,
    which is that page's entry (the Desk's own changes replace its
    entry, they never add one).
  - Opened cold (a reload, a link, a bookmark): there is no page under
    it to go back to. An agent's search goes to its thread; anything
    else to the chat.

-}


type To
    = History
    | Thread Int
    | Chat


{-| `came`: the address the reader was at when the Desk opened in this
visit (none: opened cold). `thread`: the thread of the agent's search
the Desk was opened from, if any.
-}
escape : { came : Maybe String, thread : Maybe Int } -> To
escape { came, thread } =
    case ( came, thread ) of
        ( Just _, _ ) ->
            History

        ( Nothing, Just id ) ->
            Thread id

        ( Nothing, Nothing ) ->
            Chat


{-| What `came` is after the address changed from `before` to `after`
(each: whether it is the Desk's, and its path): opening the Desk from a
page remembers the page; moving within the Desk keeps what was
remembered; leaving forgets.
-}
opened : { before : Maybe String, wasDesk : Bool, isDesk : Bool } -> Maybe String -> Maybe String
opened { before, wasDesk, isDesk } came =
    if not isDesk then
        Nothing

    else if wasDesk then
        came

    else
        before
