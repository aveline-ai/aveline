module Workspace.Views exposing
    ( Board
    , Card
    , Column
    , Context
    , Model
    , Msg(..)
    , View
    , boardOf
    , boardView
    , current
    , formView
    , init
    , isBoard
    , show
    , update
    , viewsRow
    )

{-| Saved views of the docs (docs/client.md, "Views"): the views row over
the list (All docs, then each saved view), a view's board (a column a
tag of its scope, in the tags' order, then "none"; each paging on its
own; side by side from 1024px, stacked sections under it), and a view's
settings (its name, the tags a doc must carry, edited within, group by,
show as, order). The address names the view and its layout:
`<pageBase>/docs?view=<slug>&layout=board`.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Set exposing (Set)
import Workspace.Config exposing (Config)
import Workspace.Http as Api
import Workspace.Route as Route exposing (DocsAt(..))


type alias Context =
    { config : Config, now : Int }


type alias View =
    { slug : String
    , name : String
    , tags : List String
    , editedDays : Maybe Int
    , groupBy : Maybe String
    , sort : String
    , layout : String
    }


type alias Card =
    { slug : String, title : String, tags : List String, by : String }


type alias Column =
    { tag : String, count : Int, docs : List Card, more : Maybe String }


{-| A board: its columns (at most 50 tags, then none) and how many tags
its scope has in all.
-}
type alias Board =
    { slug : String, columns : List Column, inScope : Int }


type Load a
    = Waiting
    | Got a
    | Failed String


type alias Form =
    { original : Maybe String
    , name : String
    , tags : List String
    , editedDays : Maybe Int
    , groupBy : Maybe String
    , layout : String
    , sort : String
    , busy : Bool
    , error : Maybe String
    , deleting : Bool
    }


type alias Model =
    { views : Load (List View)
    , board : Load Board
    , open : Set String
    , paging : Set String
    , form : Maybe Form
    }


type Msg
    = GotViews (Result Api.Error (List View))
    | GotBoard String (Result Api.Error Board)
    | ShowAll String
    | GotPage String (Result Api.Error ( List Card, Maybe String ))
    | Name String
    | ToggleTag String
    | Days String
    | GroupBy (Maybe String)
    | Layout String
    | Sort String
    | Save
    | Saved (Result Api.Error View)
    | AskDelete Bool
    | Delete
    | Deleted (Result Api.Error ())


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { views = Waiting, board = Waiting, open = Set.empty, paging = Set.empty, form = Nothing }, fetchViews ctx )


fetchViews : Context -> Cmd Msg
fetchViews ctx =
    Api.get ctx.config (ctx.config.apiBase ++ "/doc-views") (D.field "views" (D.list viewDecoder)) GotViews


viewDecoder : D.Decoder View
viewDecoder =
    D.map7 View
        (D.field "slug" D.string)
        (D.field "name" D.string)
        (D.field "tags" (D.list D.string))
        (D.field "edited_days" (D.nullable D.int))
        (D.field "group_by" (D.nullable D.string))
        (D.field "sort" D.string)
        (D.field "layout" D.string)


cardDecoder : D.Decoder Card
cardDecoder =
    D.map4 Card (D.field "slug" D.string) (D.field "title" D.string) (D.field "tags" (D.list D.string)) (D.at [ "by", "name" ] D.string)


boardDecoder : String -> D.Decoder Board
boardDecoder slug =
    D.map2 (Board slug)
        (D.field "columns"
            (D.list
                (D.map4 Column
                    (D.field "tag" D.string)
                    (D.field "count" D.int)
                    (D.field "docs" (D.list cardDecoder))
                    (D.field "more" (D.nullable D.string))
                )
            )
        )
        (D.oneOf [ D.field "tags_in_scope" D.int, D.succeed 0 ])


{-| The saved view named, once the views have come.
-}
current : Model -> String -> Maybe View
current model slug =
    case model.views of
        Got views ->
            List.filter (\v -> v.slug == slug) views |> List.head

        _ ->
            Nothing


{-| Whether a view's address shows its board: the layout the address
names, else the view's own; never without a scope to group by.
-}
isBoard : Model -> String -> Maybe Bool -> Bool
isBoard model slug layout =
    case current model slug of
        Just v ->
            v.groupBy /= Nothing && Maybe.withDefault (v.layout == "board") layout

        Nothing ->
            False


