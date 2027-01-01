module Workspace.Views exposing
    ( Context
    , Model
    , Msg(..)
    , View
    , all
    , behind
    , boardOf
    , boardView
    , current
    , failed
    , formView
    , hear
    , init
    , isBoard
    , learn
    , look
    , lost
    , moved
    , moving
    , opening
    , orderOf
    , overBoard
    , refresh
    , rowsOf
    , saveAs
    , settled
    , show
    , update
    , viewDecoder
    )

{-| Saved views of the docs (docs/client.md, "Views"; the menu that lists
them is `Workspace.DocsMenus`): a view's board (a column a
tag of its scope, in the tags' order, then "none"; each paging on its
own; side by side from 1024px, stacked sections under it; a card is
moved by hand, `<av-board>`, or by its Move to menu, and what either does
is decided in `Workspace.Board`), and a view's
settings (its name, the tags it asks for, edited within, group by,
show as, order). The address names the view and its layout:
`<pageBase>/docs?view=<slug>&layout=board`.
-}

import Browser.Dom as Dom
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Html.Keyed as Keyed
import Json.Decode as D
import Json.Encode as Enc
import Process
import Set exposing (Set)
import Task
import Ui.Field as Field
import Workspace.Board as Board exposing (Board, Card, Desk, Rules)
import Workspace.Config exposing (Config)
import Workspace.Follow as Follow exposing (Follow)
import Workspace.Http as Api
import Workspace.Icon as Icon
import Workspace.Pins as Pins
import Workspace.Route as Route exposing (DocsAt(..))
import Workspace.TagFilter as TagFilter exposing (Key(..))


type alias Context =
    { config : Config
    , now : Int

    -- Whether the Docs are what the reader sees.
    , seen : Bool

    -- How many changes of the pinned views are known (`Pins.now`), for the
    -- views asked for now to carry.
    , pins : Int
    }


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

    -- The hand on the board, the moves the server has not answered; the
    -- card whose Move to is open; the card the focus goes with, by a
    -- number each time (`<av-board data-focus>`).
    , desk : Desk

    -- What others wrote since it was asked for; and whether the views are
    -- to be asked again once nothing is going on at it.
    , follow : Follow
    , later : Bool
    , menu : Maybe MoveMenu
    , focus : ( Int, String )
    , open : Set String

    -- The columns whose next page is wanted, and whether it is asked for.
    , paging : Dict String Bool
    , form : Maybe Form

    -- Forms half typed, set aside while another is open; and what Save as
    -- view would have filled in, where a new view was begun already.
    , kept : List Form
    , offered : Maybe Form
    , saves : Int
    }


{-| The Move to menu: whose, the row the focus is on, where it hangs.
-}
type alias MoveMenu =
    { slug : String, at : Int, place : Board.Place }


{-| An answer to `doc-views`: the views, how many docs there are, and the
slugs of those the reader pinned (`Workspace.DocsPane` keeps them).
-}
type alias Listed =
    { views : List View, total : Maybe Int, pins : Pins.Read (List String) }


type Msg
    = GotViews (Result Api.Error Listed)
    | GotBoard String (Result Api.Error Board)
    | ShowAll String
    | GotPage String String Int (Result Api.Error ( List Card, Maybe String ))
    | Hand Board.Sign
    | AskMove String
    | MoveAt String (Result Dom.Error ( Dom.Element, Dom.Viewport ))
    | MoveKey Key
    | MoveTo String
    | CloseMove
    | CloseSaid Bool
    | Moved String (Result Api.Error ( Card, Int ))
    | BoardAgain String Int (Result Api.Error Board)
    | Due Int
    | Idle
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
    ( { views = Waiting, total = Nothing, board = Waiting, desk = Board.desk, follow = Follow.start, later = False, menu = Nothing, focus = ( 0, "" ), open = Set.empty, paging = Dict.empty, form = Nothing, kept = [], offered = Nothing, saves = 0 }, refresh ctx )


