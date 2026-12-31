module Workspace.QueriesPane exposing
    ( Context
    , Item
    , Listing
    , Model
    , Msg(..)
    , Query
    , chart
    , columnView
    , detailOpen
    , detailView
    , init
    , lost
    , onQueries
    , show
    , update
    )

{-| Saved queries, inside Docs (`<pageBase>/docs/queries`; docs/client.md,
"Queries"): the list; a query's page (its SQL in the mono face, Run as the
one primary action, the result as a ruled table, the docs that use it);
its editor (the why beside Save); its history with Restore. And the runs
every chart on the page shares: one request a query, asked when its first
chart comes into view, "Run again" asking afresh.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Ui.Field as Field
import Ui.TextArea as TextArea
import Workspace.Actor as Actor
import Workspace.Chart as Chart exposing (RunState(..))
import Workspace.Config exposing (Config)
import Workspace.Http as Api
import Workspace.Icon as Icon
import Workspace.Route as Route exposing (DocsAt(..))
import Workspace.Time as WTime


type alias Context =
    { config : Config, now : Int }


{-| Who wrote a version (`Workspace.Actor.Writer`).
-}
type alias By =
    Actor.Writer


{-| A query in the rail: its name, what it answers, the connection it runs
on, how many docs chart it.
-}
type alias Item =
    { name : String, description : String, connection : String, docs : Int, deleted : Bool }


type alias Query =
    { name : String
    , description : String
    , sql : String
    , version : Int
    , latest : Int
    , deleted : Bool
    , why : String
    , by : By
    , atMs : Int

    -- The connection it runs on (a name), and whether it is gone (the
    -- query cannot run until it names another)
    , connection : String
    , connectionGone : Bool
    }


type Load a
    = Waiting
    | Got a
    | Failed String


type alias Draft =
    { name : String
    , description : String
    , sql : String
    , connection : String
    , why : String
    , base : Maybe Int
    , busy : Bool
    , error : Maybe String
    }


{-| The list door's answer: the queries, and whether queries may run on
this database role (`off`: why not, for everyone; `warnings`: for an
owner).
-}
type alias Listing =
    { items : List Item, off : Maybe String, warnings : List String }


type alias Model =
    { at : DocsAt
    , list : Load (List Item)
    , off : Maybe String
    , warnings : List String
    , filter : String
    , query : Load Query
    , docs : Load (List ( String, String ))
    , history : Load (List Query)
    , drafts : Dict String Draft
    , runs : Dict String RunState
    , acting : Maybe String
    , deleting : Maybe { why : String, busy : Bool, error : Maybe String }

    -- The workspace's connections (names), for the editor's choice
    , connections : List String
    }


type Msg
    = GotList (Result Api.Error Listing)
    | GotQuery String (Result Api.Error Query)
    | GotDocs String (Result Api.Error (List ( String, String )))
    | GotHistory String (Result Api.Error (List Query))
    | Filtered String
    | Seen String
    | Again String
    | GotRun String (Result Api.Error RunState)
    | DraftName String
    | DraftDescription String
    | DraftSql String
    | DraftConnection String
    | GotConnections (Result Api.Error (List String))
    | DraftWhy String
    | Save
    | Saved String (Result Api.Error Query)
    | Discard
    | Restore String Int
    | Restored (Result Api.Error Query)
    | AskDelete Bool
    | DeleteWhy String
    | Delete String
    | Deleted (Result Api.Error Query)


init : Model
init =
    { at = QueryList
    , list = Waiting
    , off = Nothing
    , warnings = []
    , filter = ""
    , query = Waiting
    , docs = Waiting
    , history = Waiting
    , drafts = Dict.empty
    , runs = Dict.empty
    , acting = Nothing
    , deleting = Nothing
    , connections = []
    }


{-| Whether an address is the queries'.
-}
onQueries : DocsAt -> Bool
onQueries at =
    case at of
        QueryList ->
            True

        QueryNew ->
            True

        QueryPage _ ->
            True

        QueryEdit _ ->
            True

        QueryHistory _ ->
            True

        _ ->
            False


show : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
show ctx at model0 =
    let
        model =
            { model0 | at = at, acting = Nothing, deleting = Nothing }

        withList ( m, cmd ) =
            if m.list == Waiting || at == QueryList then
                ( m, Cmd.batch [ cmd, fetchList ctx, fetchConnections ctx ] )

            else
                ( m, cmd )
    in
    withList <|
        case at of
            QueryNew ->
                ( { model | drafts = Dict.update "" (Maybe.withDefault (blank Nothing Nothing) >> Just) model.drafts }, Cmd.none )

            QueryPage name ->
                let
                    ( asked, runCmd ) =
                        ask ctx name False model
                in
                ( { asked | query = Waiting, docs = Waiting }
                , Cmd.batch [ fetchQuery ctx name, fetchDocs ctx name, runCmd ]
                )

            QueryEdit name ->
                ( { model | query = Waiting }, fetchQuery ctx name )

            QueryHistory name ->
                ( { model | history = Waiting }, fetchHistory ctx name )

            _ ->
                ( model, Cmd.none )


blank : Maybe Query -> Maybe Int -> Draft
blank query base =
    case query of
        Just q ->
            { name = q.name, description = q.description, sql = q.sql, connection = q.connection, why = "", base = base, busy = False, error = Nothing }

        Nothing ->
            { name = "", description = "", sql = "", connection = "", why = "", base = Nothing, busy = False, error = Nothing }


detailOpen : Model -> Bool
detailOpen model =
    model.at /= QueryList



-- HTTP


apiOf : Context -> String
apiOf ctx =
    ctx.config.apiBase ++ "/queries"


fetchList : Context -> Cmd Msg
fetchList ctx =
    Api.get ctx.config
        (apiOf ctx)
        (D.map3 Listing
            (D.field "queries" (D.list itemDecoder))
            (D.maybe (D.field "off" D.string))
            (D.oneOf [ D.field "warnings" (D.list D.string), D.succeed [] ])
        )
        GotList


fetchQuery : Context -> String -> Cmd Msg
fetchQuery ctx name =
    Api.get ctx.config (apiOf ctx ++ "/" ++ name) (D.field "query" queryDecoder) (GotQuery name)


fetchDocs : Context -> String -> Cmd Msg
fetchDocs ctx name =
    Api.get ctx.config
        (apiOf ctx ++ "/" ++ name ++ "/docs")
        (D.field "docs" (D.list (D.map2 Tuple.pair (D.field "slug" D.string) (D.field "title" D.string))))
        (GotDocs name)


fetchHistory : Context -> String -> Cmd Msg
fetchHistory ctx name =
    Api.get ctx.config (apiOf ctx ++ "/" ++ name ++ "/history") (D.field "versions" (D.list queryDecoder)) (GotHistory name)


itemDecoder : D.Decoder Item
itemDecoder =
    D.map5 Item
        (D.field "name" D.string)
        (D.field "description" D.string)
        (D.oneOf [ D.field "connection" (D.nullable D.string) |> D.map (Maybe.withDefault ""), D.succeed "" ])
        (D.field "docs" D.int)
        (D.field "deleted" D.bool)


{-| The workspace's connections, by name (`GET connections`).
-}
fetchConnections : Context -> Cmd Msg
fetchConnections ctx =
    Api.get ctx.config
        (ctx.config.apiBase ++ "/connections")
        (D.field "connections" (D.list (D.field "name" D.string)))
        GotConnections


queryDecoder : D.Decoder Query
queryDecoder =
    D.map8 Query
        (D.field "name" D.string)
        (D.field "description" D.string)
        (D.field "sql" D.string)
        (D.field "version" D.int)
        (D.field "latest" D.int)
        (D.field "deleted" D.bool)
        (D.field "why" D.string)
        (D.field "by" Actor.writerDecoder)
        |> D.andThen
            (\q ->
                D.map3 q
                    (D.field "at_ms" D.int)
                    (D.oneOf [ D.field "connection" (D.nullable D.string) |> D.map (Maybe.withDefault ""), D.succeed "" ])
                    (D.oneOf [ D.field "connection_gone" D.bool, D.succeed False ])
            )


