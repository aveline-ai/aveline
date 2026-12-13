module Workspace.Chart exposing
    ( Cell(..)
    , Draw(..)
    , Run
    , RunState(..)
    , Series
    , Spec
    , parse
    , runDecoder
    , tableView
    , view
    )

{-| A chart block in a doc (docs/workspace.md, "Charts"): a fenced
`chart` block of `key: value` lines naming a saved query and how to draw
its rows. Parsed here; drawn as a plain ruled table (here, in Elm) or a
line, bar or combo chart (the `<av-chart>` element, which loads
Apache ECharts only when a chart is on screen).

    ```chart
    query: signups-by-day
    draw: combo
    x: day
    series:
      - bar signups
      - line conversion right
    title: Signups and conversion
    ```

An unknown key, a missing query, a column the result lacks: the error
state, in words; never a broken page.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Workspace.Time as WTime


type Draw
    = Table
    | Line
    | Bar
    | Combo


type alias Series =
    { kind : String, column : String, right : Bool }


type alias Spec =
    { query : String
    , draw : Draw
    , x : Maybe String
    , y : Maybe String
    , series : List Series
    , title : Maybe String
    }


type Cell
    = CNull
    | CBool Bool
    | CNum Float String
    | CText String


type alias Run =
    { columns : List String
    , rows : List (List Cell)
    , truncated : Bool
    , ms : Int
    , atMs : Int
    }


{-| A query's rows as asked: on their way, here, the query's own failure
(with when), the door's refusal (no such query, too many runs), or
queries switched off for this app (no Run again: it cannot help).
-}
type RunState
    = Running
    | Ran Run
    | Failed String Int
    | Refused String
    | Off String



-- PARSE


{-| A block's lines as a spec, or the sentence saying what is wrong.
-}
parse : String -> Result String Spec
parse body =
    let
        lines =
            String.lines body |> List.filter (String.trim >> (/=) "")

        step line acc =
            case acc of
                Err e ->
                    Err e

                Ok ( pairs, items ) ->
                    let
                        t =
                            String.trim line
                    in
                    if String.startsWith "-" t then
                        Ok ( pairs, items ++ [ String.trim (String.dropLeft 1 t) ] )

                    else
                        case String.split ":" t of
                            key :: rest ->
                                Ok ( pairs ++ [ ( String.trim key, String.trim (String.join ":" rest) ) ], items )

                            [] ->
                                Ok ( pairs, items )
    in
    case List.foldl step (Ok ( [], [] )) lines of
        Err e ->
            Err e

        Ok ( pairs, items ) ->
            let
                get k =
                    pairs |> List.filter (\( key, _ ) -> key == k) |> List.head |> Maybe.map Tuple.second |> Maybe.andThen nonEmpty

                unknown =
                    pairs |> List.map Tuple.first |> List.filter (\k -> not (List.member k [ "query", "draw", "x", "y", "series", "title" ]))
            in
            case ( unknown, get "query" ) of
                ( k :: _, _ ) ->
                    Err ("Unknown key in this chart: " ++ k ++ ". The keys are query, draw, x, y, series and title.")

                ( [], Nothing ) ->
                    Err "This chart names no query: add a line `query: <name>`."

                ( [], Just query ) ->
                    Result.andThen
                        (\draw ->
                            let
                                spec =
                                    { query = query, draw = draw, x = get "x", y = get "y", series = [], title = get "title" }
                            in
                            case draw of
                                Table ->
                                    Ok spec

                                Combo ->
                                    Result.andThen
                                        (\series ->
                                            if spec.x == Nothing then
                                                Err "A combo chart needs `x:`."

                                            else if series == [] || List.length series > 4 then
                                                Err "A combo chart needs one to four series lines: `- bar <column>` or `- line <column> right`."

                                            else
                                                Ok { spec | series = series }
                                        )
                                        (seriesOf items)

                                _ ->
                                    if spec.x == Nothing || spec.y == Nothing then
                                        Err "A line or bar chart needs `x:` and `y:`."

                                    else
                                        Ok spec
                        )
                        (drawOf (get "draw"))


nonEmpty : String -> Maybe String
nonEmpty s =
    if s == "" then
        Nothing

    else
        Just s


drawOf : Maybe String -> Result String Draw
drawOf raw =
    case raw of
        Nothing ->
            Ok Table

        Just "table" ->
            Ok Table

        Just "line" ->
            Ok Line

        Just "bar" ->
            Ok Bar

        Just "combo" ->
            Ok Combo

        Just other ->
            Err ("Unknown draw: " ++ other ++ ". It is table, line, bar or combo.")


seriesOf : List String -> Result String (List Series)
seriesOf items =
    List.foldr
        (\item acc ->
            Result.andThen
                (\done ->
                    case String.words item of
                        [ kind, column ] ->
                            kindOk kind |> Result.map (\k -> { kind = k, column = column, right = False } :: done)

                        [ kind, column, "right" ] ->
                            kindOk kind |> Result.map (\k -> { kind = k, column = column, right = True } :: done)

                        _ ->
                            Err ("A series line is `- bar <column>` or `- line <column> right`, not `- " ++ item ++ "`.")
                )
                acc
        )
        (Ok [])
        items


kindOk : String -> Result String String
kindOk kind =
    if kind == "bar" || kind == "line" then
        Ok kind

    else
        Err ("A series is a bar or a line, not " ++ kind ++ ".")



-- DECODE


{-| The run door's answer: rows, or the query's own failure.
-}
runDecoder : D.Decoder RunState
runDecoder =
    D.field "run"
        (D.oneOf
            [ D.map2 Failed (D.field "error" D.string) (D.field "at_ms" D.int)
            , D.map Ran
                (D.map5 Run
                    (D.field "columns" (D.list D.string))
                    (D.field "rows" (D.list (D.list cellDecoder)))
                    (D.field "truncated" D.bool)
                    (D.field "ms" D.int)
                    (D.field "at_ms" D.int)
                )
            ]
        )


cellDecoder : D.Decoder Cell
cellDecoder =
    D.oneOf
        [ D.null CNull
        , D.map CBool D.bool
        , D.map (\f -> CNum f (numberText f)) D.float
        , D.map CText D.string
        , D.map (\v -> CText (Enc.encode 0 v)) D.value
        ]


numberText : Float -> String
numberText f =
    if f == toFloat (round f) && abs f < 1.0e15 then
        String.fromInt (round f)

    else
        String.fromFloat f


cellText : Cell -> String
cellText c =
    case c of
        CNull ->
            ""

        CBool b ->
            if b then
                "true"

            else
                "false"

        CNum _ t ->
            t

        CText t ->
            t


numeric : Cell -> Bool
numeric c =
    case c of
        CNum _ _ ->
            True

        CText t ->
            String.toFloat t /= Nothing

        _ ->
            False


cellJson : Cell -> Enc.Value
cellJson c =
    case c of
        CNull ->
            Enc.null

        CBool b ->
            Enc.bool b

        CNum f _ ->
            Enc.float f

        CText t ->
            Enc.string t



-- VIEW


{-| A chart block where a doc has it: its head (the title, the query's
name, when it ran, Run again), then the state: a parse error, waiting,
the query's failure, no rows, a missing column, a table, or the chart.
`onSeen` fires when it comes into view (ask for the rows), `onAgain` on
Run again.
-}
view : { now : Int, onSeen : String -> msg, onAgain : String -> msg, run : String -> Maybe RunState } -> String -> Html msg
view ctx body =
    case parse body of
        Err sentence ->
            Html.figure [ class "av-chart is-error" ]
                [ Html.figcaption [ class "av-chart-head" ] [ Html.span [ class "av-chart-title" ] [ Html.text "Chart" ] ]
                , Html.p [ class "av-chart-state av-chart-error" ] [ Html.text sentence ]
                ]

        Ok spec ->
            let
                state =
                    ctx.run spec.query

                ranAt =
                    case state of
                        Just (Ran r) ->
                            " · ran " ++ WTime.ago ctx.now r.atMs

                        Just (Failed _ at) ->
                            " · failed " ++ WTime.ago ctx.now at

                        Just Running ->
                            " · running..."

                        _ ->
                            ""

                sentinel extra =
                    Html.node "av-chart"
                        ([ class "av-chart-canvas"
                         , A.classList [ ( "is-table", spec.draw == Table || extra == Nothing ) ]
                         , E.on "workspaceseen" (D.succeed (ctx.onSeen spec.query))
                         ]
                            ++ (case extra of
                                    Just json ->
                                        [ A.attribute "spec" json ]

                                    Nothing ->
                                        []
                               )
                        )
                        []
            in
            -- A plot's box (`is-plot`) keeps one height in every state, so
            -- nothing moves when its rows come, run again or change.
            Html.figure [ class "av-chart", A.classList [ ( "is-plot", spec.draw /= Table ) ], A.attribute "data-query" spec.query ]
                [ Html.figcaption [ class "av-chart-head" ]
                    [ Html.span [ class "av-chart-title" ] [ Html.text (Maybe.withDefault spec.query spec.title) ]
                    , Html.span [ class "av-chart-meta" ]
                        (case state of
                            Just (Off _) ->
                                [ Html.text spec.query ]

                            _ ->
                                [ Html.text (spec.query ++ ranAt ++ " · ")
                                , Html.button [ A.type_ "button", class "av-link-btn av-chart-again", E.onClick (ctx.onAgain spec.query) ] [ Html.text "Run again" ]
                                ]
                        )
                    ]
                , case state of
                    Nothing ->
                        Html.div [ class "av-chart-body" ] [ sentinel Nothing, Html.div [ class "av-skel av-chart-skel" ] [] ]

                    Just Running ->
                        Html.div [ class "av-chart-body" ] [ sentinel Nothing, Html.div [ class "av-skel av-chart-skel" ] [] ]

                    Just (Refused sentence) ->
                        Html.div [ class "av-chart-body" ] [ sentinel Nothing, Html.p [ class "av-chart-state av-chart-error" ] [ Html.text sentence ] ]

                    Just (Off sentence) ->
                        Html.div [ class "av-chart-body" ] [ Html.p [ class "av-chart-state av-chart-off" ] [ Html.text sentence ] ]

                    Just (Failed sentence _) ->
                        Html.div [ class "av-chart-body" ]
                            [ sentinel Nothing
                            , Html.p [ class "av-chart-state av-chart-error" ] [ Html.text ("The query failed: " ++ sentence) ]
                            ]

                    Just (Ran run) ->
                        Html.div [ class "av-chart-body" ] (drawn spec run sentinel)
                ]


drawn : Spec -> Run -> (Maybe String -> Html msg) -> List (Html msg)
drawn spec run sentinel =
    let
        wanted =
            List.filterMap identity [ spec.x, spec.y ] ++ List.map .column spec.series

        missing =
            List.filter (\c -> not (List.member c run.columns)) wanted
    in
    case ( run.rows, missing ) of
        ( _, c :: _ ) ->
            [ sentinel Nothing
            , Html.p [ class "av-chart-state av-chart-error" ]
                [ Html.text ("The result has no column " ++ c ++ ". It has " ++ String.join ", " run.columns ++ ".") ]
            ]

        ( [], [] ) ->
            [ sentinel Nothing, Html.p [ class "av-chart-state" ] [ Html.text "No rows." ] ]

        _ ->
            (if spec.draw == Table then
                [ sentinel Nothing, tableView run ]

             else
                [ sentinel (Just (specJson spec run)) ]
            )
                ++ (if run.truncated then
                        [ Html.p [ class "av-chart-note" ] [ Html.text "The first 1,000 rows: the query has more." ] ]

                    else
                        []
                   )


specJson : Spec -> Run -> String
specJson spec run =
    Enc.encode 0
        (Enc.object
            [ ( "draw"
              , Enc.string
                    (case spec.draw of
                        Table ->
                            "table"

                        Line ->
                            "line"

                        Bar ->
                            "bar"

                        Combo ->
                            "combo"
                    )
              )
            , ( "x", Maybe.map Enc.string spec.x |> Maybe.withDefault Enc.null )
            , ( "y", Maybe.map Enc.string spec.y |> Maybe.withDefault Enc.null )
            , ( "series", Enc.list (\s -> Enc.object [ ( "kind", Enc.string s.kind ), ( "column", Enc.string s.column ), ( "right", Enc.bool s.right ) ]) spec.series )
            , ( "columns", Enc.list Enc.string run.columns )
            , ( "rows", Enc.list (Enc.list cellJson) run.rows )
            ]
        )


{-| A result as a plain ruled table: numbers to the right, every cell text.
-}
tableView : Run -> Html msg
tableView run =
    Html.div [ class "av-md-table-wrap av-chart-table" ]
        [ Html.table [ class "av-md-table" ]
            [ Html.thead [] [ Html.tr [] (List.map (\c -> Html.th [] [ Html.text c ]) run.columns) ]
            , Html.tbody []
                (List.map
                    (\row ->
                        Html.tr []
                            (List.map
                                (\c ->
                                    Html.td [ A.classList [ ( "is-num", numeric c ), ( "is-null", c == CNull ) ] ] [ Html.text (cellText c) ]
                                )
                                row
                            )
                    )
                    run.rows
                )
            ]
        ]
