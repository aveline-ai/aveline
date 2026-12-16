module Workspace.Connections exposing (Conn, Model, Msg, Test, init, lost, needsPassword, testWords, update, view)

{-| The Connections panel of a workspace's settings (`Workspace.Settings`):
the Postgres databases its saved queries read, through read-only logins
(decision 4; docs/queries.md).

  - **An owner**: every connection (its name, what it is for, its host,
    port and database, how many queries use it), Add a connection (a
    name, what it is for, the URL template with `<password>` where the
    password goes, a write-only password, why), Edit (what it is, its
    URL; a URL that dials elsewhere or as someone else, or with a weaker
    sslmode, needs the password again: a saved password goes only to the
    address it was entered for), Rotate its password (write only: no door
    ever answers one), Test (the guard's findings, said as sentences), and
    Delete (refused while a query names it).
  - **A member**: the names and hosts, read only (the server answers the
    writes to an owner alone).

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as A exposing (class, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Workspace.Config exposing (Config)
import Workspace.Http as Api


type alias Conn =
    { name : String
    , description : String
    , host : String
    , port_ : Int
    , database : String
    , queries : Int
    , url : Maybe String
    , hasPassword : Bool
    }


{-| The guard's report on a connection (`POST connections/:name/test`).
-}
type alias Test =
    { reachable : Bool
    , tls : Bool
    , off : Maybe String
    , warnings : List String
    , server : Maybe String
    , error : Maybe String
    }


type Load
    = Loading
    | Loaded (List Conn)
    | Failed String


type alias Form =
    { name : String, description : String, url : String, password : String, why : String, busy : Bool, error : Maybe String }


{-| What a connection's row is doing: nothing, being edited, its
password being rotated, its deletion being confirmed, or busy.
-}
type Acting
    = Idle
    | Editing EditForm
    | Rotating { password : String, busy : Bool, error : Maybe String }
    | Deleting { busy : Bool, error : Maybe String }


{-| An edit of a connection: what it is, its URL, a password (required
when the URL readdresses it: `needsPassword`), why. `was` is the URL as
the edit opened it.
-}
type alias EditForm =
    { was : String, description : String, url : String, password : String, why : String, busy : Bool, error : Maybe String }


type TestState
    = Testing
    | Tested Test
    | TestFailed String


type alias Model =
    { config : Config
    , list : Load
    , adding : Maybe Form
    , acting : Dict String Acting
    , tests : Dict String TestState
    }


type Msg
    = GotList (Result Api.Error (List Conn))
    | OpenAdd
    | CancelAdd
    | Field String String
    | Add
    | Added (Result Api.Error Conn)
    | AskEdit Conn
    | EditField String String String
    | SaveEdit String
    | Saved String (Result Api.Error Conn)
    | AskRotate String
    | RotatePassword String String
    | Rotate String
    | Rotated String (Result Api.Error Conn)
    | AskDelete String
    | Cancel String
    | Delete String
    | Deleted String (Result Api.Error ())
    | RunTest String
    | GotTest String (Result Api.Error Test)


init : Config -> ( Model, Cmd Msg )
init config =
    ( { config = config, list = Loading, adding = Nothing, acting = Dict.empty, tests = Dict.empty }
    , fetch config
    )


fetch : Config -> Cmd Msg
fetch config =
    Api.get config (config.apiBase ++ "/connections") (D.field "connections" (D.list connDecoder)) GotList


connDecoder : D.Decoder Conn
connDecoder =
    D.map8 Conn
        (D.field "name" D.string)
        (D.oneOf [ D.field "description" D.string, D.succeed "" ])
        (D.oneOf [ D.field "host" D.string, D.succeed "" ])
        (D.oneOf [ D.field "port" D.int, D.succeed 5432 ])
        (D.oneOf [ D.field "database" D.string, D.succeed "" ])
        (D.oneOf [ D.field "queries" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "url" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "has_password" D.bool, D.succeed False ])


testDecoder : D.Decoder Test
testDecoder =
    D.map6 Test
        (D.oneOf [ D.field "reachable" D.bool, D.succeed False ])
        (D.oneOf [ D.field "tls" D.bool, D.succeed False ])
        (D.oneOf [ D.field "off" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "warnings" (D.list D.string), D.succeed [] ])
        (D.oneOf [ D.field "server" (D.nullable D.string), D.succeed Nothing ])
        (D.oneOf [ D.field "error" (D.nullable D.string), D.succeed Nothing ])


post : Model -> String -> List ( String, Enc.Value ) -> D.Decoder a -> (Result Api.Error a -> Msg) -> Cmd Msg
post model path body decoder toMsg =
    Api.post model.config (model.config.apiBase ++ "/connections" ++ path) (Enc.object body) decoder toMsg


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotList (Ok conns) ->
            ( { model | list = Loaded conns }, Cmd.none )

        GotList (Err e) ->
            ( { model | list = Failed (Api.errorMessage e) }, Cmd.none )

        OpenAdd ->
            ( { model | adding = Just { name = "", description = "", url = "postgres://reader:<password>@host:5432/db", password = "", why = "", busy = False, error = Nothing } }, Cmd.none )

        CancelAdd ->
            ( { model | adding = Nothing }, Cmd.none )

        Field key value ->
            ( { model | adding = Maybe.map (setField key value) model.adding }, Cmd.none )

        Add ->
            case model.adding of
                Just f ->
                    if f.busy then
                        ( model, Cmd.none )

                    else
                        ( { model | adding = Just { f | busy = True, error = Nothing } }
                        , post model
                            ""
                            [ ( "name", Enc.string f.name ), ( "description", Enc.string f.description ), ( "url", Enc.string f.url ), ( "password", Enc.string f.password ), ( "why", Enc.string f.why ) ]
                            (D.field "connection" connDecoder)
                            Added
                        )

                Nothing ->
                    ( model, Cmd.none )

        Added (Ok _) ->
            -- The password leaves the model with the form.
            ( { model | adding = Nothing }, fetch model.config )

        Added (Err e) ->
            ( { model | adding = Maybe.map (\f -> { f | busy = False, error = Just (Api.errorMessage e) }) model.adding }, Cmd.none )

        AskEdit c ->
            let
                url =
                    Maybe.withDefault "" c.url
            in
            ( setActing c.name (Editing { was = url, description = c.description, url = url, password = "", why = "", busy = False, error = Nothing }) model, Cmd.none )

        EditField name key value ->
            case Dict.get name model.acting of
                Just (Editing f) ->
                    ( setActing name (Editing (setEditField key value f)) model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        SaveEdit name ->
            case Dict.get name model.acting of
                Just (Editing f) ->
                    if f.busy || (needsPassword f.was f.url && f.password == "") then
                        ( model, Cmd.none )

                    else
                        ( setActing name (Editing { f | busy = True, error = Nothing }) model
                        , post model
                            ("/" ++ name)
                            ([ ( "description", Enc.string f.description ), ( "url", Enc.string f.url ) ]
                                ++ (if f.password == "" then
                                        []

                                    else
                                        [ ( "password", Enc.string f.password ) ]
                                   )
                                ++ (if String.trim f.why == "" then
                                        []

                                    else
                                        [ ( "why", Enc.string f.why ) ]
                                   )
                            )
                            (D.field "connection" connDecoder)
                            (Saved name)
                        )

                _ ->
                    ( model, Cmd.none )

        Saved name (Ok _) ->
            -- The password leaves the model with the form.
            ( setActing name Idle model, fetch model.config )

        Saved name (Err e) ->
            case Dict.get name model.acting of
                Just (Editing f) ->
                    ( setActing name (Editing { f | busy = False, error = Just (Api.errorMessage e) }) model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        AskRotate name ->
            ( setActing name (Rotating { password = "", busy = False, error = Nothing }) model, Cmd.none )

        RotatePassword name value ->
            case Dict.get name model.acting of
                Just (Rotating r) ->
                    ( setActing name (Rotating { r | password = value }) model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        Rotate name ->
            case Dict.get name model.acting of
                Just (Rotating r) ->
                    ( setActing name (Rotating { r | busy = True, error = Nothing }) model
                    , post model ("/" ++ name ++ "/password") [ ( "password", Enc.string r.password ) ] (D.field "connection" connDecoder) (Rotated name)
                    )

                _ ->
                    ( model, Cmd.none )

        Rotated name (Ok _) ->
            ( setActing name Idle model, fetch model.config )

        Rotated name (Err e) ->
            case Dict.get name model.acting of
                Just (Rotating r) ->
                    ( setActing name (Rotating { r | busy = False, error = Just (Api.errorMessage e) }) model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        AskDelete name ->
            ( setActing name (Deleting { busy = False, error = Nothing }) model, Cmd.none )

        Cancel name ->
            ( setActing name Idle model, Cmd.none )

        Delete name ->
            ( setActing name (Deleting { busy = True, error = Nothing }) model
            , post model ("/" ++ name ++ "/delete") [] (D.succeed ()) (Deleted name)
            )

        Deleted name (Ok ()) ->
            ( setActing name Idle model, fetch model.config )

        Deleted name (Err e) ->
            ( setActing name (Deleting { busy = False, error = Just (Api.errorMessage e) }) model, Cmd.none )

        RunTest name ->
            ( { model | tests = Dict.insert name Testing model.tests }
            , post model ("/" ++ name ++ "/test") [] (D.field "test" testDecoder) (GotTest name)
            )

        GotTest name (Ok t) ->
            ( { model | tests = Dict.insert name (Tested t) model.tests }, Cmd.none )

        GotTest name (Err e) ->
            ( { model | tests = Dict.insert name (TestFailed (Api.errorMessage e)) model.tests }, Cmd.none )


setActing : String -> Acting -> Model -> Model
setActing name acting model =
    { model | acting = Dict.insert name acting model.acting }


setField : String -> String -> Form -> Form
setField key value f =
    case key of
        "name" ->
            { f | name = value, error = Nothing }

        "description" ->
            { f | description = value, error = Nothing }

        "url" ->
            { f | url = value, error = Nothing }

        "password" ->
            { f | password = value, error = Nothing }

        "why" ->
            { f | why = value, error = Nothing }

        _ ->
            f


setEditField : String -> String -> EditForm -> EditForm
setEditField key value f =
    case key of
        "description" ->
            { f | description = value, error = Nothing }

        "url" ->
            { f | url = value, error = Nothing }

        "password" ->
            { f | password = value, error = Nothing }

        "why" ->
            { f | why = value, error = Nothing }

        _ ->
            f


{-| Whether an edit from the URL `was` to `now` needs the password again
(the server's rule, `Aveline.Queries.Commands.readdressed?/2`, said
plainly): anything before the `?` changed (the user, host, port or
database), or a weaker sslmode. The server decides; this only says so
before the press.
-}
needsPassword : String -> String -> Bool
needsPassword was now =
    let
        ( wasBase, wasTls ) =
            address was

        ( nowBase, nowTls ) =
            address now
    in
    String.trim was /= String.trim now && (wasBase /= nowBase || nowTls < wasTls)


address : String -> ( String, Int )
address url =
    case String.split "?" (String.trim url) of
        base :: query :: _ ->
            ( base, tlsRank query )

        base :: [] ->
            ( base, 1 )

        [] ->
            ( "", 1 )


tlsRank : String -> Int
tlsRank query =
    case String.split "=" (String.toLower query) of
        [ "sslmode", "disable" ] ->
            0

        [ "sslmode", "verify-full" ] ->
            2

        _ ->
            1


{-| The guard's findings, as sentences a person reads.
-}
testWords : Test -> List String
testWords t =
    (if t.reachable then
        "Reached the database"
            ++ (case t.server of
                    Just server ->
                        " (" ++ server ++ ")"

                    Nothing ->
                        ""
               )
            ++ (if t.tls then
                    ", over TLS."

                else
                    ", without TLS."
               )

     else
        "Could not reach the database"
            ++ (case t.error of
                    Just e ->
                        ": " ++ e

                    Nothing ->
                        "."
               )
    )
        :: (case t.off of
                Just why ->
                    [ "Queries are off on it: " ++ why ]

                Nothing ->
                    if t.reachable then
                        [ "Queries may run on it: its login is read-only." ]

                    else
                        []
           )
        ++ t.warnings


view : { owner : Bool } -> Model -> List (Html Msg)
view who model =
    case model.list of
        Loading ->
            [ Html.div [ class "av-skel" ] [] ]

        Failed e ->
            [ Html.p [ class "av-kn-refused" ] [ Html.text e ] ]

        Loaded conns ->
            Html.p [ class "av-agent-quiet" ]
                [ Html.text "The databases this workspace's saved queries read, each through a read-only login. A password is kept encrypted and never shown again." ]
                :: (if List.isEmpty conns then
                        [ Html.p [ class "av-agent-quiet", id "settings-no-connections" ] [ Html.text "No connection yet." ] ]

                    else
                        [ Html.ul [ class "av-conns", id "settings-connections" ] (List.map (row who model) conns) ]
                   )
                ++ (if who.owner then
                        [ addView model ]

                    else
                        [ Html.p [ class "av-agent-quiet" ] [ Html.text "An owner adds and changes connections." ] ]
                   )


row : { owner : Bool } -> Model -> Conn -> Html Msg
row who model c =
    Html.li [ class "av-conn", id ("conn-" ++ c.name) ]
        ([ Html.div [ class "av-conn-head" ]
            [ Html.strong [ class "av-conn-name" ] [ Html.text c.name ]
            , Html.span [ class "av-conn-where" ] [ Html.text (c.host ++ ":" ++ String.fromInt c.port_ ++ "/" ++ c.database) ]
            ]
         , if c.description == "" then
            Html.text ""

           else
            Html.p [ class "av-conn-desc" ] [ Html.text c.description ]
         ]
            ++ (if who.owner then
                    ownerRow model c

                else
                    []
               )
        )


ownerRow : Model -> Conn -> List (Html Msg)
ownerRow model c =
    [ Html.p [ class "av-conn-meta" ]
        [ Html.text
            ((case c.url of
                Just url ->
                    url ++ " · "

                Nothing ->
                    ""
             )
                ++ String.fromInt c.queries
                ++ (if c.queries == 1 then
                        " query"

                    else
                        " queries"
                   )
                ++ (if c.hasPassword then
                        ""

                    else
                        " · no password set"
                   )
            )
        ]
    , case Dict.get c.name model.acting |> Maybe.withDefault Idle of
        Idle ->
            Html.div [ class "av-agent-token-row" ]
                [ Html.button [ A.type_ "button", class "av-agent-btn", id ("conn-test-" ++ c.name), A.disabled (Dict.get c.name model.tests == Just Testing), E.onClick (RunTest c.name) ] [ Html.text "Test" ]
                , Html.button [ A.type_ "button", class "av-agent-btn", id ("conn-edit-" ++ c.name), E.onClick (AskEdit c) ] [ Html.text "Edit" ]
                , Html.button [ A.type_ "button", class "av-agent-btn", id ("conn-rotate-" ++ c.name), E.onClick (AskRotate c.name) ] [ Html.text "Rotate password" ]
                , Html.button [ A.type_ "button", class "av-link-btn", id ("conn-delete-" ++ c.name), E.onClick (AskDelete c.name) ] [ Html.text "Delete" ]
                ]

        Editing f ->
            editView c.name f

        Rotating r ->
            Html.div [ class "av-conn-act" ]
                [ Html.input [ A.type_ "password", A.attribute "autocomplete" "new-password", class "av-input av-doc-field", id ("conn-password-" ++ c.name), A.placeholder "The new password", A.value r.password, E.onInput (RotatePassword c.name) ] []
                , Html.div [ class "av-agent-token-row" ]
                    [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id ("conn-rotate-save-" ++ c.name), A.disabled r.busy, E.onClick (Rotate c.name) ] [ Html.text "Save the password" ]
                    , Html.button [ A.type_ "button", class "av-agent-btn", E.onClick (Cancel c.name) ] [ Html.text "Cancel" ]
                    ]
                , errorLine r.error
                ]

        Deleting d ->
            Html.div [ class "av-conn-act" ]
                [ Html.p [ class "av-agent-warn" ] [ Html.text ("Delete " ++ c.name ++ "? A connection a query still names cannot be deleted.") ]
                , Html.div [ class "av-agent-token-row" ]
                    [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id ("conn-delete-yes-" ++ c.name), A.disabled d.busy, E.onClick (Delete c.name) ] [ Html.text "Delete" ]
                    , Html.button [ A.type_ "button", class "av-agent-btn", E.onClick (Cancel c.name) ] [ Html.text "Keep it" ]
                    ]
                , errorLine d.error
                ]
    , case Dict.get c.name model.tests of
        Just Testing ->
            Html.p [ class "av-conn-test", id ("conn-test-result-" ++ c.name) ] [ Html.text "Testing…" ]

        Just (Tested t) ->
            Html.ul [ class "av-conn-test", id ("conn-test-result-" ++ c.name) ] (List.map (\w -> Html.li [] [ Html.text w ]) (testWords t))

        Just (TestFailed e) ->
            Html.p [ class "av-conn-test is-error", id ("conn-test-result-" ++ c.name) ] [ Html.text e ]

        Nothing ->
            Html.text ""
    ]


editView : String -> EditForm -> Html Msg
editView name f =
    let
        required =
            needsPassword f.was f.url

        input key label kind value =
            Html.div [ class "av-conn-field" ]
                [ Html.label [ class "av-doc-label", A.for ("conn-edit-" ++ key ++ "-" ++ name) ] [ Html.text label ]
                , Html.input
                    ([ id ("conn-edit-" ++ key ++ "-" ++ name), class "av-input av-doc-field", A.type_ kind, A.value value, E.onInput (EditField name key) ]
                        ++ (if kind == "password" then
                                [ A.attribute "autocomplete" "new-password", A.required required, A.attribute "aria-describedby" ("conn-edit-pw-why-" ++ name) ]

                            else
                                []
                           )
                    )
                    []
                ]

        -- Both sentences hold the same grid cell, the one not said hidden,
        -- so the form keeps its height whichever is shown.
        hint on words =
            Html.span
                [ class
                    (if on then
                        "av-conn-pw-line"

                     else
                        "av-conn-pw-line is-off"
                    )
                , A.attribute "aria-hidden"
                    (if on then
                        "false"

                     else
                        "true"
                    )
                ]
                [ Html.text words ]
    in
    Html.div [ class "av-conn-act", id ("conn-edit-form-" ++ name) ]
        [ input "description" "What it is" "text" f.description
        , input "url" "URL" "text" f.url
        , input "password" "Password" "password" f.password
        , Html.p [ class "av-doc-meta av-doc-hint av-conn-pw-why", id ("conn-edit-pw-why-" ++ name) ]
            [ hint (not required) "Leave it empty to keep the saved password."
            , hint required "Required: this URL dials elsewhere, as someone else, or with weaker TLS, so give the password again. A saved password goes only to the address it was entered for."
            ]
        , input "why" "Why" "text" f.why
        , Html.div [ class "av-agent-token-row" ]
            [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id ("conn-edit-save-" ++ name), A.disabled (f.busy || (required && f.password == "")), E.onClick (SaveEdit name) ] [ Html.text "Save" ]
            , Html.button [ A.type_ "button", class "av-agent-btn", E.onClick (Cancel name) ] [ Html.text "Cancel" ]
            ]
        , errorLine f.error
        ]


errorLine : Maybe String -> Html msg
errorLine error =
    Html.p [ class "av-doc-error-line", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" error) ]


addView : Model -> Html Msg
addView model =
    case model.adding of
        Nothing ->
            Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "conn-add", E.onClick OpenAdd ] [ Html.text "Add a connection" ]

        Just f ->
            Html.div [ class "av-agent-card", id "conn-form" ]
                [ field "name" "Name" "Lowercase letters, digits and hyphens: what a query names." f.name "text"
                , field "description" "What it is" "" f.description "text"
                , field "url" "URL" "With <password> where the password goes: postgres://reader:<password>@host:5432/db" f.url "text"
                , field "password" "Password" "Write only: kept encrypted, never shown again." f.password "password"
                , field "why" "Why" "" f.why "text"
                , Html.div [ class "av-agent-token-row" ]
                    [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "conn-add-save", A.disabled f.busy, E.onClick Add ] [ Html.text "Add" ]
                    , Html.button [ A.type_ "button", class "av-agent-btn", E.onClick CancelAdd ] [ Html.text "Cancel" ]
                    ]
                , errorLine f.error
                ]


field : String -> String -> String -> String -> String -> Html Msg
field key label hint value kind =
    Html.div [ class "av-conn-field" ]
        [ Html.label [ class "av-doc-label", A.for ("conn-new-" ++ key) ] [ Html.text label ]
        , Html.input
            ([ id ("conn-new-" ++ key), class "av-input av-doc-field", A.type_ kind, A.value value, E.onInput (Field key) ]
                ++ (if kind == "password" then
                        [ A.attribute "autocomplete" "new-password" ]

                    else
                        []
                   )
            )
            []
        , if hint == "" then
            Html.text ""

          else
            Html.p [ class "av-doc-meta av-doc-hint" ] [ Html.text hint ]
        ]


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`Workspace.Page.receive`).
-}
lost : Msg -> Maybe ( String, Api.Error )
lost msg =
    case msg of
        Added r ->
            Api.lost "a connection was not added" r

        Saved _ r ->
            Api.lost "a connection was not saved" r

        Rotated _ r ->
            Api.lost "a connection's password was not changed" r

        Deleted _ r ->
            Api.lost "a connection was not deleted" r

        _ ->
            Nothing
