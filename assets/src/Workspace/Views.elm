module Workspace.Views exposing
    ( Board
    , Card
    , Column
    , Context
    , Model
    , Msg(..)
    , View
    , all
    , boardOf
    , boardView
    , current
    , failed
    , formView
    , init
    , isBoard
    , learn
    , moved
    , refresh
    , saveAs
    , show
    , update
    , viewDecoder
    )

{-| Saved views of the docs (docs/client.md, "Views"; the menu that lists
them is `Workspace.DocsMenus`): a view's board (a column a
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
import Workspace.TagFilter as TagFilter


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

    -- How many docs it shows, as the list of views says (none from an
    -- older server, and on a view's own answer).
    , count : Maybe Int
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

    -- Whether anything in it was changed by hand.
    , touched : Bool

    -- The save of it not answered yet, by its number: set aside, it is
    -- still that answer's. Whether it was changed since it was sent.
    , sent : Maybe Int
    , newer : Bool
    }


type alias Model =
    { views : Load (List View)

    -- How many docs there are, for All docs.
    , total : Maybe Int
    , board : Load Board
    , open : Set String
    , paging : Set String
    , form : Maybe Form

    -- Forms half typed, set aside while another is open; and what Save as
    -- view would have filled in, where a new view was begun already.
    , kept : List Form
    , offered : Maybe Form
    , saves : Int
    }


type Msg
    = GotViews (Result Api.Error ( List View, Maybe Int ))
    | GotBoard String (Result Api.Error Board)
    | ShowAll String
    | GotPage String (Result Api.Error ( List Card, Maybe String ))
    | Name String
    | ToggleTag String
    | Days String
    | GroupBy (Maybe String)
    | Layout String
    | Sort String
    | Replace
    | Save
    | Saved Int (Result Api.Error View)
    | AskDelete Bool
    | Delete
    | Deleted String (Result Api.Error ())


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { views = Waiting, total = Nothing, board = Waiting, open = Set.empty, paging = Set.empty, form = Nothing, kept = [], offered = Nothing, saves = 0 }, refresh ctx )


{-| The views and their counts, asked again.
-}
refresh : Context -> Cmd Msg
refresh ctx =
    Api.get ctx.config
        (ctx.config.apiBase ++ "/doc-views")
        (D.map2 Tuple.pair (D.field "views" (D.list viewDecoder)) (optionalInt "total"))
        GotViews


{-| A count a newer server adds: none when absent.
-}
optionalInt : String -> D.Decoder (Maybe Int)
optionalInt name =
    D.maybe (D.field name D.value)
        |> D.andThen
            (\present ->
                case present of
                    Just _ ->
                        D.map Just (D.field name D.int)

                    Nothing ->
                        D.succeed Nothing
            )


{-| A view as the server says it, in the list of them and with its docs.
-}
viewDecoder : D.Decoder View
viewDecoder =
    D.map8 View
        (D.field "slug" D.string)
        (D.field "name" D.string)
        (D.field "tags" (D.list D.string))
        (D.field "edited_days" (D.nullable D.int))
        (D.field "group_by" (D.nullable D.string))
        (D.field "sort" D.string)
        (D.field "layout" D.string)
        (optionalInt "count")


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


{-| The saved views; none until they have come.
-}
all : Model -> List View
all model =
    case model.views of
        Got views ->
            views

        Waiting ->
            []

        Failed _ ->
            []


{-| Why the views did not come, if they did not.
-}
failed : Model -> Maybe String
failed model =
    case model.views of
        Failed e ->
            Just e

        Waiting ->
            Nothing

        Got _ ->
            Nothing


{-| The saved view named, once the views have come.
-}
current : Model -> String -> Maybe View
current model slug =
    List.filter (\v -> v.slug == slug) (all model) |> List.head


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


uncounted : View -> View
uncounted v =
    { v | count = Nothing }


{-| A docs address: the board fetched when one is shown; the form set for
a view's settings. What was typed in one is there again when its address
is; a new view's that nobody touched is dropped once left (Save as view
fills one in: the next New view starts blank).
-}
show : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
show ctx at model =
    case at of
        DocView slug layout ->
            if isBoard model slug layout then
                ( { model | board = Waiting, open = Set.empty, form = begun model.form, offered = Nothing }, boardOf ctx slug )

            else
                ( { model | form = begun model.form, offered = Nothing }, Cmd.none )

        -- What was typed stays when the views (or the tags) arrive after it.
        ViewNew ->
            ( turnTo Nothing (Just (formOf Nothing)) model, Cmd.none )

        ViewEdit slug ->
            ( turnTo (Just slug) (Maybe.map (Just >> formOf) (current model slug)) { model | offered = Nothing }, Cmd.none )

        _ ->
            ( { model | form = begun model.form, offered = Nothing }, Cmd.none )


begun : Maybe Form -> Maybe Form
begun =
    Maybe.andThen
        (\f ->
            if f.original == Nothing && not (worthKeeping f) then
                Nothing

            else
                Just f
        )


