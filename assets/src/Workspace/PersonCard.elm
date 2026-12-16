module Workspace.PersonCard exposing (Msg(..), Open, buttonView, cardId, fromId, place, view)

{-| Who someone is, after a press on their picture or their name in a
thread (docs/client.md, "A person's card"): their photo large, their name,
their role here now, since when they are here and who invited them, and
the way to them in Team. Someone no longer here: their initial, and that.

It is drawn from the people the page already has, so it is whole as it
opens and goes on being true while it is open (a photo changed, a role, or
they leave). Beside the picture pressed, whole on the screen however near
its foot that was; a sheet at the bottom of a phone. It floats: nothing
under it moves.

-}

import Browser.Dom
import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Task
import Time
import Ui.Focus as Focus
import Ui.Person as Person
import Workspace.Api as W
import Workspace.Route as Route
import Workspace.Time as WTime


{-| Whose card, the button it was opened from, and where that is on the
screen.
-}
type alias Open =
    { id : String
    , name : String
    , from : String
    , x : Float
    , y : Float
    }


{-| `Pressed`: a person's button, by its id. `Placed`: it was found there.
`Wrapped`: Tab came to the card's edge.
-}
type Msg
    = Pressed W.Named String
    | Placed Open
    | Closed
    | Wrapped String


cardId : String
cardId =
    "av-person-card"


linkId : String
linkId =
    "av-person-team"


{-| The button of the group that begins with this message.
-}
fromId : Int -> String
fromId messageId =
    "av-person-" ++ String.fromInt messageId


{-| Where the button pressed is, then the card. A button gone by then opens
nothing.
-}
place : (Msg -> msg) -> msg -> W.Named -> String -> Cmd msg
place toMsg nothing person from =
    Browser.Dom.getElement from
        |> Task.attempt
            (\found ->
                case found of
                    Ok { element, viewport } ->
                        toMsg (Placed { id = person.id, name = person.name, from = from, x = element.x - viewport.x, y = element.y - viewport.y })

                    Err _ ->
                        nothing
            )


{-| A person at the head of their messages: the picture and the name, one
button.
-}
buttonView : { open : Bool, from : String, person : W.Named, src : Maybe String } -> Html Msg
buttonView b =
    Html.button
        [ A.type_ "button"
        , class "av-person-btn"
        , id b.from
        , A.attribute "aria-haspopup" "dialog"
        , A.attribute "aria-expanded"
            (if b.open then
                "true"

             else
                "false"
            )
        , E.onClick (Pressed b.person b.from)
        ]
        [ Person.view Person.S24 { id = b.person.id, name = b.person.name, src = b.src }
        , Html.span [ class "av-name" ] [ Html.text b.person.name ]
        ]


{-| The card, and the layer under it that closes it.
-}
view : { pageBase : String, zone : Time.Zone, src : Maybe String, here : Maybe W.Someone } -> Open -> Html Msg
view ctx open =
    let
        name =
            ctx.here |> Maybe.map .name |> Maybe.withDefault open.name

        room side px =
            Html.div [ class "av-person-room", A.style side (String.fromFloat (max 0 px) ++ "px") ] []

        link =
            if ctx.here == Nothing then
                cardId

            else
                linkId
    in
    Html.div []
        [ Html.div [ class "av-person-scrim", E.onClick Closed, A.attribute "aria-hidden" "true" ] []

        -- Two rooms push it beside the picture, and give way where there is
        -- less than that: it is never measured, and never off the screen.
        , Html.div [ class "av-person-spot" ]
            [ room "width" (open.x + 20)
            , Html.div [ class "av-person-column" ]
                [ room "height" (open.y - 12)

                -- Outside it: the card has the focus itself as it opens.
                , Focus.trap (Wrapped link)
                , Html.div
                    [ class "av-person-card"
                    , id cardId
                    , A.tabindex -1
                    , A.attribute "role" "dialog"
                    , A.attribute "aria-modal" "true"
                    , A.attribute "aria-label" name
                    ]
                    [ Person.view Person.Large { id = open.id, name = name, src = ctx.src }
                    , Html.div [ class "av-person-words" ] (words ctx open name)
                    ]
                , Focus.trap (Wrapped cardId)
                ]
            ]
        ]


words : { a | pageBase : String, zone : Time.Zone, here : Maybe W.Someone } -> Open -> String -> List (Html Msg)
words ctx open name =
    let
        title role =
            Html.p [ class "av-person-title" ] (Html.span [ class "av-person-name" ] [ Html.text name ] :: role)

        fact line =
            Html.p [ class "av-person-fact" ] [ Html.text line ]
    in
    case ctx.here of
        Nothing ->
            [ title [], fact "No longer in this workspace" ]

        Just p ->
            List.concat
                [ [ title [ Html.span [ class "av-role", classList [ ( "is-owner", p.role == "owner" ) ] ] [ Html.text (String.toUpper p.role) ] ] ]
                , if p.joinedAt > 0 then
                    [ fact ("Here since " ++ WTime.date ctx.zone p.joinedAt) ]

                  else
                    []
                , p.invitedBy |> Maybe.map (\by -> [ fact ("Invited by " ++ by) ]) |> Maybe.withDefault []
                , [ Html.a [ class "av-person-link", id linkId, A.href (Route.toPath ctx.pageBase (Route.TeamMember open.id)) ] [ Html.text "See in Team" ] ]
                ]