boardOf : Context -> String -> Cmd Msg
boardOf ctx slug =
    Api.get ctx.config (ctx.config.apiBase ++ "/docs-board?view=" ++ slug) (boardDecoder slug) (GotBoard slug)


{-| A docs address: the board fetched when one is shown; the form set for
a view's settings.
-}
show : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
show ctx at model =
    case at of
        DocView slug layout ->
            if isBoard model slug layout then
                ( { model | board = Waiting, open = Set.empty }, boardOf ctx slug )

            else
                ( model, Cmd.none )

        -- What was typed stays when the views (or the tags) arrive after it.
        ViewNew ->
            case model.form of
                Just f ->
                    if f.original == Nothing then
                        ( model, Cmd.none )

                    else
                        ( { model | form = Just (formOf Nothing) }, Cmd.none )

                Nothing ->
                    ( { model | form = Just (formOf Nothing) }, Cmd.none )

        ViewEdit slug ->
            case model.form of
                Just f ->
                    if f.original == Just slug then
                        ( model, Cmd.none )

                    else
                        ( { model | form = Maybe.map (Just >> formOf) (current model slug) }, Cmd.none )

                Nothing ->
                    ( { model | form = Maybe.map (Just >> formOf) (current model slug) }, Cmd.none )

        _ ->
            ( model, Cmd.none )


formOf : Maybe View -> Form
formOf view =
    case view of
        Just v ->
            { original = Just v.slug, name = v.name, tags = v.tags, editedDays = v.editedDays, groupBy = v.groupBy, layout = v.layout, sort = v.sort, busy = False, error = Nothing, deleting = False }

        Nothing ->
            { original = Nothing, name = "", tags = [], editedDays = Nothing, groupBy = Nothing, layout = "list", sort = "recent", busy = False, error = Nothing, deleting = False }