{-| Ask for a query's rows: once a page for a query (charts naming the same
one share it), or afresh (Run again).
-}
ask : Context -> String -> Bool -> Model -> ( Model, Cmd Msg )
ask ctx name fresh model =
    if not fresh && Dict.member name model.runs then
        ( model, Cmd.none )

    else
        ( { model | runs = Dict.insert name Running model.runs }
        , Api.post ctx.config
            (apiOf ctx ++ "/" ++ name ++ "/run")
            (Enc.object [ ( "fresh", Enc.bool fresh ) ])
            Chart.runDecoder
            (GotRun name)
        )



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update ctx msg model =
    let
        path at =
            Just (Route.toPath ctx.config.pageBase (Route.Docs at))

        key =
            case model.at of
                QueryEdit n ->
                    Just n

                QueryNew ->
                    Just ""

                _ ->
                    Nothing

        withDraft f =
            case key |> Maybe.andThen (\k -> Dict.get k model.drafts |> Maybe.map (Tuple.pair k)) of
                Just ( k, d ) ->
                    ( { model | drafts = Dict.insert k (f d) model.drafts }, Cmd.none, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        loaded result =
            case result of
                Ok v ->
                    Got v

                Err e ->
                    Failed
                        (if Api.errorCode e == "not_found" then
                            "No saved query is named so."

                         else
                            Api.errorMessage e
                        )
    in
    case msg of
        GotList result ->
            let
                ( off, warnings ) =
                    case result of
                        Ok listing ->
                            ( listing.off, listing.warnings )

                        Err _ ->
                            ( model.off, model.warnings )
            in
            ( { model | list = loaded (Result.map .items result), off = off, warnings = warnings }, Cmd.none, Nothing )

        GotQuery name result ->
            let
                drafts =
                    case ( model.at, result ) of
                        ( QueryEdit n, Ok q ) ->
                            if n == name && not (Dict.member n model.drafts) then
                                Dict.insert n (blank (Just q) (Just q.version)) model.drafts

                            else
                                model.drafts

                        _ ->
                            model.drafts
            in
            ( { model | query = loaded result, drafts = drafts }, Cmd.none, Nothing )

        GotDocs _ result ->
            ( { model | docs = loaded result }, Cmd.none, Nothing )

        GotHistory _ result ->
            ( { model | history = loaded result }, Cmd.none, Nothing )

        Filtered words ->
            ( { model | filter = words }, Cmd.none, Nothing )

        Seen name ->
            let
                ( next, cmd ) =
                    ask ctx name False model
            in
            ( next, cmd, Nothing )

        Again name ->
            let
                ( next, cmd ) =
                    ask ctx name True model
            in
            ( next, cmd, Nothing )

        GotRun name result ->
            let
                state =
                    case result of
                        Ok s ->
                            s

                        Err e ->
                            if Api.errorCode e == "queries_off" then
                                Off (Api.errorMessage e)

                            else
                                Refused
                                    (case Api.errorCode e of
                                        "not_found" ->
                                            "No saved query is named " ++ name ++ "."

                                        "deleted" ->
                                            "The query " ++ name ++ " is deleted."

                                        _ ->
                                            Api.errorMessage e
                                    )
            in
            ( { model | runs = Dict.insert name state model.runs }, Cmd.none, Nothing )

        DraftName v ->
            withDraft (\d -> { d | name = String.toLower v, error = Nothing })

        DraftDescription v ->
            withDraft (\d -> { d | description = v, error = Nothing })

        DraftSql v ->
            withDraft (\d -> { d | sql = v, error = Nothing })

        DraftConnection v ->
            withDraft (\d -> { d | connection = v, error = Nothing })

        GotConnections (Ok names) ->
            ( { model | connections = names }, Cmd.none, Nothing )

        GotConnections (Err _) ->
            ( model, Cmd.none, Nothing )

        DraftWhy v ->
            withDraft (\d -> { d | why = v, error = Nothing })

        Save ->
            case key |> Maybe.andThen (\k -> Dict.get k model.drafts |> Maybe.map (Tuple.pair k)) of
                Just ( k, d ) ->
                    if d.busy then
                        ( model, Cmd.none, Nothing )

                    else if String.trim d.why == "" then
                        ( { model | drafts = Dict.insert k { d | error = Just "Say why, in a line: it is kept in the query's history." } model.drafts }, Cmd.none, Nothing )

                    else
                        let
                            ( url, body ) =
                                case d.base of
                                    Just b ->
                                        ( apiOf ctx ++ "/" ++ k
                                        , [ ( "base", Enc.int b ), ( "description", Enc.string d.description ), ( "sql", Enc.string d.sql ), ( "connection", Enc.string d.connection ), ( "why", Enc.string d.why ) ]
                                        )

                                    Nothing ->
                                        ( apiOf ctx
                                        , [ ( "name", Enc.string d.name ), ( "description", Enc.string d.description ), ( "sql", Enc.string d.sql ), ( "connection", Enc.string d.connection ), ( "why", Enc.string d.why ) ]
                                        )
                        in
                        ( { model | drafts = Dict.insert k { d | busy = True, error = Nothing } model.drafts }
                        , Api.post ctx.config url (Enc.object body) (D.field "query" queryDecoder) (Saved k)
                        , Nothing
                        )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Saved k result ->
            case result of
                Ok q ->
                    ( { model | drafts = Dict.remove k model.drafts, runs = Dict.remove q.name model.runs, query = Got q }
                    , fetchList ctx
                    , path (QueryPage q.name)
                    )

                Err e ->
                    ( { model | drafts = Dict.update k (Maybe.map (\d -> { d | busy = False, error = Just (Api.errorMessage e) })) model.drafts }, Cmd.none, Nothing )

        Discard ->
            case key of
                Just k ->
                    ( { model | drafts = Dict.remove k model.drafts }
                    , Cmd.none
                    , if k == "" then
                        path QueryList

                      else
                        path (QueryPage k)
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Restore name n ->
            if model.acting /= Nothing then
                ( model, Cmd.none, Nothing )

            else
                ( { model | acting = Just name }
                , Api.post ctx.config
                    (apiOf ctx ++ "/" ++ name ++ "/restore")
                    (Enc.object [ ( "version", Enc.int n ), ( "why", Enc.string ("Restored v" ++ String.fromInt n ++ ".") ) ])
                    (D.field "query" queryDecoder)
                    Restored
                , Nothing
                )

        AskDelete on ->
            ( { model
                | deleting =
                    if on then
                        Just { why = "", busy = False, error = Nothing }

                    else
                        Nothing
              }
            , Cmd.none
            , Nothing
            )

        DeleteWhy w ->
            ( { model | deleting = Maybe.map (\d -> { d | why = w, error = Nothing }) model.deleting }, Cmd.none, Nothing )

        Delete name ->
            case model.deleting of
                Just d ->
                    if String.trim d.why == "" then
                        ( { model | deleting = Just { d | error = Just "Say why, in a line: it is kept in the query's history." } }, Cmd.none, Nothing )

                    else if d.busy then
                        ( model, Cmd.none, Nothing )

                    else
                        ( { model | deleting = Just { d | busy = True } }
                        , Api.post ctx.config (apiOf ctx ++ "/" ++ name ++ "/delete") (Enc.object [ ( "why", Enc.string d.why ) ]) (D.field "query" queryDecoder) Deleted
                        , Nothing
                        )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Deleted result ->
            case result of
                Ok q ->
                    ( { model | deleting = Nothing, query = Got q, runs = Dict.remove q.name model.runs }, fetchList ctx, Nothing )

                Err e ->
                    ( { model | deleting = Maybe.map (\d -> { d | busy = False, error = Just (Api.errorMessage e) }) model.deleting }, Cmd.none, Nothing )

        Restored result ->
            case result of
                Ok q ->
                    ( { model | acting = Nothing, runs = Dict.remove q.name model.runs }, Cmd.none, path (QueryPage q.name) )

                Err e ->
                    ( { model | acting = Nothing, history = Failed (Api.errorMessage e) }, Cmd.none, Nothing )



-- VIEW


{-| A chart block in a doc, sharing this pane's runs.
-}
chart : Context -> Model -> (Msg -> msg) -> String -> Html msg
chart ctx model wrap =
    Chart.view
        { now = ctx.now
        , onSeen = Seen >> wrap
        , onAgain = Again >> wrap
        , run = \name -> Dict.get name model.runs
        }


ranLine : Context -> Model -> String -> String
ranLine ctx model name =
    case Dict.get name model.runs of
        Just (Ran r) ->
            "ran " ++ WTime.ago ctx.now r.atMs

        Just (Chart.Failed _ at) ->
            "failed " ++ WTime.ago ctx.now at

        Just Running ->
            "running..."

        _ ->
            "not run here yet"


docs : Int -> String
docs n =
    if n == 1 then
        "in 1 doc"

    else
        "in " ++ String.fromInt n ++ " docs"


{-| Whether queries are off for this app: the list said so, or a run of
`name` was refused as off. Then nothing offers to run.
-}
isOff : Model -> String -> Bool
isOff model name =
    model.off
        /= Nothing
        || (case Dict.get name model.runs of
                Just (Off _) ->
                    True

                _ ->
                    False
           )


{-| Queries off on this database role (why, for everyone), and the
owners' warnings.
-}
statusView : Model -> List (Html Msg)
statusView model =
    (case model.off of
        Just why ->
            [ Html.p [ class "av-kn-refused", id "av-queries-off", A.attribute "role" "status" ] [ Html.text why ] ]

        Nothing ->
            []
    )
        ++ List.map (\w -> Html.p [ class "av-kn-note av-queries-warning" ] [ Html.text w ]) model.warnings


columnView : Context -> Model -> List (Html Msg)
columnView ctx model =
    [ Html.div [ class "av-kn-search", A.attribute "role" "search" ]
        [ Html.label [ class "av-sr-only", A.for "av-queries-q" ] [ Html.text "Search queries" ]
        , Icon.icon "magnifying-glass" Icon.S16
        , Html.input [ id "av-queries-q", class "av-kn-input", A.type_ "search", A.placeholder "Search queries", A.value model.filter, A.maxlength 200, E.onInput Filtered ] []
        ]
    , case model.list of
        Waiting ->
            Html.div [ class "av-sk-rows" ] (List.repeat 4 (Html.div [ class "av-skel av-kn-skel" ] []))

        Failed e ->
            Html.p [ class "av-kn-refused" ] [ Html.text e ]

        Got items ->
            let
                words =
                    String.words (String.toLower model.filter)

                shown =
                    List.filter (\q -> List.all (\w -> String.contains w (String.toLower (q.name ++ " " ++ q.description))) words) items
            in
            Html.div [ class "av-sk-rows", id "av-queries-rows" ]
                (Html.p [ class "av-kn-note av-queries-note" ]
                    [ Html.text (String.fromInt (List.length items) ++ " queries · read-only, each on a connection") ]
                    :: statusView model
                    ++ (if shown == [] then
                            [ Html.p [ class "av-sk-none", id "av-queries-none" ]
                                [ Html.text
                                    (if items == [] then
                                        "No saved queries yet. New query writes one: SQL that reads one of this workspace's connections, for a doc's charts."

                                     else
                                        "No query matches."
                                    )
                                ]
                            ]

                        else
                            List.map (row ctx model) shown
                       )
                )
    ]


row : Context -> Model -> Item -> Html Msg
row ctx model q =
    Html.a
        [ class "av-doc-row av-query-row"
        , classList [ ( "is-selected", Route.QueryPage q.name == model.at || Route.QueryEdit q.name == model.at ), ( "is-deleted", q.deleted ) ]
        , id ("av-query-row-" ++ q.name)
        , A.href (Route.toPath ctx.config.pageBase (Route.Docs (QueryPage q.name)))
        ]
        [ Html.span [ class "av-doc-row-title av-query-name" ] [ Html.text q.name ]
        , Html.span [ class "av-query-desc" ] [ Html.text q.description ]
        , Html.span [ class "av-query-conn" ] [ Html.text ("on " ++ q.connection) ]
        , Html.span [ class "av-doc-row-meta" ]
            [ Html.span [ classList [ ( "av-query-failed", isFailed model q.name ) ] ] [ Html.text (ranLine ctx model q.name) ]
            , Html.span [] [ Html.text ("· " ++ docs q.docs) ]
            ]
        ]


isFailed : Model -> String -> Bool
isFailed model name =
    case Dict.get name model.runs of
        Just (Chart.Failed _ _) ->
            True

        _ ->
            False


head : Context -> { back : DocsAt, title : String, sub : String, action : Html Msg } -> Html Msg
head ctx h =
    Html.header [ class "av-head av-detail-head av-docs-detail-head" ]
        [ Html.a
            [ class "av-icon-btn av-back av-kn-back"
            , A.href (Route.toPath ctx.config.pageBase (Route.Docs h.back))
            , A.attribute "aria-label" "Back"
            , A.attribute "data-tip" "Back"
            ]
            [ Icon.icon "chevron-left" Icon.S20 ]
        , Html.div [ class "av-head-main" ]
            [ Html.h2 [ class "av-head-title av-rel-title av-query-head-name" ] [ Html.text h.title ]
            , Html.div [ class "av-head-status" ] [ Html.span [ class "av-head-quiet" ] [ Html.text h.sub ] ]
            ]
        , Html.div [ class "av-docs-head-action" ] [ h.action ]
        ]


detailView : Context -> Model -> List (Html Msg)
detailView ctx model =
    let
        path at =
            Route.toPath ctx.config.pageBase (Route.Docs at)

        failed e =
            [ Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.p [ class "av-kn-refused" ] [ Html.text e ] ] ] ]

        waiting =
            [ Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.div [ class "av-skel av-kn-skel" ] [] ] ] ]
    in
    case model.at of
        QueryPage name ->
            case model.query of
                Got q ->
                    [ head ctx
                        { back = QueryList
                        , title = q.name
                        , sub = "Query on " ++ q.connection ++ " · v" ++ String.fromInt q.version ++ ", " ++ WTime.ago ctx.now q.atMs
                        , action =
                            if q.deleted || isOff model name then
                                Html.text ""

                            else
                                Html.button [ A.type_ "button", class "av-btn-primary", id "av-query-run", E.onClick (Again name) ] [ Html.text "Run" ]
                        }
                    , Html.div [ class "av-log av-detail-log", id "av-query-page" ]
                        [ Html.div [ class "av-detail av-doc av-query-card" ]
                            [ Html.p [ class "av-doc-why av-query-description" ] [ Html.text q.description ]
                            , Html.p [ class "av-doc-meta av-query-by", id "av-query-by" ]
                                [ Actor.writerView ctx.config q.by
                                , Html.text (", " ++ WTime.ago ctx.now q.atMs ++ " · " ++ q.why)
                                ]
                            , if q.connectionGone then
                                Html.p [ class "av-kn-refused", id "av-query-gone" ]
                                    [ Html.text ("Its connection, " ++ q.connection ++ ", is gone: edit the query to run it on another.") ]

                              else
                                Html.p [ class "av-doc-meta av-query-on", id "av-query-on" ] [ Html.text ("Runs on " ++ q.connection) ]
                            , Html.pre [ class "av-md-pre av-query-sql", id "av-query-sql" ] [ Html.code [] [ Html.text q.sql ] ]
                            , Html.p [ class "av-doc-meta av-query-links" ]
                                [ Html.text ("v" ++ String.fromInt q.version ++ " · ")
                                , Html.a [ A.href (path (QueryHistory name)), id "av-query-history" ] [ Html.text ("History (" ++ String.fromInt q.latest ++ ")") ]
                                , Html.text " · "
                                , Html.a [ A.href (path (QueryEdit name)), id "av-query-edit" ] [ Html.text "Edit" ]
                                ]
                            , resultView ctx model name
                            , usedIn ctx model
                            , deleteView model q
                            ]
                        ]
                    ]

                Failed e ->
                    head ctx { back = QueryList, title = name, sub = "", action = Html.text "" } :: failed e

                Waiting ->
                    head ctx { back = QueryList, title = name, sub = "", action = Html.text "" } :: waiting

        QueryNew ->
            editor ctx model ""

        QueryEdit name ->
            editor ctx model name

        QueryHistory name ->
            head ctx { back = QueryPage name, title = name, sub = "History", action = Html.text "" }
                :: (case model.history of
                        Got versions ->
                            [ Html.div [ class "av-log av-detail-log" ]
                                [ Html.ol [ class "av-detail av-doc-history", id "av-query-versions" ]
                                    (List.indexedMap
                                        (\i v ->
                                            Html.li [ class "av-doc-ver", id ("av-query-ver-" ++ String.fromInt v.version) ]
                                                [ Html.span [ class "av-doc-ver-n" ]
                                                    [ Html.text ("v" ++ String.fromInt v.version)
                                                    , if i == 0 then
                                                        Html.span [ class "av-doc-ver-now" ] [ Html.text "now" ]

                                                      else
                                                        Html.text ""
                                                    ]
                                                , Html.div [ class "av-doc-ver-main" ]
                                                    [ Html.p [ class "av-doc-ver-why" ] [ Html.text v.why ]
                                                    , Html.p [ class "av-doc-meta" ]
                                                        ([ Actor.writerView ctx.config v.by, Html.text (", " ++ WTime.ago ctx.now v.atMs) ]
                                                            ++ (if i == 0 then
                                                                    []

                                                                else
                                                                    [ Html.text " · "
                                                                    , Html.button [ A.type_ "button", class "av-link-btn av-query-restore", A.disabled (model.acting /= Nothing), E.onClick (Restore name v.version) ]
                                                                        [ Html.text ("Restore v" ++ String.fromInt v.version) ]
                                                                    ]
                                                               )
                                                        )
                                                    , Html.details [ class "av-query-ver-sql" ]
                                                        [ Html.summary [] [ Html.text "SQL" ]
                                                        , Html.pre [ class "av-md-pre" ] [ Html.code [] [ Html.text v.sql ] ]
                                                        ]
                                                    ]
                                                ]
                                        )
                                        versions
                                    )
                                ]
                            ]

                        Failed e ->
                            failed e

                        Waiting ->
                            waiting
                   )

        _ ->
            [ Html.div [ class "av-pane-empty", id "av-queries-pick" ]
                [ Html.div [ class "av-empty-words" ]
                    [ Html.p [ class "av-empty-title" ] [ Html.text "Pick a query to see its rows" ]
                    , Html.p [] [ Html.text "A saved query is SQL that reads one of this workspace's connections, read-only and bounded. A doc draws it as a chart: a fenced chart block naming it." ]
                    ]
                ]
            ]


