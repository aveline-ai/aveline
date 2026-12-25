module Workspace.Logo exposing (Model, Msg(..), heard, init, lost, update, view)

{-| The settings' "Workspace" panel, an owner's: the workspace's logo (the
small square shown wherever the workspace is: the switcher, home's list).
The logo now, or Aveline's mark where there is none; Upload logo (one PNG,
JPEG or WebP, 6 MB at most: the phone's photo picker offers its photos);
Remove; who set or removed it, and when. A refusal is said in place. The
server decides what a logo is, by the file's bytes; the checks here only
spare a doomed upload.
-}

import File exposing (File)
import File.Select
import Html exposing (Html)
import Html.Attributes as A exposing (class, id)
import Html.Events as E
import Http
import Json.Decode as D
import Ui.Logo
import Workspace.Config exposing (Config)
import Workspace.Http as Api
import Workspace.Time as WTime


{-| The logo's version (Nothing: none) and its newest change.
-}
type alias Facts =
    { logo : Maybe Int
    , change : Maybe Change
    }


type alias Change =
    { kind : String, by : String, at : Int }


type Load
    = Loading
    | Loaded Facts
    | Failed String


type alias Model =
    { config : Config
    , facts : Load
    , busy : Bool
    , error : Maybe String
    }


type Msg
    = Got (Result Api.Error Facts)
    | Pick
    | Picked File
    | Changed (Result Api.Error Facts)
    | Remove


{-| The types a logo may be (the server sniffs the bytes; this is what the
picker offers).
-}
types : List String
types =
    [ "image/png", "image/jpeg", "image/webp" ]


maxBytes : Int
maxBytes =
    6000000


init : Config -> ( Model, Cmd Msg )
init config =
    ( { config = config, facts = Loading, busy = False, error = Nothing }, fetch config )


fetch : Config -> Cmd Msg
fetch config =
    Api.get config (config.apiBase ++ "/logo") factsDecoder Got


factsDecoder : D.Decoder Facts
factsDecoder =
    D.map2 Facts
        (D.field "logo" (D.nullable D.int))
        (D.field "change"
            (D.nullable
                (D.map3 Change
                    (D.field "kind" D.string)
                    (D.oneOf [ D.at [ "by", "name" ] D.string, D.succeed "someone" ])
                    (D.field "at_ms" D.int)
                )
            )
        )


{-| Someone changed the logo (the lobby said so): the panel reads who and
when again.
-}
heard : Model -> ( Model, Cmd Msg )
heard model =
    ( model, fetch model.config )


{-| The model, what to do, and the logo's version when it just changed
here (`Just Nothing`: removed), for the bar to show at once.
-}
update : Msg -> Model -> ( Model, Cmd Msg, Maybe (Maybe Int) )
update msg model =
    case msg of
        Got (Ok facts) ->
            ( { model | facts = Loaded facts }, Cmd.none, Nothing )

        Got (Err e) ->
            case model.facts of
                Loaded _ ->
                    ( model, Cmd.none, Nothing )

                _ ->
                    ( { model | facts = Failed (Api.errorMessage e) }, Cmd.none, Nothing )

        Pick ->
            ( model, File.Select.file types Picked, Nothing )

        Picked file ->
            if not (List.member (File.mime file) types) then
                ( { model | error = Just "A logo is a PNG, JPEG or WebP image." }, Cmd.none, Nothing )

            else if File.size file > maxBytes then
                ( { model | error = Just "A logo is 6 MB at most." }, Cmd.none, Nothing )

            else
                ( { model | busy = True, error = Nothing }
                , Api.sendParts model.config (model.config.apiBase ++ "/logo") [ Http.filePart "logo" file ] factsDecoder Changed
                , Nothing
                )

        Remove ->
            ( { model | busy = True, error = Nothing }
            , Api.send model.config "DELETE" (model.config.apiBase ++ "/logo") Nothing factsDecoder Changed
            , Nothing
            )

        Changed (Ok facts) ->
            ( { model | busy = False, facts = Loaded facts }, Cmd.none, Just facts.logo )

        Changed (Err e) ->
            ( { model | busy = False, error = Just (Api.errorMessage e) }, Cmd.none, Nothing )


view : { now : Int, slug : String, id : String, name : String } -> Model -> List (Html Msg)
view who model =
    let
        logo =
            case model.facts of
                Loaded facts ->
                    facts.logo

                _ ->
                    Nothing
    in
    [ Html.p [ class "av-agent-quiet" ]
        [ Html.text "The logo is the small square beside this workspace's name, so you can tell your workspaces apart at a glance. Everyone in the workspace sees it; nobody outside it can." ]
    , Html.div [ class "av-logo-panel" ]
        [ Html.span [ id "logo-current" ] [ Ui.Logo.tile Ui.Logo.Large { slug = who.slug, logo = logo, id = who.id, name = who.name } ]
        , Html.div [ class "av-logo-panel-side" ]
            [ Html.p [ class "av-agent-quiet av-logo-panel-line", id "logo-facts" ] [ Html.text (factsLine who.now model.facts) ]
            , Html.div [ class "av-agent-token-row" ]
                [ Html.button [ A.type_ "button", class "av-agent-btn is-primary", id "logo-upload", A.disabled (model.busy || model.facts == Loading), E.onClick Pick ]
                    [ Html.text
                        (if model.busy then
                            "Working…"

                         else
                            "Upload logo"
                        )
                    ]
                , if logo /= Nothing then
                    Html.button [ A.type_ "button", class "av-agent-btn", id "logo-remove", A.disabled model.busy, E.onClick Remove ] [ Html.text "Remove" ]

                  else
                    Html.text ""
                ]
            ]
        ]
    , Html.p [ class "av-agent-quiet" ] [ Html.text "A PNG, JPEG or WebP, 6 MB at most. It is shown square: a square image fits best." ]

    -- always laid out, so a refusal moves nothing
    , Html.p [ class "av-doc-error-line", id "logo-error", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" model.error) ]
    ]


factsLine : Int -> Load -> String
factsLine now load =
    case load of
        Loading ->
            ""

        Failed e ->
            e

        Loaded facts ->
            case ( facts.logo, facts.change ) of
                ( Just _, Just change ) ->
                    "Set by " ++ change.by ++ ", " ++ WTime.ago now change.at ++ "."

                ( Nothing, Just change ) ->
                    if change.kind == "removed" then
                        "No logo: removed by " ++ change.by ++ ", " ++ WTime.ago now change.at ++ ". " ++ standsIn

                    else
                        "No logo yet. " ++ standsIn

                _ ->
                    "No logo yet. " ++ standsIn


standsIn : String
standsIn =
    "The workspace's first letter, on a colour of its own, stands in."


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`Workspace.Page.receive`).
-}
lost : Msg -> Maybe String
lost msg =
    case msg of
        Changed r ->
            Api.lost "the logo was not changed" r

        _ ->
            Nothing
