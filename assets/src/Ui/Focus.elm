module Ui.Focus exposing (after, trap)

{-| Move focus to an element a moment after the update that draws it: the
view is drawn on the next animation frame, so the element is there by the
time this asks for it. A missing element is no error (the reader moved
on).
-}

import Browser.Dom as Dom
import Html exposing (Html)
import Html.Attributes exposing (attribute, class)
import Html.Events exposing (onFocus)
import Process
import Task


after : String -> msg -> Cmd msg
after id done =
    Process.sleep 50
        |> Task.andThen (\_ -> Dom.focus id)
        |> Task.attempt (\_ -> done)


{-| A focus trap's edge: focused (Tab past the last control, or Shift-Tab
before the first), it sends the focus round to the other end.
-}
trap : msg -> Html msg
trap msg =
    Html.span [ class "av-trap", attribute "tabindex" "0", onFocus msg, attribute "aria-hidden" "true" ] []