resultView : Context -> Model -> String -> Html Msg
resultView ctx model name =
    Html.section [ class "av-query-result", id "av-query-result" ]
        [ Html.p [ class "av-query-result-head" ]
            [ Html.span [ class "av-doc-label" ] [ Html.text "Result" ]
            , Html.span [ class "av-doc-meta" ]
                [ Html.text
                    (case Dict.get name model.runs of
                        Just (Ran r) ->
                            String.fromInt (List.length r.rows)
                                ++ (if r.truncated then
                                        "+ rows (the first 1,000)"

                                    else
                                        " rows"
                                   )
                                ++ " · "
                                ++ String.fromInt r.ms
                                ++ " ms · ran "
                                ++ WTime.ago ctx.now r.atMs

                        Just (Chart.Failed _ at) ->
                            "failed " ++ WTime.ago ctx.now at

                        _ ->
                            ""
                    )
                ]
            ]
        , case Dict.get name model.runs of
            Just (Ran r) ->
                if r.rows == [] then
                    Html.p [ class "av-chart-state" ] [ Html.text "No rows." ]

                else
                    Chart.tableView r

            Just (Chart.Failed e _) ->
                Html.p [ class "av-chart-state av-chart-error", id "av-query-error" ] [ Html.text e ]

            Just (Refused e) ->
                Html.p [ class "av-chart-state av-chart-error" ] [ Html.text e ]

            Just (Off e) ->
                Html.p [ class "av-chart-state av-chart-off", id "av-query-off" ] [ Html.text e ]

            _ ->
                Html.div [ class "av-skel av-chart-skel" ] []
        ]


