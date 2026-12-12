module Ui.Chrome exposing (Chrome, Effect(..), Msg(..), init, update)

{-| The workspace frame's own state, apart from the page's: whether the
phone's drawer is open and whether the sidebar is collapsed (remembered
per browser). Pure: a message in, the state and one effect out; `Main`
runs the effect (a focus, the browser's memory).

  - Opening the drawer moves focus into it (the switcher, its first
    control); closing it (the scrim, Escape) gives focus back to the menu
    button that opened it.
  - Choosing a section, or any move to another address, closes it.
  - The collapse toggle flips the sidebar and asks the browser to
    remember it.

-}


type alias Chrome =
    { drawer : Bool
    , collapsed : Bool
    }


type Msg
    = OpenDrawer
    | CloseDrawer
    | PressedEscape
    | Picked
    | Navigated
    | ToggledCollapse


type Effect
    = NoEffect
    | FocusOn String
    | Remember Bool


{-| The drawer shut; the sidebar collapsed as this browser remembers it.
-}
init : Bool -> Chrome
init collapsed =
    { drawer = False, collapsed = collapsed }


update : Msg -> Chrome -> ( Chrome, Effect )
update msg chrome =
    case msg of
        OpenDrawer ->
            ( { chrome | drawer = True }, FocusOn "workspace-button" )

        CloseDrawer ->
            closed chrome

        PressedEscape ->
            closed chrome

        Picked ->
            ( { chrome | drawer = False }, NoEffect )

        Navigated ->
            ( { chrome | drawer = False }, NoEffect )

        ToggledCollapse ->
            ( { chrome | collapsed = not chrome.collapsed }, Remember (not chrome.collapsed) )


closed : Chrome -> ( Chrome, Effect )
closed chrome =
    if chrome.drawer then
        ( { chrome | drawer = False }, FocusOn "nav-open" )

    else
        ( chrome, NoEffect )
