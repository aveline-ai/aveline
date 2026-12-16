module Workspace.Menu exposing (Membership, Role(..), decoder, dot, roleFromString)

{-| What the host app's chrome needs to draw the way into the Workspace:
the reader's role and how many threads have news from the agent they have
not read; and the app's dot.

The host reads it from its own "who am I" answer, as the server half
gives it: `{"role": "owner" | "member", "unread": 3}`, present only for a
role-holder, and never while an operator views another account. The host
draws the menu row (and the camera, `Workspace.Camera`) only when it is
there, and every Workspace door asks the server again: this only draws the
way.

-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList)
import Json.Decode as D exposing (Decoder)


type Role
    = Owner
    | Member


type alias Membership =
    { role : Role
    , unread : Int
    }


roleFromString : String -> Maybe Role
roleFromString s =
    case s of
        "owner" ->
            Just Owner

        "member" ->
            Just Member

        _ ->
            Nothing


{-| `{role, unread}`; a role that is neither owner nor member fails.
-}
decoder : Decoder Membership
decoder =
    D.map2 Membership
        (D.field "role" D.string
            |> D.andThen
                (\s ->
                    case roleFromString s of
                        Just role ->
                            D.succeed role

                        Nothing ->
                            D.fail ("not a Workspace role: " ++ s)
                )
        )
        (D.oneOf [ D.field "unread" D.int, D.succeed 0 ])


{-| The app's dot for "something to read there": always drawn (it keeps its
room, so nothing moves), lit or not. The switcher's and the phone's menu
button's (`Ui.Shell`); what it says is in its button's name.
-}
dot : Bool -> Html msg
dot lit =
    Html.span
        [ class "av-menu-dot"
        , classList [ ( "is-on", lit ) ]
        , attribute "aria-hidden" "true"
        ]
        []