{-| The quiet end of a query's page: Delete, which asks why first (a
deleted query says so; Restore in its history brings it back).
-}
deleteView : Model -> Query -> Html Msg
deleteView model q =
    Html.footer [ class "av-doc-foot" ]
        [ if q.deleted then
            Html.p [ class "av-doc-meta", id "av-query-deleted" ] [ Html.text ("Deleted: " ++ q.why ++ " Restore an earlier version from its history to bring it back.") ]

          else
            case model.deleting of
                Nothing ->
                    Html.button [ A.type_ "button", class "av-link-btn av-doc-delete", id "av-query-delete", E.onClick (AskDelete True) ] [ Html.text "Delete this query" ]

                Just d ->
                    Html.div [ class "av-doc-delete-ask" ]
                        [ Html.label [ class "av-doc-label", A.for "av-query-delete-why" ] [ Html.text "Why delete it? (kept in its history; charts naming it will say it is deleted)" ]
                        , Html.div [ class "av-doc-delete-row" ]
                            [ Html.input [ id "av-query-delete-why", class "av-input av-doc-field", A.value d.why, A.maxlength 500, E.onInput DeleteWhy ] []
                            , Html.button [ A.type_ "button", class "av-btn-secondary", id "av-query-delete-go", A.disabled d.busy, E.onClick (Delete q.name) ] [ Html.text "Delete" ]
                            , Html.button [ A.type_ "button", class "av-link-btn", E.onClick (AskDelete False) ] [ Html.text "Cancel" ]
                            ]
                        , Html.p [ class "av-doc-error-line" ] [ Html.text (Maybe.withDefault "" d.error) ]
                        ]
        ]


