module Page.Workspace exposing (Model, Msg, init, title, update, view)

{-| `/w/<slug>`: a workspace. The server's door has let only a member
serve this page; the page reads the workspace behind the same door
(`GET /papi/workspaces/<slug>`) and shows its name and an honest empty
state: the chat, its threads and cards, arrive in a later part of v2.
-}

import Api
import Api.Workspaces as Workspaces
import Html exposing (Html)
import Html.Attributes exposing (class, id)
import Session exposing (Place, Session)


type State
    = Loading
    | Loaded Place
    | Missing
    | Failed String


type alias Model =
    { slug : String
    , state : State
    }


type Msg
    = Got (Result Api.Error Place)


init : Session -> String -> ( Model, Cmd Msg )
init session slug =
    ( { slug = slug, state = Loading }, Workspaces.fetch session slug Got )


update : Msg -> Model -> Model
update (Got result) model =
    case result of
        Ok place ->
            { model | state = Loaded place }

        Err error ->
            if Api.errorCode error == "not_found" then
                { model | state = Missing }

            else
                { model | state = Failed (Api.errorMessage error) }


title : Model -> Maybe String
title model =
    case model.state of
        Loaded place ->
            Just (place.name ++ " · Aveline")

        Missing ->
            Just "Not found · Aveline"

        _ ->
            Nothing


view : Model -> Html msg
view model =
    case model.state of
        Loading ->
            Html.section [ id "workspace", class "av-section" ] [ Html.div [ class "av-h1-held" ] [] ]

        Loaded place ->
            Html.section [ id "workspace", class "av-section" ]
                [ Html.div [ class "av-ws-head" ]
                    [ Html.h1 [ id "workspace-name", class "av-h1" ] [ Html.text place.name ]
                    , Html.span [ id "workspace-role", class "av-role-tag" ] [ Html.text (Session.roleLabel place.role) ]
                    ]
                , Html.div [ id "workspace-empty", class "av-blank" ]
                    [ Html.p [ class "av-blank-title" ] [ Html.text "No threads yet" ]
                    , Html.p [ class "av-blank-note" ] [ Html.text "The chat with this workspace's agents arrives in the next part of Aveline v2." ]
                    ]
                ]

        Missing ->
            Html.p [ id "not-found", class "av-missing" ] [ Html.text "Nothing is here." ]

        Failed message ->
            Html.p [ class "av-missing" ] [ Html.text message ]
