module Ui.Dialog exposing (Config, view)

{-| The one dialog frame: a sheet over a dimmed page, the heading in the
small caps eyebrow with a plain close across from it, and whatever the
dialog says under that. One frame, so no two dialogs can drift apart.

A tap on the dimmed page closes it (so does Escape: `Main`), and the layer
scrolls inside itself when the sheet is taller than the screen, as on a
phone held sideways. It floats over the page: opening it moves nothing.

-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, id, type_)
import Html.Events exposing (onClick)
import Svg
import Svg.Attributes as SvgAttr


type alias Config msg =
    { id : String
    , closeId : String
    , label : String
    , heading : String
    , onClose : msg
    }


view : Config msg -> List (Html msg) -> Html msg
view config content =
    Html.div [ id config.id, class "dlg" ]
        [ Html.div [ class "dlg-scrim", onClick config.onClose, attribute "aria-hidden" "true" ] []
        , Html.div
            [ class "dlg-sheet"
            , attribute "role" "dialog"
            , attribute "aria-modal" "true"
            , attribute "aria-label" config.label
            ]
            (Html.div [ class "dlg-head" ]
                [ Html.h2 [ class "dlg-eyebrow" ] [ Html.text config.heading ]
                , Html.button
                    [ type_ "button"
                    , id config.closeId
                    , class "dlg-x"
                    , attribute "aria-label" "Close"
                    , attribute "data-tip" "Close"
                    , onClick config.onClose
                    ]
                    [ Svg.svg
                        [ SvgAttr.viewBox "0 0 24 24"
                        , SvgAttr.width "18"
                        , SvgAttr.height "18"
                        , SvgAttr.fill "none"
                        , SvgAttr.stroke "currentColor"
                        , SvgAttr.strokeWidth "2"
                        , SvgAttr.strokeLinecap "round"
                        , attribute "aria-hidden" "true"
                        ]
                        [ Svg.path [ SvgAttr.d "M6 6l12 12M18 6L6 18" ] [] ]
                    ]
                ]
                :: content
            )
        ]