usedIn : Context -> Model -> Html Msg
usedIn ctx model =
    Html.section [ class "av-query-used", id "av-query-used" ]
        [ Html.p [ class "av-tags-group" ] [ Html.text "Used in" ]
        , case model.docs of
            Got [] ->
                Html.p [ class "av-doc-meta" ] [ Html.text "No doc draws it yet. A doc charts it with a fenced chart block naming it." ]

            Got list ->
                Html.ul [ class "av-query-docs" ]
                    (List.map
                        (\( slug, t ) ->
                            Html.li [] [ Html.a [ class "av-doc-row-title", A.href (Route.toPath ctx.config.pageBase (Route.Docs (DocPage slug))) ] [ Html.text t ] ]
                        )
                        list
                    )

            Failed e ->
                Html.p [ class "av-kn-refused" ] [ Html.text e ]

            Waiting ->
                Html.text ""
        ]


editor : Context -> Model -> String -> List (Html Msg)
editor ctx model key =
    case Dict.get key model.drafts of
        Nothing ->
            [ head ctx { back = QueryList, title = "Editing", sub = "", action = Html.text "" }
            , Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.div [ class "av-skel av-kn-skel" ] [] ] ]
            ]

        Just d ->
            let
                isNew =
                    d.base == Nothing
            in
            [ Html.header [ class "av-head av-detail-head av-docs-detail-head" ]
                [ Html.button [ A.type_ "button", class "av-icon-btn av-back av-doc-close", id "av-query-discard", A.attribute "aria-label" "Close, dropping the changes", A.attribute "data-tip" "Close, dropping the changes", E.onClick Discard ]
                    [ Icon.icon "x-mark" Icon.S20 ]
                , Html.div [ class "av-head-main" ]
                    [ Html.h2 [ class "av-head-title av-rel-title" ]
                        [ Html.text
                            (if isNew then
                                "New query"

                             else
                                "Editing " ++ key
                            )
                        ]
                    , Html.div [ class "av-head-status" ]
                        [ Html.span [ class "av-head-quiet" ]
                            [ Html.text
                                (case d.base of
                                    Just b ->
                                        "from v" ++ String.fromInt b

                                    Nothing ->
                                        "Version 1 when saved; the name never changes"
                                )
                            ]
                        ]
                    ]
                ]
            , Html.div [ class "av-log av-detail-log", id "av-query-editor" ]
                [ Html.div [ class "av-detail av-doc av-tag-form" ]
                    ((if isNew then
                        [ Html.label [ class "av-doc-label", A.for "av-query-name" ] [ Html.text "Name" ]
                        , Html.input [ id "av-query-name", class "av-input av-doc-field av-query-name-input", A.value d.name, A.maxlength 40, A.placeholder "signups-by-day", E.onInput DraftName ] []
                        , Html.p [ class "av-doc-meta av-doc-hint" ] [ Html.text "Lowercase letters, digits and hyphens. A chart names the query by it." ]
                        ]

                      else
                        []
                     )
                        ++ [ Html.label [ class "av-doc-label", A.for "av-query-description" ] [ Html.text "What it answers" ]
                           , Html.input [ id "av-query-description", class "av-input av-doc-field", A.value d.description, A.maxlength 280, E.onInput DraftDescription ] []
                           , Html.label [ class "av-doc-label", A.for "av-query-connection" ] [ Html.text "Connection" ]
                           , Html.select [ id "av-query-connection", class "av-input av-doc-field", E.onInput DraftConnection ]
                                (Html.option [ A.value "", A.selected (d.connection == "") ] [ Html.text "Pick a connection" ]
                                    :: List.map (\c -> Html.option [ A.value c, A.selected (c == d.connection) ] [ Html.text c ])
                                        (if List.member d.connection model.connections || d.connection == "" then
                                            model.connections

                                         else
                                            d.connection :: model.connections
                                        )
                                )
                           , if List.isEmpty model.connections then
                                Html.p [ class "av-doc-meta av-doc-hint", id "av-query-no-connection" ] [ Html.text "No connection yet: an owner adds one in Settings, Connections." ]

                             else
                                Html.text ""
                           , Html.label [ class "av-doc-label", A.for "av-query-sql-input" ] [ Html.text "SQL" ]
                           , TextArea.view { id = "av-query-sql-input", kind = Field.Code, named = Field.ByLabel, look = "av-doc-text av-query-sql-input", grow = TextArea.Fills, value = d.sql, onInput = DraftSql, attrs = [] }
                           , Html.p [ class "av-doc-meta av-doc-hint" ] [ Html.text "One SELECT, read-only: it runs in a read-only transaction, at most 5 seconds, 1,000 rows." ]
                           , Html.div [ class "av-doc-save av-query-save" ]
                                [ Html.label [ class "av-sr-only", A.for "av-query-why" ] [ Html.text "Why this change" ]
                                , Html.input [ id "av-query-why", class "av-input av-doc-why-input", A.placeholder "Why this change, in a line (kept in the history)", A.value d.why, A.maxlength 500, E.onInput DraftWhy ] []
                                , Html.button [ A.type_ "button", class "av-btn-primary", id "av-query-save", A.disabled d.busy, E.onClick Save ] [ Html.text "Save" ]
                                ]
                           , Html.p [ class "av-doc-error-line", id "av-query-save-error", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" d.error) ]
                           ]
                    )
                ]
            ]


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`Workspace.Page.receive`).
-}
lost : Msg -> Maybe String
lost msg =
    case msg of
        Saved _ r ->
            Api.lost "a query was not saved" r

        Restored r ->
            Api.lost "a query was not restored" r

        Deleted r ->
            Api.lost "a query was not deleted" r

        _ ->
            Nothing
