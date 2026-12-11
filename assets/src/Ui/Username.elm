module Ui.Username exposing (Model, Msg, init, update, view)

{-| The username a new account was given, on the win, with the way to
change it: "You'll show up as user42 · Change". The account shows up by
this name everywhere, never by its email.

Shown only for an account this sign-in made; a returning account already
has the name it chose. One box of one height whether it reads the name or
edits it (`.un-box`), with the error's line reserved under it, so what
sits below never moves when Change is pressed or a refusal lands.

-}

import Api
import Api.Auth as Auth
import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, id, type_, value)
import Html.Events exposing (onClick, onInput, onSubmit)
import Session exposing (Session, User)
import Ui.Focus as Focus


type alias Model =
    { name : String
    , editing : Bool
    , draft : String
    , saving : Bool
    , error : Maybe String
    }


type Msg
    = PressedChange
    | DraftChanged String
    | Submitted
    | PressedCancel
    | Saved (Result Api.Error User)
    | Focused


{-| Nothing to show unless this sign-in made the account and named it.
-}
init : Auth.SignedIn -> Maybe Model
init signedIn =
    if signedIn.new then
        Just { name = signedIn.user.username, editing = False, draft = signedIn.user.username, saving = False, error = Nothing }

    else
        Nothing


fieldId : String
fieldId =
    "username-field"


{-| The account after a rename, so the page can show the new name at once.
-}
update : Session -> Msg -> Model -> ( Model, Cmd Msg, Maybe User )
update session msg model =
    case msg of
        PressedChange ->
            ( { model | editing = True, draft = model.name, error = Nothing }
            , Focus.after fieldId Focused
            , Nothing
            )

        DraftChanged draft ->
            ( { model | draft = draft, error = Nothing }, Cmd.none, Nothing )

        Submitted ->
            if String.trim model.draft == model.name then
                ( { model | editing = False, error = Nothing }, Cmd.none, Nothing )

            else if model.saving then
                ( model, Cmd.none, Nothing )

            else
                ( { model | saving = True, error = Nothing }
                , Auth.rename session (String.trim model.draft) Saved
                , Nothing
                )

        PressedCancel ->
            ( { model | editing = False, error = Nothing }, Cmd.none, Nothing )

        Saved (Ok user) ->
            ( { model
                | name = user.username
                , editing = False
                , saving = False
              }
            , Cmd.none
            , Just user
            )

        Saved (Err error) ->
            ( { model | saving = False, error = Just (Api.errorMessage error) }
            , Focus.after fieldId Focused
            , Nothing
            )

        Focused ->
            ( model, Cmd.none, Nothing )


view : Model -> Html Msg
view model =
    Html.div [ id "username", class "un" ]
        [ if model.editing then
            Html.form [ id "username-form", class "un-box un-edit", onSubmit Submitted ]
                [ Html.label [ class "sr-only", Html.Attributes.for fieldId ] [ Html.text "Your username" ]
                , Html.input
                    [ id fieldId
                    , type_ "text"
                    , value model.draft
                    , onInput DraftChanged
                    , Html.Attributes.maxlength 24
                    , attribute "autocomplete" "username"
                    , attribute "autocapitalize" "off"
                    , attribute "spellcheck" "false"
                    , class "fm-field un-field"
                    ]
                    []
                , Html.button
                    [ type_ "submit"
                    , id "username-save"
                    , class "fm-btn un-save"
                    , Html.Attributes.disabled model.saving
                    ]
                    [ Html.text "Save" ]
                , Html.button
                    [ type_ "button"
                    , id "username-cancel"
                    , class "fm-link un-cancel"
                    , onClick PressedCancel
                    ]
                    [ Html.text "Keep" ]
                ]

          else
            Html.p [ id "username-line", class "un-box un-line" ]
                [ Html.span [ class "un-says" ] [ Html.text "You'll show up as " ]
                , Html.span [ id "username-name", class "un-name" ] [ Html.text model.name ]
                , Html.span [ class "un-dot", attribute "aria-hidden" "true" ] [ Html.text "·" ]
                , Html.button
                    [ type_ "button", id "username-change", class "fm-link", onClick PressedChange ]
                    [ Html.text "Change" ]
                ]
        , Html.p
            [ id "username-error"
            , class "fm-error"
            , classList [ ( "is-empty", model.error == Nothing ) ]
            , attribute "role" "alert"
            ]
            [ Html.text (Maybe.withDefault "" model.error) ]
        ]