{-| Half typed, or being saved (its answer may be a refusal to show).
-}
worthKeeping : Form -> Bool
worthKeeping f =
    f.touched || f.sent /= Nothing


{-| The form of the view named (none: a new one's): the one begun, else
`fresh`. Another that was half typed is set aside, not lost, and can be
saved again when it is back.
-}
turnTo : Maybe String -> Maybe Form -> Model -> Model
turnTo original fresh model =
    let
        ( its, others ) =
            List.partition (\f -> f.original == original) (List.filterMap identity [ model.form ] ++ model.kept)
    in
    { model
        | form =
            case its of
                f :: _ ->
                    Just f

                [] ->
                    fresh
        , kept = List.filter worthKeeping others |> List.map (\f -> { f | busy = False })
    }


{-| A new view's form from what filters the docs now: these tags, and the
rest from the view they were added on top of, if any. A new view half
typed already stays as it is, and the form says so (`offered`).
-}
saveAs : Maybe View -> List String -> Model -> Model
saveAs on extra model =
    let
        blank =
            formOf Nothing

        filled =
            case on of
                Just v ->
                    { blank | tags = v.tags ++ List.filter (\t -> not (List.member t v.tags)) extra, editedDays = v.editedDays, groupBy = v.groupBy, layout = v.layout, sort = v.sort }

                Nothing ->
                    { blank | tags = extra }

        turned =
            turnTo Nothing (Just filled) model
    in
    case begun turned.form of
        Just f ->
            { turned
                | offered =
                    -- The same but for its name: nothing else to start from.
                    if { f | name = "", touched = False, busy = False, error = Nothing, deleting = False, sent = Nothing, newer = False } == filled then
                        Nothing

                    else
                        Just filled
            }

        Nothing ->
            { turned | form = Just filled, offered = Nothing }


formOf : Maybe View -> Form
formOf view =
    case view of
        Just v ->
            { original = Just v.slug, name = v.name, tags = v.tags, editedDays = v.editedDays, groupBy = v.groupBy, layout = v.layout, sort = v.sort, busy = False, error = Nothing, deleting = False, touched = False, sent = Nothing, newer = False }

        Nothing ->
            { original = Nothing, name = "", tags = [], editedDays = Nothing, groupBy = Nothing, layout = "list", sort = "recent", busy = False, error = Nothing, deleting = False, touched = False, sent = Nothing, newer = False }


{-| The views as they are now (`next`). An address that came before them
is shown now; a view as it was is left alone (its board is up already).
-}
arrived : Context -> DocsAt -> Model -> Model -> ( Model, Cmd Msg, Maybe String )
arrived ctx at next model =
    let
        ( shown, cmd ) =
            case at of
                DocView slug _ ->
                    if same slug model next then
                        ( next, Cmd.none )

                    else
                        show ctx at next

                _ ->
                    show ctx at next
    in
    ( shown, cmd, Nothing )


{-| Whether the address is a view's form.
-}
formAt : DocsAt -> Bool
formAt at =
    case at of
        ViewNew ->
            True

        ViewEdit _ ->
            True

        _ ->
            False


{-| Whether the view named is the same in both, whatever its count.
-}
same : String -> Model -> Model -> Bool
same slug a b =
    Maybe.map uncounted (current a slug) == Maybe.map uncounted (current b slug)


{-| Whether the view the list shows is another now than the one the list
was asked for: changed, or gone. The views' first arrival is neither (the
list was asked at the same moment).
-}
moved : String -> Model -> Model -> Bool
moved slug before now =
    case before.views of
        Waiting ->
            False

        Failed _ ->
            not (same slug before now)

        Got _ ->
            not (same slug before now)


{-| A view as a list of its docs says it is now; before the views have
come, they will say.
-}
learn : Context -> DocsAt -> View -> Model -> ( Model, Cmd Msg )
learn ctx at view model =
    let
        next =
            { model | views = put view model.views }
    in
    if same view.slug model next then
        ( model, Cmd.none )

    else
        arrived ctx at next model |> (\( m, cmd, _ ) -> ( m, cmd ))


{-| A view in its place among the others (a new one last), with the count
the last one had.
-}
put : View -> Load (List View) -> Load (List View)
put view load =
    case load of
        Got views ->
            if List.any (\v -> v.slug == view.slug) views then
                Got
                    (List.map
                        (\v ->
                            if v.slug == view.slug then
                                { view | count = v.count }

                            else
                                v
                        )
                        views
                    )

            else
                Got (views ++ [ view ])

        Waiting ->
            load

        Failed _ ->
            load