update : Context -> DocsAt -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update ctx at msg model =
    let
        path a =
            Just (Route.toPath ctx.config.pageBase (Route.Docs a))

        form f =
            ( { model | form = Maybe.map f model.form }, Cmd.none, Nothing )
    in
    case msg of
        GotViews result ->
            let
                next =
                    { model
                        | views =
                            case result of
                                Ok v ->
                                    Got v

                                Err e ->
                                    Failed (Api.errorMessage e)
                    }

                -- An address that came before the views: shown now.
                ( shown, cmd ) =
                    show ctx at next
            in
            ( shown, cmd, Nothing )

        GotBoard slug result ->
            ( { model
                | board =
                    case result of
                        Ok b ->
                            Got b

                        Err e ->
                            Failed (Api.errorMessage e)
              }
            , Cmd.none
            , Nothing
            )

        ShowAll tag ->
            case model.board of
                Got b ->
                    let
                        col =
                            List.filter (\c -> c.tag == tag) b.columns |> List.head

                        opened =
                            { model | open = Set.insert tag model.open }
                    in
                    case col |> Maybe.andThen .more of
                        Just offset ->
                            if Set.member tag model.paging then
                                ( opened, Cmd.none, Nothing )

                            else
                                ( { opened | paging = Set.insert tag model.paging }
                                , Api.get ctx.config
                                    (ctx.config.apiBase ++ "/docs?view=" ++ b.slug ++ "&column=" ++ String.replace ":" "%3A" tag ++ "&offset=" ++ offset)
                                    (D.map2 Tuple.pair (D.field "docs" (D.list cardDecoder)) (D.field "more" (D.nullable D.string)))
                                    (GotPage tag)
                                , Nothing
                                )

                        Nothing ->
                            ( opened, Cmd.none, Nothing )

                _ ->
                    ( model, Cmd.none, Nothing )

        GotPage tag result ->
            case ( model.board, result ) of
                ( Got b, Ok ( cards, more ) ) ->
                    ( { model
                        | paging = Set.remove tag model.paging
                        , board =
                            Got
                                { b
                                    | columns =
                                        List.map
                                            (\c ->
                                                if c.tag == tag then
                                                    { c | docs = c.docs ++ cards, more = more }

                                                else
                                                    c
                                            )
                                            b.columns
                                }
                      }
                    , Cmd.none
                    , Nothing
                    )

                _ ->
                    ( { model | paging = Set.remove tag model.paging }, Cmd.none, Nothing )

        Name v ->
            form (\f -> { f | name = v, error = Nothing })

        ToggleTag t ->
            form
                (\f ->
                    { f
                        | tags =
                            if List.member t f.tags then
                                List.filter ((/=) t) f.tags

                            else
                                f.tags ++ [ t ]
                    }
                )

        Days v ->
            form (\f -> { f | editedDays = String.toInt v })

        GroupBy g ->
            form
                (\f ->
                    { f
                        | groupBy = g
                        , layout =
                            if g == Nothing then
                                "list"

                            else
                                f.layout
                    }
                )

        Layout l ->
            form (\f -> { f | layout = l })

        Sort s ->
            form (\f -> { f | sort = s })

        Save ->
            case model.form of
                Just f ->
                    if f.busy then
                        ( model, Cmd.none, Nothing )

                    else
                        let
                            body =
                                Enc.object
                                    [ ( "name", Enc.string f.name )
                                    , ( "tags", Enc.list Enc.string f.tags )
                                    , ( "edited_days", Maybe.map Enc.int f.editedDays |> Maybe.withDefault Enc.null )
                                    , ( "group_by", Maybe.map Enc.string f.groupBy |> Maybe.withDefault Enc.null )
                                    , ( "layout", Enc.string f.layout )
                                    , ( "sort", Enc.string f.sort )
                                    ]

                            url =
                                ctx.config.apiBase
                                    ++ "/doc-views"
                                    ++ (case f.original of
                                            Just s ->
                                                "/" ++ s

                                            Nothing ->
                                                ""
                                       )
                        in
                        ( { model | form = Just { f | busy = True, error = Nothing } }
                        , Api.post ctx.config url body (D.field "view" viewDecoder) Saved
                        , Nothing
                        )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Saved result ->
            case result of
                Ok v ->
                    ( { model | form = Nothing }, fetchViews ctx, path (DocView v.slug Nothing) )

                Err e ->
                    form (\f -> { f | busy = False, error = Just (Api.errorMessage e) })

        AskDelete on ->
            form (\f -> { f | deleting = on })

        Delete ->
            case model.form |> Maybe.andThen .original of
                Just slug ->
                    ( model, Api.post ctx.config (ctx.config.apiBase ++ "/doc-views/" ++ slug ++ "/delete") (Enc.object []) (D.succeed ()) Deleted, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Deleted result ->
            case result of
                Ok () ->
                    ( { model | form = Nothing }, fetchViews ctx, path DocList )

                Err e ->
                    form (\f -> { f | error = Just (Api.errorMessage e) })



-- VIEW


{-| The views row: All docs, then each saved view (a link to its address),
then New view.
-}
viewsRow : Context -> Model -> DocsAt -> Html msg
viewsRow ctx model at =
    let
        on slug =
            case at of
                DocView s _ ->
                    Just s == slug

                _ ->
                    slug == Nothing

        chip slug label href =
            Html.a
                [ class "av-view-chip"
                , classList [ ( "is-on", on slug ) ]
                , A.href href
                , A.attribute "aria-current"
                    (if on slug then
                        "page"

                     else
                        "false"
                    )
                ]
                [ Html.text label ]
    in
    Html.nav [ class "av-views-row", id "av-views-row", A.attribute "aria-label" "Views" ]
        ((chip Nothing "All docs" (Route.toPath ctx.config.pageBase (Route.Docs DocList))
            :: (case model.views of
                    Got views ->
                        List.map (\v -> chip (Just v.slug) v.name (Route.toPath ctx.config.pageBase (Route.Docs (DocView v.slug Nothing)))) views

                    _ ->
                        []
               )
         )
            ++ [ Html.a [ class "av-view-chip av-view-new", id "av-view-new", A.href (Route.toPath ctx.config.pageBase (Route.Docs ViewNew)), A.attribute "aria-label" "New view", A.attribute "data-tip" "New view" ] [ Html.text "+ view" ] ]
        )


{-| A view's board: its columns, each its tag (the dot), its count, its
cards and Show all.
-}
boardView : Context -> Model -> (String -> Html msg) -> (Msg -> msg) -> List (Html msg)
boardView ctx model chip wrap =
    case model.board of
        Waiting ->
            [ Html.div [ class "av-board" ] (List.repeat 4 (Html.div [ class "av-board-col" ] [ Html.div [ class "av-skel av-kn-skel" ] [] ])) ]

        Failed e ->
            [ Html.p [ class "av-kn-refused" ] [ Html.text e ] ]

        Got b ->
            (let
                tagColumns =
                    List.length (List.filter (\c -> c.tag /= "none") b.columns)
             in
             if b.inScope > tagColumns then
                [ Html.p [ class "av-doc-meta av-board-capped", id "av-board-capped" ]
                    [ Html.text ("Showing the first " ++ String.fromInt tagColumns ++ " of " ++ String.fromInt b.inScope) ]
                ]

             else
                []
            )
                ++ [ Html.div [ class "av-board", id "av-board" ]
                        (List.map
                            (\c ->
                                let
                                    open =
                                        Set.member c.tag model.open
                                in
                                Html.section [ class "av-board-col", classList [ ( "is-open", open ) ], id ("av-board-col-" ++ c.tag) ]
                                    [ Html.header [ class "av-board-head" ]
                                        [ if c.tag == "none" then
                                            Html.span [ class "av-doc-tag" ] [ Html.span [ class "av-doc-dot is-grey" ] [], Html.text "none" ]

                                          else
                                            chip c.tag
                                        , Html.span [ class "av-board-count" ] [ Html.text (String.fromInt c.count) ]
                                        ]
                                    , if c.docs == [] then
                                        Html.p [ class "av-board-empty" ] [ Html.text "Nothing here." ]

                                      else
                                        Html.ul [ class "av-board-cards" ]
                                            (List.map
                                                (\d ->
                                                    Html.li [ class "av-board-card" ]
                                                        [ Html.a [ class "av-doc-row av-board-link", A.href (Route.toPath ctx.config.pageBase (Route.Docs (DocPage d.slug))) ]
                                                            [ Html.span [ class "av-doc-row-title" ] [ Html.text d.title ]
                                                            , Html.span [ class "av-doc-row-meta" ]
                                                                (List.map chip (List.filter (\t -> t /= c.tag) d.tags) ++ [ Html.span [ class "av-doc-row-by" ] [ Html.text d.by ] ])
                                                            ]
                                                        ]
                                                )
                                                c.docs
                                            )
                                    , if c.count > 3 && not open then
                                        Html.button [ A.type_ "button", class "av-link-btn av-board-all", E.onClick (wrap (ShowAll c.tag)) ] [ Html.text ("Show all " ++ String.fromInt c.count) ]

                                      else
                                        Html.text ""
                                    , if c.more /= Nothing then
                                        Html.button [ A.type_ "button", class "av-link-btn av-board-more", E.onClick (wrap (ShowAll c.tag)) ]
                                            [ Html.text ("More (" ++ String.fromInt (c.count - List.length c.docs) ++ ")") ]

                                      else
                                        Html.text ""
                                    ]
                            )
                            b.columns
                        )
                   ]


{-| A view's settings: its name, the tags a doc must carry, edited within,
group by (the scopes the tags make), show as, order; Save view, and
Delete this view for a saved one.
-}
formView : List ( String, String ) -> List String -> Model -> (Msg -> msg) -> List (Html msg)
formView tags scopes model wrap =
    case model.form of
        Nothing ->
            [ Html.div [ class "av-detail" ] [ Html.p [ class "av-kn-refused" ] [ Html.text "No view at this address." ] ] ]

        Just f ->
            let
                seg label value current_ msg =
                    Html.button
                        [ A.type_ "button"
                        , class "av-seg-btn"
                        , classList [ ( "is-on", value == current_ ) ]
                        , A.attribute "aria-pressed"
                            (if value == current_ then
                                "true"

                             else
                                "false"
                            )
                        , E.onClick (wrap msg)
                        ]
                        [ Html.text label ]
            in
            [ Html.header [ class "av-head av-detail-head av-docs-detail-head" ]
                [ Html.div [ class "av-head-main" ]
                    [ Html.h2 [ class "av-head-title av-rel-title" ]
                        [ Html.text
                            (if f.name == "" then
                                "New view"

                             else
                                f.name
                            )
                        ]
                    , Html.div [ class "av-head-status" ] [ Html.span [ class "av-head-quiet" ] [ Html.text "Saved view" ] ]
                    ]
                , Html.div [ class "av-docs-head-action" ]
                    [ Html.button [ A.type_ "button", class "av-btn-primary", id "av-view-save", A.disabled f.busy, E.onClick (wrap Save) ] [ Html.text "Save view" ] ]
                ]
            , Html.div [ class "av-log av-detail-log", id "av-view-form" ]
                [ Html.div [ class "av-detail av-doc av-tag-form" ]
                    [ Html.label [ class "av-doc-label", A.for "av-view-name" ] [ Html.text "Name" ]
                    , Html.input [ id "av-view-name", class "av-input av-doc-field", A.value f.name, A.maxlength 60, E.onInput (Name >> wrap) ] []
                    , Html.p [ class "av-doc-label" ] [ Html.text "Show docs tagged" ]
                    , Html.div [ class "av-doc-pick-tags av-view-tags" ]
                        (List.map
                            (\( t, color ) ->
                                Html.button
                                    [ A.type_ "button"
                                    , class "av-doc-filter"
                                    , classList [ ( "is-on", List.member t f.tags ) ]
                                    , A.attribute "aria-pressed"
                                        (if List.member t f.tags then
                                            "true"

                                         else
                                            "false"
                                        )
                                    , E.onClick (wrap (ToggleTag t))
                                    ]
                                    [ Html.span [ class ("av-doc-dot is-" ++ color) ] [], Html.text t ]
                            )
                            tags
                        )
                    , Html.p [ class "av-doc-meta av-doc-hint" ] [ Html.text "All of these tags. None: every doc." ]
                    , Html.label [ class "av-doc-label", A.for "av-view-days" ] [ Html.text "Edited within" ]
                    , Html.select [ id "av-view-days", class "av-input av-doc-field av-view-days", E.onInput (Days >> wrap) ]
                        (List.map
                            (\( v, label ) -> Html.option [ A.value v, A.selected (Maybe.withDefault "" (Maybe.map String.fromInt f.editedDays) == v) ] [ Html.text label ])
                            [ ( "", "Any time" ), ( "1", "A day" ), ( "7", "A week" ), ( "30", "30 days" ), ( "90", "90 days" ), ( "365", "A year" ) ]
                        )
                    , Html.p [ class "av-doc-label" ] [ Html.text "Group by" ]
                    , Html.div [ class "av-seg av-view-seg" ] (seg "Nothing" Nothing f.groupBy (GroupBy Nothing) :: List.map (\s -> seg s (Just s) f.groupBy (GroupBy (Just s))) scopes)
                    , Html.p [ class "av-doc-meta av-doc-hint" ] [ Html.text "A scope. Docs without one go in \"none\"." ]
                    , Html.p [ class "av-doc-label" ] [ Html.text "Show as" ]
                    , Html.div [ class "av-seg av-view-seg" ]
                        (seg "List" "list" f.layout (Layout "list")
                            :: (if f.groupBy == Nothing then
                                    []

                                else
                                    [ seg "Board" "board" f.layout (Layout "board") ]
                               )
                        )
                    , Html.p [ class "av-doc-label" ] [ Html.text "Order" ]
                    , Html.div [ class "av-seg av-view-seg" ] [ seg "Newest" "recent" f.sort (Sort "recent"), seg "Title" "title" f.sort (Sort "title") ]
                    , Html.p [ class "av-doc-error-line", id "av-view-error", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" f.error) ]
                    , case ( f.original, f.deleting ) of
                        ( Nothing, _ ) ->
                            Html.text ""

                        ( Just _, False ) ->
                            Html.p [ class "av-doc-meta av-tag-delete" ] [ Html.button [ A.type_ "button", class "av-link-btn av-danger-link", id "av-view-delete", E.onClick (wrap (AskDelete True)) ] [ Html.text "Delete this view" ] ]

                        ( Just _, True ) ->
                            Html.p [ class "av-doc-meta av-tag-delete" ]
                                [ Html.text "Delete this view? The docs stay. "
                                , Html.button [ A.type_ "button", class "av-link-btn av-danger-link", id "av-view-delete-go", E.onClick (wrap Delete) ] [ Html.text "Delete" ]
                                , Html.button [ A.type_ "button", class "av-link-btn", E.onClick (wrap (AskDelete False)) ] [ Html.text "Cancel" ]
                                ]
                    ]
                ]
            ]