{-| The views and their counts, asked again.
-}
refresh : Context -> Cmd Msg
refresh ctx =
    Api.get ctx.config
        (ctx.config.apiBase ++ "/doc-views")
        (D.map3 Listed
            (D.field "views" (D.list viewDecoder))
            (optionalInt "total")
            (TagFilter.optional "pins" (D.list D.string) |> D.map (Maybe.withDefault [] >> Pins.Read ctx.pins))
        )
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
    D.map2 (Board.Board slug)
        (D.field "columns"
            (D.list
                (D.map4 Board.Column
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


{-| A view's order in words, when it is not the newest change first (every
list's own, so it goes without saying).
-}
orderOf : View -> Maybe String
orderOf v =
    case v.sort of
        "oldest" ->
            Just "oldest first"

        "title" ->
            Just "by title"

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
    Api.get ctx.config (boardPath ctx slug) (boardDecoder slug) (GotBoard slug)


boardPath : Context -> String -> String
boardPath ctx slug =
    ctx.config.apiBase ++ "/docs-board?view=" ++ slug


{-| As many rows of each column as are here (`Board.asFar`).
-}
rowsOf : Model -> String
rowsOf model =
    case model.board of
        Got b ->
            case Board.asFar b of
                [] ->
                    ""

                some ->
                    "&rows=" ++ (List.map (\( tag, n ) -> String.replace ":" "%3A" tag ++ "%3A" ++ String.fromInt n) some |> String.join ",")

        Waiting ->
            ""

        Failed _ ->
            ""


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
    let
        ( shown, cmd ) =
            showAt ctx at { model | follow = Follow.read model.follow }
    in
    if model.follow.other then
        -- Something was heard with no board to see it: the views may be old.
        ( shown, Cmd.batch [ cmd, refresh ctx ] )

    else
        ( shown, cmd )


showAt : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
showAt ctx at model =
    case at of
        DocView slug layout ->
            if isBoard model slug layout then
                ( { model | board = Waiting, desk = leftAlone (model.board == Waiting) model.desk, menu = Nothing, open = Set.empty, paging = Dict.empty, form = begun model.form, offered = Nothing }, boardOf ctx slug )

            else
                ( away { model | form = begun model.form, offered = Nothing }, Cmd.none )

        -- What was typed stays when the views (or the tags) arrive after it.
        ViewNew ->
            ( turnTo Nothing (Just (formOf Nothing)) (away model), Cmd.none )

        ViewEdit slug ->
            ( turnTo (Just slug) (Maybe.map (Just >> formOf) (current model slug)) (away { model | offered = Nothing }), Cmd.none )

        _ ->
            ( away { model | form = begun model.form, offered = Nothing }, Cmd.none )


{-| The desk of a board just come to: nothing in the hand, and the moves
still on their way. Those may or may not be in the board about to come, so
it is asked for again after them. The line about a move made on a board
that was up goes with it; one that failed after that is `unseen`.
-}
leftAlone : Bool -> Desk -> Desk
leftAlone unseen d =
    { d
        | hand = Board.Still
        , landed = Set.empty
        , stale = d.moves /= []
        , asking = False
        , turn = d.turn + 1
        , said =
            if unseen then
                d.said

            else
                Nothing
    }


{-| No board up: it is asked for when there is one again.
-}
away : Model -> Model
away model =
    { model | board = Waiting, desk = leftAlone (model.board == Waiting) model.desk, menu = Nothing }


{-| What following goes by at this address. Views that did not come may
make it a board.
-}
sight : Context -> DocsAt -> Model -> Follow.At
sight ctx at model =
    let
        ( board, wanted ) =
            case at of
                DocView slug layout ->
                    ( isBoard model slug layout, failed model /= Nothing )

                _ ->
                    ( False, False )
    in
    { reader = ctx.config.reader.name
    , seen = ctx.seen && (board || wanted)
    , asking = model.desk.asking || (board && model.board == Waiting)
    }


{-| What was asked for to show this address and has not come.
-}
opening : DocsAt -> Model -> Follow.Out
opening at model =
    case ( model.views, at ) of
        ( Waiting, _ ) ->
            Follow.ViewsOut

        ( _, DocView slug layout ) ->
            if isBoard model slug layout && model.board == Waiting then
                Follow.BoardOut

            else
                Follow.NothingOut

        _ ->
            Follow.NothingOut


{-| Something was written in the workspace: a board up is asked for again,
soon, and else once there is one.
-}
hear : Context -> DocsAt -> Follow.Heard -> Model -> ( Model, Cmd Msg )
hear ctx at heard model =
    waits model (Follow.hear (sight ctx at model) heard model.follow)


{-| The page is seen again.
-}
look : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
look ctx at model =
    waits model (Follow.wake (sight ctx at model) model.follow)


{-| An ask of the server's failed: it is asked again after a while.
-}
retry : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
retry ctx at model =
    waits model (Follow.failed (sight ctx at model) model.follow)


waits : Model -> ( Follow, Maybe Float ) -> ( Model, Cmd Msg )
waits model ( follow_, wait ) =
    ( { model | follow = follow_ }
    , case wait of
        Just ms ->
            Process.sleep ms |> Task.perform (always (Due follow_.turn))

        Nothing ->
            Cmd.none
    )


{-| Whether the board was asked for again after more than docs changed, so
the tags are old too.
-}
behind : Model -> Model -> Bool
behind before now =
    before.follow.other && not now.follow.other


{-| Nothing in the hand, no menu open and no move unanswered: what others
changed may be drawn.
-}
free : Model -> Bool
free model =
    model.desk.moves == [] && model.desk.hand == Board.Still && model.menu == Nothing


{-| Whether a move made here is not answered yet.
-}
moving : Model -> Bool
moving model =
    model.desk.moves /= []


{-| Whether the moves made on a board are all answered now, and were not.
-}
settled : Model -> Model -> Bool
settled before now =
    moving before && not (moving now)


{-| What a view says of its board; a view not known (yet) groups by
nothing.
-}
rulesOf : Model -> String -> Rules
rulesOf model slug =
    case current model slug of
        Just v ->
            { scope = Maybe.withDefault "" v.groupBy, sort = v.sort, own = v.tags }

        Nothing ->
            { scope = "", sort = "recent", own = [] }


{-| The board as it is drawn, with the moves not answered yet.
-}
drawn : Model -> Maybe Board
drawn model =
    case model.board of
        Got b ->
            Just (Board.shown (rulesOf model b.slug) model.desk b)

        Waiting ->
            Nothing

        Failed _ ->
            Nothing


{-| A card asked to another column: drawn there at once, its move at the
server when none of its is.
-}
move : Context -> Bool -> String -> String -> Model -> ( Model, Cmd Msg )
move ctx byMenu slug to model =
    case drawn model of
        Just b ->
            let
                d =
                    Board.queue (rulesOf model b.slug) byMenu b slug to model.desk

                next =
                    { model | desk = d }

                below =
                    -- A phone shows a column's first three.
                    drawn next
                        |> Maybe.andThen (Board.columnOf slug)
                        |> Maybe.map (.docs >> List.take 3 >> List.all (\c -> c.slug /= slug))
            in
            send ctx
                { next
                    | open =
                        if below == Just True then
                            Set.insert to model.open

                        else
                            model.open
                    , focus = follow byMenu slug model.focus
                }

        Nothing ->
            ( model, Cmd.none )


follow : Bool -> String -> ( Int, String ) -> ( Int, String )
follow on slug ( n, last ) =
    if on then
        ( n + 1, slug )

    else
        ( n, last )


{-| The moves whose turn it is, asked of the server; the pages wanted, once
every move is answered (each shifts what a page starts at, so a page asked
again waits for that, and is asked once a burst of moves at most); and the
board again, when it is to be and nothing is going on at it.
-}
send : Context -> Model -> ( Model, Cmd Msg )
send ctx model =
    let
        d =
            model.desk

        ( now, moves ) =
            Board.sendable d.moves

        tagOr tag =
            if tag == "none" then
                Enc.null

            else
                Enc.string tag

        post m =
            Api.post ctx.config
                (ctx.config.apiBase ++ "/docs/" ++ m.card.slug ++ "/move")
                (Enc.object [ ( "from", tagOr m.from ), ( "to", tagOr m.to ) ])
                (D.field "doc" (D.map2 Tuple.pair cardDecoder (D.oneOf [ D.field "version" D.int, D.succeed 0 ])))
                (Moved m.card.slug)

        again =
            -- One at a time: what is heard while it is asked is asked after.
            if d.stale && not d.asking && free model then
                drawn model |> Maybe.map .slug

            else
                Nothing

        ( pages, paging ) =
            case ( moves, model.board ) of
                ( [], Got b ) ->
                    ( List.filter (\c -> Dict.get c.tag model.paging == Just False) b.columns |> List.map (pageOf ctx model b.slug)
                    , Dict.map (\_ _ -> True) model.paging
                    )

                _ ->
                    ( [], model.paging )
    in
    ( { model
        | desk = { d | moves = moves, stale = d.stale && again == Nothing, asking = d.asking || again /= Nothing }
        , paging = paging
        , later = model.later && not (free model)
      }
    , Cmd.batch
        (List.map post now
            ++ pages
            ++ (if model.later && free model then
                    [ refresh ctx ]

                else
                    []
               )
            ++ (case again of
                    Just slug ->
                        [ Api.get ctx.config (boardPath ctx slug ++ rowsOf model) (boardDecoder slug) (BoardAgain slug d.turn) ]

                    Nothing ->
                        []
               )
        )
    )


pageOf : Context -> Model -> String -> Board.Column -> Cmd Msg
pageOf ctx model slug column =
    Api.get ctx.config
        (ctx.config.apiBase ++ "/docs?view=" ++ slug ++ "&column=" ++ String.replace ":" "%3A" column.tag ++ "&offset=" ++ String.fromInt (Board.pageFrom model.desk column))
        (D.map2 Tuple.pair (D.field "docs" (D.list cardDecoder)) (D.field "more" (D.nullable D.string)))
        (GotPage slug column.tag model.desk.turn)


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


{-| A new view's form from what filters the docs now: these tags, all of
them, and the rest from the view some were added on top of, if any. A new
view half typed already stays as it is, and the form says so (`offered`).
-}
saveAs : Maybe View -> List String -> Model -> Model
saveAs on tags model =
    let
        blank =
            formOf Nothing

        filled =
            case on of
                Just v ->
                    { blank | tags = tags, editedDays = v.editedDays, groupBy = v.groupBy, layout = v.layout, sort = v.sort }

                Nothing ->
                    { blank | tags = tags }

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
is shown now; a view as it was is left alone (its board is up already). A
board up whose view was changed stays, and is asked for again, unless it
is grouped by another scope now; under the hand, the views it goes by stay
too, and are asked for again after.
-}
arrived : Context -> DocsAt -> Model -> Model -> ( Model, Cmd Msg, Maybe String )
arrived ctx at next model =
    let
        ( shown, cmd ) =
            case at of
                DocView slug layout ->
                    if same slug model next then
                        ( next, Cmd.none )

                    else if drawn model /= Nothing && not (free model) then
                        ( { model | later = True }, Cmd.none )

                    else if drawn model /= Nothing && isBoard next slug layout && (rulesOf model slug).scope == (rulesOf next slug).scope then
                        next.desk |> (\d -> send ctx { next | desk = { d | stale = True } })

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


{-| The view whose address this is.
-}
boardAt : DocsAt -> Maybe String
boardAt at =
    case at of
        DocView slug _ ->
            Just slug

        _ ->
            Nothing


still : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Maybe String )
still ( model, cmd ) =
    ( model, cmd, Nothing )


focusOn : String -> Cmd Msg
focusOn target =
    Dom.focus target |> Task.attempt (always Idle)


moveButtonId : String -> String
moveButtonId slug =
    "av-move-" ++ slug


moveRowId : Int -> String
moveRowId i =
    "av-move-to-" ++ String.fromInt i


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
                    retry ctx at model |> still

                ( Err e, _ ) ->
                    retry ctx at { model | views = Failed (Api.errorMessage e) } |> still

                ( Ok listed, _ ) ->
                    arrived ctx at { model | views = Got listed.views, total = listed.total } model

        GotBoard slug result ->
            if boardAt at == Just slug then
                let
                    d =
                        model.desk |> (\desk -> { desk | asking = False })
                in
                case result of
                    Ok b ->
                        send ctx { model | board = Got b, desk = d } |> still

                    Err e ->
                        retry ctx at { model | board = Failed (Api.errorMessage e), desk = { d | stale = False } } |> still

            else
                -- Another's by now.
                ( model, Cmd.none, Nothing )

        ShowAll tag ->
            case model.board of
                Got b ->
                    let
                        more =
                            List.any (\c -> c.tag == tag && c.more /= Nothing) b.columns
                    in
                    send ctx
                        { model
                            | open = Set.insert tag model.open
                            , paging =
                                if more && not (Dict.member tag model.paging) then
                                    Dict.insert tag False model.paging

                                else
                                    model.paging
                        }
                        |> still

                _ ->
                    ( model, Cmd.none, Nothing )

        GotPage slug tag turn result ->
            case ( model.board, Dict.get tag model.paging ) of
                ( Got b, Just True ) ->
                    if b.slug /= slug then
                        ( model, Cmd.none, Nothing )

                    else
                        case result of
                            Ok page ->
                                if turn /= model.desk.turn || model.desk.moves /= [] then
                                    -- Cards were moved since it was asked for,
                                    -- so it may start past one not here.
                                    send ctx { model | paging = Dict.insert tag False model.paging } |> still

                                else
                                    -- A board asked for before it has fewer rows.
                                    ( { model
                                        | paging = Dict.remove tag model.paging
                                        , board = Got (Board.paged tag page b)
                                        , desk = model.desk |> (\d -> { d | turn = d.turn + 1 })
                                      }
                                    , Cmd.none
                                    , Nothing
                                    )

                            Err _ ->
                                ( { model | paging = Dict.remove tag model.paging }, Cmd.none, Nothing )

                _ ->
                    ( model, Cmd.none, Nothing )

        Hand sign ->
            case drawn model of
                Just b ->
                    let
                        ( hand, drop ) =
                            Board.hold b sign model.desk.hand

                        d =
                            model.desk

                        next =
                            { model | desk = { d | hand = hand } }
                    in
                    case drop of
                        Just ( slug, to ) ->
                            move ctx False slug to next |> still

                        Nothing ->
                            send ctx next |> still

                Nothing ->
                    ( model, Cmd.none, Nothing )

        AskMove slug ->
            ( model
            , Task.map2 Tuple.pair (Dom.getElement (moveButtonId slug)) Dom.getViewport |> Task.attempt (MoveAt slug)
            , Nothing
            )

        MoveAt slug result ->
            case ( drawn model, result ) of
                ( Just b, Ok ( button, screen ) ) ->
                    let
                        at_ =
                            List.indexedMap Tuple.pair b.columns
                                |> List.filter (\( _, c ) -> List.any (\d -> d.slug == slug) c.docs)
                                |> List.head
                                |> Maybe.map Tuple.first
                                |> Maybe.withDefault 0

                        box =
                            button.element
                    in
                    ( { model
                        | menu =
                            Just
                                { slug = slug
                                , at = at_
                                , place =
                                    Board.menuPlace { box | x = box.x - screen.viewport.x, y = box.y - screen.viewport.y }
                                        { width = screen.viewport.width, height = screen.viewport.height }
                                        (List.length b.columns)
                                }
                      }
                    , focusOn (moveRowId at_)
                    , Nothing
                    )

                _ ->
                    ( model, Cmd.none, Nothing )

        MoveKey key ->
            case ( model.menu, drawn model ) of
                ( Just m, Just b ) ->
                    let
                        to i =
                            ( { model | menu = Just { m | at = i } }, focusOn (moveRowId i), Nothing )

                        step_ =
                            to (TagFilter.move key (List.length b.columns) (Just m.at) |> Maybe.withDefault m.at)
                    in
                    case key of
                        Away ->
                            update ctx at CloseMove model

                        Press ->
                            case List.drop m.at b.columns |> List.head of
                                Just c ->
                                    update ctx at (MoveTo c.tag) model

                                Nothing ->
                                    ( model, Cmd.none, Nothing )

                        Letter letter ->
                            -- By the tag's own name: its scope is every row's.
                            to (TagFilter.startingWith letter (List.map (.tag >> String.split ":" >> List.reverse >> List.head >> Maybe.withDefault "") b.columns) m.at)

                        Down ->
                            step_

                        Up ->
                            step_

                        Home ->
                            step_

                        End ->
                            step_

                        Right ->
                            step_

                        Left ->
                            step_

                _ ->
                    ( model, Cmd.none, Nothing )

        MoveTo to ->
            case ( model.menu, drawn model ) of
                ( Just m, Just b ) ->
                    if (Board.columnOf m.slug b |> Maybe.map .tag) == Just to then
                        update ctx at CloseMove model

                    else
                        move ctx True m.slug to { model | menu = Nothing } |> still

                _ ->
                    ( { model | menu = Nothing }, Cmd.none, Nothing )

        CloseMove ->
            let
                ( next, cmd ) =
                    send ctx { model | menu = Nothing }
            in
            ( next
            , Cmd.batch
                [ cmd
                , case model.menu of
                    Just m ->
                        focusOn (moveButtonId m.slug)

                    Nothing ->
                        Cmd.none
                ]
            , Nothing
            )

        CloseSaid byKey ->
            let
                d =
                    model.desk
            in
            -- By a key, the focus was on its Close: to the card, then.
            ( { model
                | desk = { d | said = Nothing }
                , focus = follow byKey (Maybe.map .slug d.said |> Maybe.withDefault "") model.focus
              }
            , Cmd.none
            , Nothing
            )

        Moved slug result ->
            case result of
                Ok ( card, version ) ->
                    let
                        ( board, d ) =
                            case model.board of
                                Got b ->
                                    Board.confirm (rulesOf model b.slug) card (Just b) model.desk

                                Waiting ->
                                    Board.confirm (rulesOf model "") card Nothing model.desk

                                Failed _ ->
                                    Board.confirm (rulesOf model "") card Nothing model.desk
                    in
                    send ctx { model | desk = d, board = Maybe.map Got board |> Maybe.withDefault model.board, follow = Follow.own slug version model.follow } |> still

                Err e ->
                    let
                        ( byMenu, d ) =
                            Board.fail slug (Api.errorMessage e) model.desk
                    in
                    send ctx { model | desk = d, focus = follow (byMenu && model.menu == Nothing) slug model.focus } |> still

        BoardAgain slug turn result ->
            let
                d =
                    model.desk |> (\desk -> { desk | asking = False })

                busy =
                    d.turn /= turn || not (free model)
            in
            case ( model.board, result ) of
                ( Got old, Ok new ) ->
                    if old.slug /= slug then
                        ( model, Cmd.none, Nothing )

                    else if busy then
                        -- Older than what is here, or it would move what is
                        -- under the pointer: once more, after.
                        send ctx { model | desk = { d | stale = True } } |> still

                    else
                        -- Another turn: a page asked for before it may start
                        -- past a card that is gone from the column now.
                        send ctx
                            { model
                                | board = Got new
                                , desk = { d | landed = Set.empty, turn = d.turn + 1 }
                            }
                            |> still

                ( Got old, Err _ ) ->
                    if old.slug /= slug then
                        ( model, Cmd.none, Nothing )

                    else
                        -- The board here stays.
                        retry ctx at { model | desk = { d | stale = False } } |> still

                _ ->
                    ( model, Cmd.none, Nothing )

        Due turn ->
            let
                ( follow_, ask, wait ) =
                    Follow.due (sight ctx at model) turn model.follow

                ( waiting, cmd ) =
                    waits { model | later = model.later || (ask && model.follow.other) } ( follow_, wait )

                d =
                    model.desk

                ( next, more ) =
                    if not ask then
                        ( waiting, Cmd.none )

                    else
                        case ( model.board, boardAt at ) of
                            ( Got _, _ ) ->
                                send ctx { waiting | desk = { d | stale = True } }

                            ( Failed _, Just slug ) ->
                                send ctx { waiting | desk = { d | asking = True } }
                                    |> Tuple.mapSecond (\c -> Cmd.batch [ c, boardOf ctx slug ])

                            _ ->
                                send ctx waiting
            in
            ( next, Cmd.batch [ cmd, more ], Nothing )

        Idle ->
            ( model, Cmd.none, Nothing )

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
cards and Show all. `<av-board>` (assets/js/workspace/workspace\_board.js)
says what the hand does with a card and draws the card in it; `data-card`
and `data-column` are what it goes by.
-}
boardView : Context -> Model -> (String -> Html msg) -> (Msg -> msg) -> List (Html msg)
boardView ctx model chip wrap =
    case ( model.board, drawn model ) of
        ( Failed e, _ ) ->
            [ Html.p [ class "av-kn-refused" ] [ Html.text e ] ]

        ( _, Just b ) ->
            let
                tagColumns =
                    List.length (List.filter (\c -> c.tag /= "none") b.columns)

                inHand =
                    Board.held model.desk.hand
            in
            (if b.inScope > tagColumns then
                [ Html.p [ class "av-doc-meta av-board-capped", id "av-board-capped" ]
                    [ Html.text ("Showing the first " ++ String.fromInt tagColumns ++ " of " ++ String.fromInt b.inScope) ]
                ]

             else
                []
            )
                ++ [ Html.node "av-board"
                        [ class "av-board"
                        , classList [ ( "is-held", inHand /= Nothing ) ]
                        , id "av-board"
                        , A.tabindex -1
                        , A.attribute "data-turn" (String.fromInt model.desk.turn)
                        , A.attribute "data-focus" (String.fromInt (Tuple.first model.focus) ++ " " ++ Tuple.second model.focus)
                        , E.on "av-hand" (D.map (Hand >> wrap) (D.field "detail" Board.signDecoder))
                        ]
                        (List.map (columnView ctx model chip wrap (rulesOf model b.slug)) b.columns)
                   ]

        ( _, Nothing ) ->
            [ Html.div [ class "av-board" ] (List.repeat 4 (Html.div [ class "av-board-col" ] [ Html.div [ class "av-skel av-kn-skel" ] [] ])) ]


