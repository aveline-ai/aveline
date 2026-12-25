module Ui.Chrome exposing (Chrome, Effect(..), Msg(..), init, update)

{-| The workspace frame's own state, apart from the page's: whether the
phone's menu (the drawer) is open. Pure: a message in, the state and one
effect out; `Main` runs the effect (a focus).

  - Opening the drawer moves focus into it (its first control); closing it (the scrim, Escape) gives focus back to the menu
    button that opened it.
  - Choosing a section, or any move to another address, closes it.

-}


type alias Chrome =
    { drawer : Bool
    }


type Msg
    = OpenDrawer
    | CloseDrawer
    | PressedEscape
    | Picked
    | Navigated


type Effect
    = NoEffect
    | FocusOn String
      -- The drawer's first control, whichever it is (`Ui.Shell.drawerFirst`)
    | FocusFirst


{-| The drawer shut.
-}
init : Chrome
init =
    { drawer = False }


update : Msg -> Chrome -> ( Chrome, Effect )
update msg chrome =
    case msg of
        OpenDrawer ->
            ( { chrome | drawer = True }, FocusFirst )

        CloseDrawer ->
            closed chrome

        PressedEscape ->
            closed chrome

        Picked ->
            ( { chrome | drawer = False }, NoEffect )

        Navigated ->
            ( { chrome | drawer = False }, NoEffect )


closed : Chrome -> ( Chrome, Effect )
closed chrome =
    if chrome.drawer then
        ( { chrome | drawer = False }, FocusOn "nav-open" )

    else
        ( chrome, NoEffect )