update : Context -> DocsAt -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update ctx at msg model =
    let
        path a =
            Just (Route.toPath ctx.config.pageBase (Route.Docs a))

        form f =
            ( { model | form = Maybe.map f model.form }, Cmd.none, Nothing )

        typed f =
            form (f >> (\g -> { g | touched = True, newer = True }))
    in
    case msg of
        GotViews result ->
            case ( result, model.views ) of
                ( Err _, Got _ ) ->
                    -- The ones we have stay.
                    ( model, Cmd.none, Nothing )

                ( Err e, _ ) ->
                    ( { model | views = Failed (Api.errorMessage e) }, Cmd.none, Nothing )

                ( Ok ( views, total ), _ ) ->
                    arrived ctx at { model | views = Got views, total = total } model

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
            typed (\f -> { f | name = v, error = Nothing })

        ToggleTag t ->
            typed
                (\f -> { f | tags = TagFilter.toggle t f.tags })

        Days v ->
            typed (\f -> { f | editedDays = String.toInt v })

        GroupBy g ->
            typed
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
            typed (\f -> { f | layout = l })

        Sort s ->
            typed (\f -> { f | sort = s })

        Replace ->
            case model.offered of
                Just _ ->
                    ( { model | form = model.offered, offered = Nothing }, Cmd.none, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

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
                        ( { model | form = Just { f | busy = True, error = Nothing, sent = Just (model.saves + 1), newer = False }, saves = model.saves + 1 }
                        , Api.post ctx.config url body (D.field "view" viewDecoder) (Saved (model.saves + 1))
                        , Nothing
                        )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Saved n result ->
            -- The form open may be another by now: the answer is for the
            -- one it was sent from, wherever that is.
            let
                its f =
                    f.sent == Just n

                each change =
                    { model | form = Maybe.andThen change model.form, kept = List.filterMap change model.kept }
            in
            case result of
                Ok v ->
                    let
                        -- Changed while it was saved: kept, an edit of the
                        -- view it is now.
                        saved f =
                            if not (its f) then
                                Just f

                            else if f.newer then
                                Just { f | original = Just v.slug, busy = False, sent = Nothing }

                            else
                                Nothing

                        next =
                            each saved
                    in
                    ( { next | views = put v model.views }
                    , refresh ctx
                    , if Maybe.map its model.form == Just True && formAt at then
                        if next.form == Nothing then
                            path (DocView v.slug Nothing)

                        else
                            path (ViewEdit v.slug)

                      else
                        Nothing
                    )

                Err e ->
                    ( each
                        (\f ->
                            if its f then
                                Just { f | busy = False, sent = Nothing, error = Just (Api.errorMessage e) }

                            else
                                Just f
                        )
                    , Cmd.none
                    , Nothing
                    )

        AskDelete on ->
            form (\f -> { f | deleting = on })

        Delete ->
            case model.form |> Maybe.andThen .original of
                Just slug ->
                    ( model, Api.post ctx.config (ctx.config.apiBase ++ "/doc-views/" ++ slug ++ "/delete") (Enc.object []) (D.succeed ()) (Deleted slug), Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Deleted slug result ->
            let
                its f =
                    f.original == Just slug

                eachForm change =
                    { model | form = Maybe.map change model.form, kept = List.map change model.kept }
            in
            case result of
                Ok () ->
                    ( { model
                        | form =
                            if Maybe.map its model.form == Just True then
                                Nothing

                            else
                                model.form
                        , kept = List.filter (its >> not) model.kept
                      }
                    , refresh ctx
                    , if at == ViewEdit slug then
                        path DocList

                      else
                        Nothing
                    )

                Err e ->
                    ( eachForm
                        (\f ->
                            if its f then
                                { f | error = Just (Api.errorMessage e) }

                            else
                                f
                        )
                    , Cmd.none
                    , Nothing
                    )



-- VIEW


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
Delete this view for a saved one. `back` is the head's way back to the
rail, on a phone.
-}
formView : { back : Html msg } -> List ( String, String ) -> List String -> Model -> (Msg -> msg) -> List (Html msg)
formView { back } tags scopes model wrap =
    case model.form of
        Nothing ->
            case model.views of
                Waiting ->
                    [ Html.header [ class "av-head av-detail-head av-docs-detail-head" ] [ back ]
                    , Html.div [ class "av-detail" ] [ Html.div [ class "av-skel av-kn-skel" ] [] ]
                    ]

                _ ->
                    [ Html.header [ class "av-head av-detail-head av-docs-detail-head" ] [ back ]
                    , Html.div [ class "av-detail" ] [ Html.p [ class "av-kn-refused" ] [ Html.text "No view at this address." ] ]
                    ]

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
                [ back
                , Html.div [ class "av-head-main" ]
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
                    [ if model.offered == Nothing then
                        Html.text ""

                      else
                        Html.p [ class "av-doc-meta av-view-kept", id "av-view-kept" ]
                            [ Html.text "You had started this view. "
                            , Html.button [ A.type_ "button", class "av-link-btn", id "av-view-replace", E.onClick (wrap Replace) ] [ Html.text "Start from what filters the docs now" ]
                            ]
                    , Html.label [ class "av-doc-label", A.for "av-view-name" ] [ Html.text "Name" ]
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