columnChip : (String -> Html msg) -> String -> Html msg
columnChip chip tag =
    if tag == "none" then
        Html.span [ class "av-doc-tag" ] [ Html.span [ class "av-doc-dot is-grey" ] [], Html.text "none" ]

    else
        chip tag


columnView : Context -> Model -> (String -> Html msg) -> (Msg -> msg) -> Rules -> Board.Column -> Html msg
columnView ctx model chip wrap rules c =
    let
        open =
            Set.member c.tag model.open

        under =
            (Board.held model.desk.hand |> Maybe.andThen Tuple.second) == Just c.tag
    in
    Html.section
        [ class "av-board-col"
        , classList [ ( "is-open", open ), ( "is-over", under ) ]
        , id ("av-board-col-" ++ c.tag)
        , A.attribute "data-column" c.tag
        , A.attribute "data-says" (Board.words rules c.tag)
        ]
        [ Html.header [ class "av-board-head" ]
            [ columnChip chip c.tag
            , Html.span [ class "av-board-count" ] [ Html.text (String.fromInt c.count) ]
            ]
        , if c.docs == [] then
            Html.p [ class "av-board-empty" ] [ Html.text "Nothing here." ]

          else
            Keyed.node "ul" [ class "av-board-cards" ] (List.map (\d -> ( d.slug, cardView ctx model chip wrap c.tag d )) c.docs)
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


cardView : Context -> Model -> (String -> Html msg) -> (Msg -> msg) -> String -> Card -> Html msg
cardView ctx model chip wrap column d =
    let
        menuOpen =
            Maybe.map .slug model.menu == Just d.slug
    in
    Html.li
        [ class "av-board-card"
        , classList
            [ ( "is-gap", (Board.held model.desk.hand |> Maybe.map Tuple.first) == Just d.slug )
            , ( "is-landed", Set.member d.slug model.desk.landed )
            , ( "is-open", menuOpen )
            ]
        , A.attribute "data-card" d.slug
        ]
        [ Html.a [ class "av-doc-row av-board-link", A.href (Route.toPath ctx.config.pageBase (Route.Docs (DocPage d.slug))), A.draggable "false" ]
            [ Html.span [ class "av-doc-row-title" ] [ Html.text d.title ]
            , Html.span [ class "av-doc-row-meta" ]
                (List.map chip (List.filter (\t -> t /= column) d.tags) ++ [ Html.span [ class "av-doc-row-by" ] [ Html.text d.by ] ])
            ]
        , Html.button
            [ A.type_ "button"
            , class "av-board-move"
            , id (moveButtonId d.slug)
            , A.attribute "aria-haspopup" "menu"
            , A.attribute "aria-expanded"
                (if menuOpen then
                    "true"

                 else
                    "false"
                )
            , A.attribute "aria-label" ("Move " ++ d.title ++ " to")
            , A.attribute "data-tip" "Move to"
            , E.onClick (wrap (AskMove d.slug))
            ]
            [ Icon.icon "arrows-right-left" Icon.S16 ]
        ]


{-| Over the board, and outside what scrolls: the line about the last move
(read aloud; seen when it says more than the board does), and a card's
Move to menu. `scrim` is the menus' clear layer.
-}
overBoard : Context -> Model -> { chip : String -> Html msg, wrap : Msg -> msg, scrim : msg -> Html msg, onKey : (Key -> msg) -> Html.Attribute msg } -> List (Html msg)
overBoard ctx model c =
    saidView ctx model.desk.said c.wrap
        :: (case ( model.menu, drawn model ) of
                ( Just m, Just b ) ->
                    [ c.scrim (c.wrap CloseMove), moveMenu c (rulesOf model b.slug) m b ]

                _ ->
                    []
           )


saidView : Context -> Maybe Board.Said -> (Msg -> msg) -> Html msg
saidView ctx said wrap =
    Html.div
        [ class "av-board-said"
        , classList [ ( "is-loud", Maybe.map .loud said == Just True ) ]
        , id "av-board-said"
        ]
        (Html.p [ A.attribute "role" "status" ]
            (case said of
                Just s ->
                    [ Html.a [ class "av-board-said-doc", A.href (Route.toPath ctx.config.pageBase (Route.Docs (DocPage s.slug))) ] [ Html.text s.title ]
                    , Html.span [] [ Html.text (" " ++ s.words) ]
                    ]

                Nothing ->
                    []
            )
            :: (if Maybe.map .loud said == Just True then
                    [ Html.button [ A.type_ "button", class "av-board-said-close", id "av-board-said-close", A.attribute "aria-label" "Close", E.on "click" (D.map ((==) 0 >> CloseSaid >> wrap) (D.field "detail" D.int)) ]
                        [ Icon.icon "x-mark" Icon.S16 ]
                    ]

                else
                    []
               )
        )


moveMenu : { c | chip : String -> Html msg, wrap : Msg -> msg, onKey : (Key -> msg) -> Html.Attribute msg } -> Rules -> MoveMenu -> Board -> Html msg
moveMenu c rules m b =
    let
        px name value =
            A.style name (String.fromFloat value ++ "px")

        here =
            Board.columnOf m.slug b |> Maybe.map .tag

        row i column =
            Html.button
                [ A.type_ "button"
                , class "av-menu-row"
                , classList [ ( "is-current", here == Just column.tag ) ]
                , id (moveRowId i)
                , A.attribute "role" "menuitemradio"
                , A.attribute "aria-checked"
                    (if here == Just column.tag then
                        "true"

                     else
                        "false"
                    )
                , A.attribute "tabindex" "-1"
                , E.onClick (c.wrap (MoveTo column.tag))
                ]
                [ Html.span [ class "av-menu-grow av-menu-name" ] [ columnChip c.chip column.tag ]
                , if Board.leaves rules column.tag then
                    Html.span [ class "av-board-menu-out" ] [ Html.text "not in this view" ]

                  else
                    Html.text ""
                , if here == Just column.tag then
                    Icon.icon "check" Icon.S16

                  else
                    Html.text ""
                ]
    in
    Html.div
        [ class "av-menu av-board-menu"
        , id "av-board-menu"
        , A.attribute "role" "menu"
        , A.attribute "aria-label" "Move to"
        , c.onKey (MoveKey >> c.wrap)
        , px "left" m.place.left
        , Maybe.map (px "top") m.place.top |> Maybe.withDefault (A.style "top" "auto")
        , Maybe.map (px "bottom") m.place.bottom |> Maybe.withDefault (A.style "bottom" "auto")
        , px "max-height" m.place.height
        ]
        (Html.p [ class "av-board-menu-label", A.attribute "role" "none" ] [ Html.text "Move to" ]
            :: List.indexedMap row b.columns
        )


{-| A view's settings: its name, the tags it asks for, edited within,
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
                    , Field.view { id = "av-view-name", kind = Field.Words, named = Field.ByLabel, look = "av-input av-doc-field", value = f.name, onInput = Name >> wrap, attrs = [ A.maxlength 60 ] }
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
                    , Html.p [ class "av-doc-meta av-doc-hint" ] [ Html.text "Any of one scope, all of the others. None: every doc." ]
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
                    , Html.div [ class "av-seg av-view-seg" ] [ seg "Newest first" "recent" f.sort (Sort "recent"), seg "Oldest first" "oldest" f.sort (Sort "oldest"), seg "Title" "title" f.sort (Sort "title") ]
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


{-| What was asked to be changed and was not, and why, when this is that answer:
for a page that is gone by then (`Workspace.Page.receive`).
-}
lost : Msg -> Maybe String
lost msg =
    case msg of
        Moved _ r ->
            Api.lost "a card was not moved" r

        Saved _ r ->
            Api.lost "a view was not saved" r

        Deleted _ r ->
            Api.lost "a view was not deleted" r

        _ ->
            Nothing
