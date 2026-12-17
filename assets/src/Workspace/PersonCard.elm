module Workspace.PersonCard exposing (Msg(..), Open, Place, Side(..), beside, buttonView, cardId, fromId, hovered, place, view)

{-| Who someone is (docs/client.md, "A person's card"): their photo large,
their name, their role here now, whether they are online, the time where they are, since when they
are here and who invited them, and the way to them in Team. Someone no
longer here: their initial, and that.

One card, opened two ways. **Hovered**: a mouse rests on a picture or a name
anywhere (`Ui.Person`, `Workspace.PersonHover`); it takes no focus, covers
no one's press and goes as the mouse leaves. **Pinned**: their picture or
name at the head of their messages is pressed; it has the focus, and keeps
it until it is closed. A press while it is hovered pins it where it stands.

It is drawn from the people the page already has, so it is whole as it
opens and goes on being true while it is open (a photo changed, a role, or
they leave). Beside the one pressed or pointed at and never over them,
whole on the screen however near its edge they are; a sheet at the bottom
of a phone. It floats: nothing under it moves.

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
import Workspace.PersonHover as Hover
import Workspace.Route as Route
import Workspace.Time as WTime


{-| Whose card, the button it was pinned from (Nothing: it is hovered), and
where they are on the screen.
-}
type alias Open =
    { id : String
    , name : String
    , from : Maybe String
    , spot : Hover.Spot
    }


{-| The card under the mouse.
-}
hovered : Hover.Target -> Open
hovered on =
    { id = on.id, name = on.name, from = Nothing, spot = on.spot }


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


{-| What the composer stands in (`Workspace.Page`).
-}
footId : String
footId =
    "av-foot"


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
    Task.map2 Tuple.pair
        (Browser.Dom.getElement from)
        (Browser.Dom.getElement footId |> Task.map (\foot -> Just (foot.element.y - foot.viewport.y)) |> Task.onError (\_ -> Task.succeed Nothing))
        |> Task.attempt
            (\found ->
                case found of
                    Ok ( { element, viewport }, foot ) ->
                        let
                            x =
                                element.x - viewport.x
                        in
                        toMsg
                            (Placed
                                { id = person.id
                                , name = person.name
                                , from = Just from
                                , spot = { x = x, y = element.y - viewport.y, w = element.width, h = element.height, left = x, right = x + element.width, vw = viewport.width, vh = viewport.height, floor = Maybe.withDefault viewport.height foot }
                                }
                            )

                    Err _ ->
                        nothing
            )


{-| A person at the head of their messages: the picture and the name, one
button, which pins their card.
-}
buttonView : { open : Bool, from : String, person : Person.Shown } -> Html Msg
buttonView b =
    Html.button
        ([ A.type_ "button"
         , A.attribute "data-pins" ""
         , class "av-person-btn"
         , id b.from
         , A.attribute "aria-haspopup" "dialog"
         , A.attribute "aria-expanded"
            (if b.open then
                "true"

             else
                "false"
            )
         , E.onClick (Pressed { id = b.person.id, name = b.person.name } b.from)
         ]
            ++ Person.hovers b.person
        )
        [ Person.view Person.S24 b.person
        , Html.span [ class "av-name" ] [ Html.text b.person.name ]
        , Person.spoken b.person
        ]


type alias Place =
    { across : Float, side : Side }


{-| Whether the card hangs from `Down` pixels under the window's top, or
stands `Up` pixels over its foot.
-}
type Side
    = Down Float
    | Up Float


{-| Where the card goes: beside the row they stand in, level with them, at
its right if there is room and else at its left; else under them or over
them. In the window's lower half it goes up from them: beside them, its foot
is level with theirs. So the one pointed at stays in sight and under the
pointer, and the way down from them to the composer is free.
-}
beside : Hover.Spot -> Place
beside spot =
    let
        gap =
            8

        width =
            264

        margin =
            12

        low =
            spot.y + spot.h / 2 >= spot.vh / 2

        level =
            if low then
                Up (spot.vh - spot.y - spot.h)

            else
                Down spot.y
    in
    if spot.right + gap + width <= spot.vw - margin then
        { across = spot.right + gap, side = level }

    else if spot.left - gap - width >= margin then
        { across = spot.left - gap - width, side = level }

    else
        { across = clamp margin (max margin (spot.vw - margin - width)) spot.x
        , side =
            if low then
                Up (spot.vh - spot.y + gap)

            else
                Down (spot.y + spot.h + gap)
        }


{-| The card, and, pinned, the layer under it that closes it. The card is the
same element hovered or pinned, so pinning it redraws nothing.
-}
view : { pageBase : String, zone : Time.Zone, src : Maybe String, here : Maybe W.Someone, online : Maybe Bool } -> Open -> Html Msg
view ctx open =
    let
        name =
            ctx.here |> Maybe.map .name |> Maybe.withDefault open.name

        pinned =
            open.from /= Nothing

        at =
            beside open.spot

        -- The composer's, and a gap over it; none where there is none.
        foot =
            max 0 (open.spot.vh - open.spot.floor - 4)

        ( above, below ) =
            case at.side of
                Down px ->
                    ( px, 0 )

                Up px ->
                    ( 0, px - foot )

        -- The spot is 12px in from the window's edges.
        room side px =
            Html.div [ class "av-person-room", A.style side (String.fromFloat (max 0 (px - 12)) ++ "px") ] []

        link =
            if ctx.here == Nothing then
                cardId

            else
                linkId

        trap to =
            if pinned then
                Focus.trap (Wrapped to)

            else
                Html.text ""

        -- Hovered, it is the mouse's alone: a screen reader and the
        -- keyboard have the press.
        manner =
            if pinned then
                [ A.tabindex -1, A.attribute "role" "dialog", A.attribute "aria-modal" "true", A.attribute "aria-label" name ]

            else
                [ A.attribute "aria-hidden" "true" ]
    in
    Html.div []
        [ if pinned then
            Html.div [ class "av-person-scrim", E.onClick Closed, A.attribute "aria-hidden" "true" ] []

          else
            Html.text ""

        -- Rooms push it to its place, and give way where there is less than
        -- that: it is never measured, and never off the screen.
        , Html.div [ class "av-person-spot" ]
            [ room "width" at.across
            , Html.div [ class "av-person-column", classList [ ( "is-up", below > 0 ) ] ]
                [ room "height" above

                -- Outside it: the card has the focus itself as it opens.
                , trap link
                , Html.div ([ class "av-person-card", id cardId, A.attribute "data-at" (String.fromFloat open.spot.x ++ "," ++ String.fromFloat open.spot.y) ] ++ manner)
                    [ Person.still Person.Large { id = open.id, name = name, src = ctx.src, online = False }
                    , Html.div [ class "av-person-words" ] (words ctx open name)
                    ]
                , trap cardId
                , room "height" below

                -- The last to give way.
                , Html.div [ class "av-person-room is-foot", A.style "height" (String.fromFloat foot ++ "px") ] []
                ]
            ]
        ]


words : { a | pageBase : String, zone : Time.Zone, here : Maybe W.Someone, online : Maybe Bool } -> Open -> String -> List (Html Msg)
words ctx open name =
    let
        title role =
            Html.p [ class "av-person-title" ] (Html.span [ class "av-person-name" ] [ Html.text name ] :: role)

        -- Nothing until it is known.
        state online =
            case online of
                Just True ->
                    Html.span [ class "av-person-state is-online" ] [ Html.text "Online" ]

                Just False ->
                    Html.span [ class "av-person-state" ] [ Html.text "Away" ]

                Nothing ->
                    Html.text ""

        fact line =
            Html.p [ class "av-person-fact" ] [ Html.text line ]
    in
    case ctx.here of
        Nothing ->
            [ title [], fact "No longer in this workspace" ]

        Just p ->
            List.concat
                [ [ title [ Html.span [ class "av-role", classList [ ( "is-owner", p.role == "owner" ) ] ] [ Html.text (String.toUpper p.role) ], state ctx.online ] ]
                , p.zone |> Maybe.map (\zone -> [ Html.node "av-local-time" [ class "av-person-fact", A.attribute "zone" zone ] [] ]) |> Maybe.withDefault []
                , if p.joinedAt > 0 then
                    [ fact ("Here since " ++ WTime.date ctx.zone p.joinedAt) ]

                  else
                    []
                , p.invitedBy |> Maybe.map (\by -> [ fact ("Invited by " ++ by) ]) |> Maybe.withDefault []
                , [ Html.a
                        (class "av-person-link"
                            :: id linkId
                            :: A.href (Route.toPath ctx.pageBase (Route.TeamMember open.id))
                            :: (if open.from == Nothing then
                                    [ A.tabindex -1 ]

                                else
                                    []
                               )
                        )
                        [ Html.text "See in Team" ]
                  ]
                ]
