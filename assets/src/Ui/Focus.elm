module Ui.Focus exposing (after)

{-| Move focus to an element a moment after the update that draws it: the
view is drawn on the next animation frame, so the element is there by the
time this asks for it. A missing element is no error (the reader moved
on).
-}

import Browser.Dom as Dom
import Process
import Task


after : String -> msg -> Cmd msg
after id done =
    Process.sleep 50
        |> Task.andThen (\_ -> Dom.focus id)
        |> Task.attempt (\_ -> done)
