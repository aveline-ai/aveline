port module Workspace.Camera exposing
    ( Answer(..)
    , Msg(..)
    , Shot
    , State
    , Where
    , cleanPath
    , contextLine
    , decode
    , hintFor
    , hintMs
    , init
    , subscriptions
    , update
    , view
    )

{-| The camera a host may put in its bar, on a touch-first device: the
reader takes a screenshot with their own device and copies it; a tap on
the camera reads it from the clipboard (`assets/js/workspace_camera.js`, in
the tap's own click handler) and the host opens a new Workspace thread with
it attached (`Workspace.Page.compose`) and a line saying where the camera
was tapped ("Page: /games/123456 · 390×844 · dark", then any lines the
host adds). With no picture nothing opens: a hint under the camera says
why (`hintFor`) and goes by itself after `hintMs`. The site never draws or
captures anything of the page.

Only a role-holder should ever see it: draw `view` and listen to
`subscriptions` only for one (and never while an operator views another
account), so for anyone else nothing of it is in the page and nothing
ever reads. The sheet shows it only where the main pointer is a finger
(`(hover: none) and (pointer: coarse)`), and the reader asks the same
query: a desktop drops or pastes into the composer instead.

The host keeps a `State` in its model, maps `Msg`, and on `update`'s
`Just shot` navigates to the Workspace's Inbox and hands the shot to
`Workspace.Page.compose`.

-}

import File exposing (File)
import Html exposing (Html)
import Html.Attributes exposing (attribute, class, id, type_)
import Html.Events exposing (onClick)
import Json.Decode as D
import Process
import Task
import Workspace.Icon as Icon


{-| The read's answer (`workspace_camera.js`): the file or null, why not,
and where the camera was tapped.
-}
port workspaceCameraAnswer : (D.Value -> msg) -> Sub msg


{-| What a tap gives a new thread: the screenshot and the line saying
where the camera was tapped.
-}
type alias Shot =
    { file : File
    , context : String
    }


type Answer
    = Screenshot Shot
      -- nothing to attach, and why, as the hint says it (`hintFor`)
    | NoScreenshot String


{-| Where the reader was when they tapped, as the page measured it then.
-}
type alias Where =
    { path : String
    , width : Int
    , height : Int
    , scheme : String
    }


{-| The camera in the bar: busy while the clipboard is read, and the hint
under it with its number (only the newest hint's timer takes it away).
-}
type alias State =
    { busy : Bool
    , hint : Maybe ( Int, String )
    , hints : Int
    }


init : State
init =
    { busy = False, hint = Nothing, hints = 0 }


type Msg
    = Pressed
    | Answered D.Value
    | HintGone Int


{-| How long the hint stays.
-}
hintMs : Float
hintMs =
    2600


{-| A tap marks the camera busy (the read itself started in the tap's own
handler, in `workspace_camera.js`, so Safari counts the gesture); a new
tap starts a new read, so a read nobody answers never holds it. The
answer: a screenshot (`Just shot`: the host opens the Workspace with it),
or the hint. `extra` are the host's own lines for the caption ("board:
midnight"), after the page, the size and the scheme.
-}
update : List String -> Msg -> State -> ( State, Cmd Msg, Maybe Shot )
update extra msg state =
    case msg of
        Pressed ->
            ( { state | busy = True, hint = Nothing }, Cmd.none, Nothing )

        Answered value ->
            case decode extra value of
                Screenshot shot ->
                    ( { state | busy = False, hint = Nothing }, Cmd.none, Just shot )

                NoScreenshot why ->
                    let
                        n =
                            state.hints + 1
                    in
                    ( { state | busy = False, hint = Just ( n, why ), hints = n }
                    , Task.perform (\_ -> HintGone n) (Process.sleep hintMs)
                    , Nothing
                    )

        HintGone n ->
            if Maybe.map Tuple.first state.hint == Just n then
                ( { state | hint = Nothing }, Cmd.none, Nothing )

            else
                ( state, Cmd.none, Nothing )


{-| The read's answers. Listen only for a role-holder.
-}
subscriptions : Sub Msg
subscriptions =
    workspaceCameraAnswer Answered


{-| The port's answer, with the host's extra caption lines. Anything it
cannot read is no screenshot.
-}
decode : List String -> D.Value -> Answer
decode extra value =
    case
        ( D.decodeValue (D.field "file" (D.nullable File.decoder)) value
        , D.decodeValue whereDecoder value
        )
    of
        ( Ok (Just file), Ok at ) ->
            Screenshot { file = file, context = contextLine extra at }

        _ ->
            NoScreenshot
                (D.decodeValue (D.field "reason" D.string) value
                    |> Result.withDefault ""
                    |> hintFor
                )


{-| What the hint says for the read's reason: a refusal explains itself
apart from a clipboard with no picture on it.
-}
hintFor : String -> String
hintFor reason =
    case reason of
        "refused" ->
            "Allow clipboard access"

        "unfocused" ->
            "Tap the camera again"

        "file" ->
            "Copy the picture, not the file"

        _ ->
            "Copy a screenshot first"


whereDecoder : D.Decoder Where
whereDecoder =
    D.map4 Where
        (D.field "path" D.string)
        (D.field "width" D.int)
        (D.field "height" D.int)
        (D.field "scheme" D.string)


{-| "Page: /games/123456 · 390×844 · dark", then the host's own lines.
The path alone (`cleanPath`), never a query or a fragment.
-}
contextLine : List String -> Where -> String
contextLine extra at =
    String.join " · "
        (List.filter ((/=) "")
            ([ "Page: " ++ cleanPath at.path
             , if at.width > 0 && at.height > 0 then
                String.fromInt at.width ++ "×" ++ String.fromInt at.height

               else
                ""
             , if at.scheme == "dark" || at.scheme == "light" then
                at.scheme

               else
                ""
             ]
                ++ extra
            )
        )


{-| The path as it may be written into a thread: no query and no fragment,
and a sign-in link's token (`/login/:token`) left out. A thread is not the
place to find out that an address carries a secret.
-}
cleanPath : String -> String
cleanPath raw =
    let
        path =
            raw
                |> String.split "?"
                |> List.head
                |> Maybe.withDefault ""
                |> String.split "#"
                |> List.head
                |> Maybe.withDefault ""
    in
    if path == "" || not (String.startsWith "/" path) then
        "/"

    else if String.startsWith "/login/" path then
        "/login/…"

    else
        path


{-| The camera in the bar: an icon button in a slot of its own width,
shown on a touch-first device only (`workspace.css`, `.av-camera`). While
the clipboard is read it is marked busy (only the cursor says so). With no
screenshot a small hint floats under it (absolutely placed, so nothing
moves) until its timer takes it away; its tooltip steps aside meanwhile,
so the two never sit on each other. The ids (`nav-camera`,
`nav-camera-hint`) are the ones `workspace_camera.js` listens for.
-}
view : State -> Html Msg
view state =
    Html.div [ class "av-camera" ]
        [ Html.button
            ([ type_ "button"
             , id "nav-camera"
             , class "av-camera-btn"
             , attribute "aria-label" "Screenshot to the Workspace"
             , attribute "aria-busy"
                (if state.busy then
                    "true"

                 else
                    "false"
                )
             , onClick Pressed
             ]
                ++ (if state.hint == Nothing then
                        [ attribute "data-tip" "Screenshot to the Workspace" ]

                    else
                        []
                   )
            )
            [ Icon.icon "camera" Icon.S20 ]
        , Html.div [ class "av-camera-hint", id "nav-camera-hint", attribute "role" "status", attribute "aria-live" "polite" ]
            (case state.hint of
                Just ( _, words ) ->
                    [ Html.text words ]

                Nothing ->
                    []
            )
        ]
