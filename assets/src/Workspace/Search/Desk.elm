module Workspace.Search.Desk exposing (Context, Find, Model, Msg(..), Out(..), Pane(..), View, arrive, bannerThread, fresh, init, leave, selectedHit, update, view)

{-| The Search Desk (docs/client.md, "The Search Desk"): one search of
the docs, the threads and their messages. The results on the left, what
is selected on the right as it reads where it is (a thread around the
message, a doc at the match).

Smooth is the rule:

  - The rows shown stay until the next ones arrive (dimmed when the
    server is slow or cannot be reached); nothing blinks between.
  - The selection names its result (`Select`), so results that change
    under it never move it; the pane is read again only when what is
    selected changes.
  - A key pressed while the rows shown are not the typed search's waits
    for them (`Select.queue`, `Select.run`): it never lands on a row of
    the search before.
  - Every answer carries the number of its asking; one that is not the
    last asked is dropped.
  - The address says the Desk (`Address`): typing replaces the entry, so
    Back leaves the Desk and reload reads it again.

The page keeps the model for its life: the last search is there until
it is cleared. Nothing here is live: a message that comes while the
Desk is open does not appear in the results by itself; the next search
(or "Search again") reads it.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Html.Keyed as Keyed
import Json.Decode as D
import Process
import Task
import Time
import Workspace.Api as W
import Workspace.Config exposing (Config)
import Workspace.Found as Found
import Workspace.Http as Http
import Workspace.Icon as Icon
import Workspace.Markdown as Markdown
import Workspace.Route as Route
import Workspace.Search.Address as Address exposing (Address, Kinds(..), Pick(..), State(..))
import Workspace.Search.Api as Api exposing (Hit(..))
import Workspace.Search.Select as Select exposing (Press(..))
import Workspace.Time as WTime


{-| What the page's script is asked (`workspaceFind`): in `root`, mark
`words`, and (when `n` is new) bring `message`, or else the first mark,
into view; `row`: the result's row to keep in the list's view.
-}
type alias Find =
    { root : String, words : List String, message : Maybe Int, n : Int, row : Maybe String }


type alias Context =
    { config : Config
    , focus : String -> Cmd Msg
    , find : Find -> Cmd Msg
    }


type Pane
    = ThreadPane W.ThreadPage
    | DocPane { slug : String, title : String, body : String }


type Trouble
    = Fine
    | Slow
    | Unreachable


type Banner
    = NoBanner
    | BannerAsked Int
    | Banner Api.AgentSearch


type alias Model =
    { address : Address

    -- the query last put in the address bar, and whether the Desk is up
    , wrote : String
    , on : Bool

    -- searches asked, the one on its way, and the typing's count
    , seq : Int
    , asked : Maybe { seq : Int, key : String }
    , typed : Int

    -- the answer shown, and the search it is of (`Address.searchKey`)
    , answer : Maybe { key : String, answer : Api.Answer }
    , trouble : Trouble
    , waiting : List Press
    , browsing : Bool

    -- the pane: what it shows, and what it waits for
    , pane : Maybe Pane
    , paneAsked : Maybe ( Pick, Maybe Int )
    , paneFailed : Bool
    , matches : Maybe { thread : Int, key : String, matches : Api.Matches }
    , finds : Int
    , banner : Banner
    , recent : List String

    -- under 1024px: the pane is up (the second step)
    , reading : Bool

    -- The results after the ones shown are asked for.
    , moreAsked : Bool
    }


type Msg
    = Typed String
    | Settled Int
    | Got Int (Result Http.Error Api.Answer)
    | Late Int
    | Again
    | SetKinds Kinds
    | SetState String
    | SetFrom String
    | Exactly
    | Suggest String
    | More
    | GotMore String Int (Result Http.Error Api.Answer)
    | Key Press
    | Escape
    | Picked Pick (Maybe Int)
    | StepMatch Int
    | Open
    | Unread
    | Clear
    | Recent String
    | Start
    | Boxed
    | GotThread ( Pick, Maybe Int ) (Result Http.Error W.ThreadPage)
    | GotDoc ( Pick, Maybe Int ) (Result Http.Error { slug : String, title : String, body : String })
    | GotMatches Int String (Result Http.Error Api.Matches)
    | GotBanner Int (Result Http.Error Api.AgentSearch)


{-| What the page does: put the Desk's query in the address (replacing
the entry), leave, open a result for real, start a thread about the
words.
-}
type Out
    = None
    | Replace String
    | Leave
    | OpenThread Int (Maybe Int)
    | OpenDoc String
    | StartThread String


init : Model
init =
    { address = Address.empty
    , wrote = ""
    , on = False
    , seq = 0
    , asked = Nothing
    , typed = 0
    , answer = Nothing
    , trouble = Fine
    , waiting = []
    , browsing = False
    , pane = Nothing
    , paneAsked = Nothing
    , paneFailed = False
    , matches = Nothing
    , finds = 0
    , banner = NoBanner
    , recent = []
    , reading = False
    , moreAsked = False
    }


box : String
box =
    "av-desk-q"


paneId : String
paneId =
    "av-desk-pane"


{-| The rows shown are the typed search's own.
-}
fresh : Model -> Bool
fresh model =
    Maybe.map .key model.answer == Just (Address.searchKey model.address)


hits : Model -> List Hit
hits model =
    model.answer |> Maybe.map (.answer >> .hits) |> Maybe.withDefault []


selection : Model -> Select.Selection
selection model =
    { pick = model.address.pick, message = model.address.message }


{-| The thread of the agent's search the Desk was opened from, once its
door has said it.
-}
bannerThread : Model -> Maybe Int
bannerThread model =
    case model.banner of
        Banner s ->
            Just s.threadId

        _ ->
            Nothing


selectedHit : Model -> Maybe Hit
selectedHit model =
    model.address.pick |> Maybe.andThen (\p -> hits model |> List.filter (\h -> Api.pickOf h == p) |> List.head)


{-| The address names the Desk: `query` as it has it. What the Desk
itself wrote there comes back as an echo and changes nothing; an empty
one finds the last search still there; anything else (Back, a link, a
reload) is read.
-}
arrive : Context -> String -> Model -> ( Model, Cmd Msg, Out )
arrive ctx query model =
    let
        up =
            { model | on = True }

        focus =
            if model.on then
                Cmd.none

            else
                ctx.focus box
    in
    if query == Address.toQuery model.address || (model.on && query == model.wrote) then
        let
            ( asked, cmd ) =
                if fresh up || up.asked /= Nothing || Address.isEmpty up.address then
                    ( up, Cmd.none )

                else
                    ask ctx up

            ( bannered, bannerCmd ) =
                bannerFor ctx asked
        in
        ( { bannered | wrote = query }, Cmd.batch [ focus, cmd, bannerCmd, refind ctx bannered ], None )

    else if Address.isEmpty (Address.fromQuery query) && (Address.fromQuery query).agentSearch == Nothing && not (Address.isEmpty model.address) then
        -- No words in the address (the tab, the keys, a section's Search
        -- button): the last search is still here, in the kind asked for.
        let
            kept =
                model.address

            address =
                if query == "" || (Address.fromQuery query).kinds == kept.kinds then
                    kept

                else
                    { kept | kinds = (Address.fromQuery query).kinds, pick = Nothing, message = Nothing, agentSearch = Nothing }

            next =
                { up | address = address, wrote = Address.toQuery address }

            ( searched, cmd ) =
                if fresh next then
                    ( next, refind ctx next )

                else
                    ask ctx { next | banner = NoBanner }
        in
        ( searched, Cmd.batch [ focus, cmd ], Replace (Address.toQuery address) )

    else
        let
            address =
                Address.fromQuery query

            same =
                Address.sameSearch address model.address

            next =
                { up
                    | address = address
                    , wrote = query
                    , waiting = []
                    , browsing = False
                    , reading = up.reading && address.pick /= Nothing
                }

            ( searched, cmd ) =
                if Address.isEmpty address then
                    ( { next | answer = Nothing, asked = Nothing, pane = Nothing, trouble = Fine }, Cmd.none )

                else if same && fresh next then
                    load ctx next

                else
                    ask ctx next

            ( bannered, bannerCmd ) =
                bannerFor ctx searched
        in
        ( bannered, Cmd.batch [ focus, cmd, bannerCmd ], None )


{-| The address names another place: the Desk is put away as it is.
-}
leave : Model -> Model
leave model =
    { model | on = False, waiting = [], recent = remembered model }


remembered : Model -> List String
remembered model =
    let
        q =
            String.trim model.address.q
    in
    if q == "" then
        model.recent

    else
        List.take 6 (q :: List.filter (\r -> r /= q) model.recent)


bannerFor : Context -> Model -> ( Model, Cmd Msg )
bannerFor ctx model =
    case ( model.address.agentSearch, model.banner ) of
        ( Nothing, _ ) ->
            ( { model | banner = NoBanner }, Cmd.none )

        ( Just want, BannerAsked asked ) ->
            if want == asked then
                ( model, Cmd.none )

            else
                ( { model | banner = BannerAsked want }, Api.agentSearch ctx.config want (GotBanner want) )

        ( Just want, Banner got ) ->
            if want == got.id then
                ( model, Cmd.none )

            else
                ( { model | banner = BannerAsked want }, Api.agentSearch ctx.config want (GotBanner want) )

        ( Just want, NoBanner ) ->
            ( { model | banner = BannerAsked want }, Api.agentSearch ctx.config want (GotBanner want) )


{-| Ask the search as it is typed now. One that takes long is said
("Still searching"), with the rows before kept.
-}
ask : Context -> Model -> ( Model, Cmd Msg )
ask ctx model =
    let
        seq =
            model.seq + 1
    in
    ( { model | seq = seq, asked = Just { seq = seq, key = Address.searchKey model.address }, trouble = Fine, moreAsked = False }
    , Cmd.batch
        [ Api.search ctx.config model.address (Got seq)
        , Task.perform (\_ -> Late seq) (Process.sleep 1500)
        ]
    )


{-| The search changed (not by typing): asked at once, and the address
says it. An agent's search it was opened from is no longer this one.
-}
changed : Context -> Address -> Model -> ( Model, Cmd Msg, Out )
changed ctx address model =
    let
        next =
            { model | address = { address | agentSearch = Nothing }, banner = NoBanner }
    in
    if Address.isEmpty next.address then
        said ( next, Cmd.none )

    else
        said (ask ctx next)


{-| With the address brought up to what the Desk now is.
-}
said : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Out )
said ( model, cmd ) =
    let
        query =
            Address.toQuery model.address
    in
    if query == model.wrote then
        ( model, cmd, None )

    else
        ( { model | wrote = query }, cmd, Replace query )


{-| What is selected is `to`: the address says so, and the pane reads it
(`load`) unless it already shows it.
-}
selectTo : Context -> Select.Selection -> Model -> ( Model, Cmd Msg )
selectTo ctx to model =
    let
        address =
            model.address
    in
    load ctx { model | address = { address | pick = to.pick, message = to.message } }


{-| The pane for what is selected: read when it does not show it yet.
What it shows stays until the new arrives.
-}
load : Context -> Model -> ( Model, Cmd Msg )
load ctx model =
    let
        want =
            Maybe.map (\p -> ( p, model.address.message )) model.address.pick

        counted =
            { model | finds = model.finds + 1, paneFailed = False }

        shown =
            ( { counted | paneAsked = Nothing }, findCmd ctx counted )
    in
    case ( want, model.pane ) of
        ( Nothing, _ ) ->
            ( { model | pane = Nothing, paneAsked = Nothing }, Cmd.none )

        ( Just ( Thread thread, message ), pane ) ->
            let
                held =
                    case pane of
                        Just (ThreadPane page) ->
                            page.thread.id == thread && (message |> Maybe.map (\m -> List.any (\x -> x.id == m) page.messages) |> Maybe.withDefault True)

                        _ ->
                            False

                ( paned, paneCmd ) =
                    if held then
                        shown

                    else if model.paneAsked == want then
                        ( model, Cmd.none )

                    else
                        ( { counted | paneAsked = want }
                        , case message of
                            Just m ->
                                W.fetchThreadAround ctx.config thread m (GotThread ( Thread thread, message ))

                            Nothing ->
                                W.fetchThread ctx.config thread Nothing (GotThread ( Thread thread, message ))
                        )

                key =
                    Address.searchKey model.address
            in
            case ( model.matches |> Maybe.map (\m -> m.thread == thread && m.key == key), model.answer ) of
                ( Just True, _ ) ->
                    ( paned, paneCmd )

                ( _, Just { answer } ) ->
                    ( { paned | matches = Nothing }
                    , Cmd.batch
                        [ paneCmd
                        , Api.matches ctx.config
                            thread
                            { q = answer.read.q, from = answer.read.from |> Maybe.map .written, prefix = answer.matched /= "near" }
                            (GotMatches thread key)
                        ]
                    )

                _ ->
                    ( paned, paneCmd )

        ( Just ( Doc slug, _ ), pane ) ->
            case pane of
                Just (DocPane doc) ->
                    if doc.slug == slug then
                        shown

                    else
                        readDoc ctx slug want counted

                _ ->
                    readDoc ctx slug want counted


readDoc : Context -> String -> Maybe ( Pick, Maybe Int ) -> Model -> ( Model, Cmd Msg )
readDoc ctx slug want model =
    if model.paneAsked == want then
        ( model, Cmd.none )

    else
        ( { model | paneAsked = want }, Api.doc ctx.config slug (GotDoc ( Doc slug, Nothing )) )


{-| The words to mark in the pane: a thread's as the server found them
in it, else those the result's own parts mark.
-}
marks : Model -> List String
marks model =
    let
        fromHit =
            case selectedHit model of
                Just (ThreadHit t) ->
                    Api.words (t.found.title :: List.map .parts t.messages)

                Just (DocHit d) ->
                    Api.words (List.map .parts d.snippets ++ d.questions)

                Nothing ->
                    []

        typed =
            model.address.q |> String.toLower |> String.words |> List.filter (\w -> not (String.contains ":" w))
    in
    case ( model.address.pick, model.matches ) of
        ( Just (Thread id), Just held ) ->
            if held.thread == id && held.matches.words /= [] then
                held.matches.words

            else
                fromHit

        _ ->
            if fromHit == [] then
                typed

            else
                fromHit


rowId : Pick -> String
rowId pick =
    case pick of
        Thread thread ->
            "av-desk-r-t" ++ String.fromInt thread

        Doc slug ->
            "av-desk-r-d-" ++ slug


findCmd : Context -> Model -> Cmd Msg
findCmd ctx model =
    ctx.find
        { root = paneId
        , words = marks model
        , message = model.address.message
        , n = model.finds
        , row = Maybe.map rowId model.address.pick
        }


{-| The marks again, as the Desk comes back up: nothing is scrolled.
-}
refind : Context -> Model -> Cmd Msg
refind ctx model =
    if model.pane == Nothing then
        Cmd.none

    else
        findCmd ctx model


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx msg model =
    let
        address =
            model.address
    in
    case msg of
        Typed text ->
            let
                next =
                    { model
                        | address = { address | q = text, exact = False, agentSearch = Nothing }
                        , banner = NoBanner
                        , typed = model.typed + 1
                        , browsing = False
                    }
            in
            if String.trim text == "" then
                said ( { next | answer = Nothing, asked = Nothing, trouble = Fine, waiting = [], pane = Nothing, paneAsked = Nothing, address = { address | q = text, exact = False, agentSearch = Nothing, pick = Nothing, message = Nothing } }, Cmd.none )

            else if Address.sameSearch next.address model.address then
                ( next, Cmd.none, None )

            else
                ( next, Task.perform (\_ -> Settled next.typed) (Process.sleep 160), None )

        Settled n ->
            if n /= model.typed || fresh model || Address.isEmpty address then
                said ( model, Cmd.none )

            else
                said (ask ctx model)

        Late seq ->
            if Maybe.map .seq model.asked == Just seq then
                ( { model | trouble = Slow }, Cmd.none, None )

            else
                ( model, Cmd.none, None )

        Got seq result ->
            case ( model.asked, result ) of
                ( Just asked, Ok answer ) ->
                    if asked.seq /= seq then
                        ( model, Cmd.none, None )

                    else if asked.key /= Address.searchKey address then
                        -- The reader typed on while it came: these rows are
                        -- nearer than the ones shown, but not theirs yet.
                        ( { model | asked = Nothing, answer = Just { key = asked.key, answer = answer }, trouble = Fine }, Cmd.none, None )

                    else
                        let
                            rows =
                                Api.rows answer.hits

                            ( to, enter ) =
                                Select.run rows model.waiting (Select.keep rows (selection model))

                            ( selected, cmd ) =
                                selectTo ctx to { model | asked = Nothing, answer = Just { key = asked.key, answer = answer }, trouble = Fine, waiting = [] }
                        in
                        if enter then
                            opened ( selected, cmd )

                        else
                            said ( selected, cmd )

                ( Just asked, Err _ ) ->
                    if asked.seq /= seq then
                        ( model, Cmd.none, None )

                    else
                        ( { model | asked = Nothing, trouble = Unreachable, waiting = [] }, Cmd.none, None )

                ( Nothing, _ ) ->
                    ( model, Cmd.none, None )

        Again ->
            if Address.isEmpty address then
                ( model, Cmd.none, None )

            else
                said (ask ctx model)

        SetKinds kinds ->
            changed ctx { address | kinds = kinds } model

        SetState word ->
            changed ctx
                { address
                    | state =
                        case word of
                            "open" ->
                                Address.Open

                            "archived" ->
                                Archived

                            _ ->
                                Any
                }
                model

        SetFrom who ->
            changed ctx
                { address
                    | from =
                        if who == "" then
                            Nothing

                        else
                            Just who
                }
                model

        Exactly ->
            changed ctx { address | exact = True } model

        Suggest words ->
            -- The other reading, with the forms typed among the words kept.
            changed ctx { address | q = String.join " " (words :: List.filter isForm (String.words address.q)), exact = False } model

        More ->
            case ( model.answer, fresh model, model.moreAsked ) of
                ( Just { key, answer }, True, False ) ->
                    case answer.next of
                        Just offset ->
                            ( { model | moreAsked = True }, Api.more ctx.config address offset (GotMore key offset), None )

                        Nothing ->
                            ( model, Cmd.none, None )

                _ ->
                    ( model, Cmd.none, None )

        GotMore key offset result ->
            case ( model.answer, result ) of
                ( Just held, Ok got ) ->
                    if held.key == key && held.answer.next == Just offset then
                        let
                            answer =
                                held.answer

                            have =
                                List.map Api.pickOf answer.hits

                            added =
                                List.filter (\hit -> not (List.member (Api.pickOf hit) have)) got.hits
                        in
                        ( { model | moreAsked = False, answer = Just { held | answer = { answer | hits = answer.hits ++ added, next = got.next } } }, Cmd.none, None )

                    else
                        ( { model | moreAsked = False }, Cmd.none, None )

                _ ->
                    ( { model | moreAsked = False }, Cmd.none, None )

        Key press ->
            if not (fresh model) then
                if Address.isEmpty address then
                    ( model, Cmd.none, None )

                else
                    ( { model | waiting = Select.queue press model.waiting }, Cmd.none, None )

            else
                let
                    rows =
                        Api.rows (hits model)

                    browsing =
                        { model | browsing = True }
                in
                case press of
                    Up ->
                        moved ctx (Select.move -1 rows (selection model)) browsing

                    Down ->
                        moved ctx (Select.move 1 rows (selection model)) browsing

                    Left ->
                        stepped ctx -1 browsing

                    Right ->
                        stepped ctx 1 browsing

                    Enter ->
                        opened ( model, Cmd.none )

        StepMatch by ->
            if fresh model then
                stepped ctx by model

            else
                ( model, Cmd.none, None )

        Escape ->
            ( model, Cmd.none, Leave )

        Picked pick message ->
            if not (fresh model) then
                ( model, Cmd.none, None )

            else
                let
                    to =
                        case ( pick, message ) of
                            ( Thread _, Nothing ) ->
                                -- The row itself: its best message, or the one
                                -- already selected in it.
                                if address.pick == Just pick then
                                    selection model

                                else
                                    Select.keep (Api.rows (hits model)) { pick = Just pick, message = Nothing }

                            _ ->
                                { pick = Just pick, message = message }
                in
                moved ctx to { model | reading = True, browsing = True, recent = remembered model }

        Unread ->
            ( { model | reading = False }, ctx.focus box, None )

        Open ->
            opened ( model, Cmd.none )

        Clear ->
            said
                ( { model
                    | address = Address.empty
                    , answer = Nothing
                    , asked = Nothing
                    , trouble = Fine
                    , waiting = []
                    , pane = Nothing
                    , paneAsked = Nothing
                    , matches = Nothing
                    , banner = NoBanner
                    , reading = False
                    , browsing = False
                  }
                , ctx.focus box
                )

        Recent words ->
            let
                ( next, cmd, out ) =
                    changed ctx { address | q = words, pick = Nothing, message = Nothing, exact = False } model
            in
            ( next, Cmd.batch [ cmd, ctx.focus box ], out )

        Start ->
            ( { model | recent = remembered model }, Cmd.none, StartThread (String.trim address.q) )

        Boxed ->
            ( { model | browsing = False }, Cmd.none, None )

        GotThread want result ->
            if model.paneAsked /= Just want then
                ( model, Cmd.none, None )

            else
                case result of
                    Ok page ->
                        let
                            next =
                                { model | pane = Just (ThreadPane page), paneAsked = Nothing }
                        in
                        ( next, findCmd ctx next, None )

                    Err _ ->
                        ( { model | paneAsked = Nothing, paneFailed = True }, Cmd.none, None )

        GotDoc want result ->
            if model.paneAsked /= Just want then
                ( model, Cmd.none, None )

            else
                case result of
                    Ok doc ->
                        let
                            next =
                                { model | pane = Just (DocPane doc), paneAsked = Nothing }
                        in
                        ( next, findCmd ctx next, None )

                    Err _ ->
                        ( { model | paneAsked = Nothing, paneFailed = True }, Cmd.none, None )

        GotMatches thread key result ->
            case result of
                Ok got ->
                    if address.pick == Just (Thread thread) && key == Address.searchKey address then
                        let
                            next =
                                { model | matches = Just { thread = thread, key = key, matches = got } }
                        in
                        -- The marks as the server has them; nothing moves.
                        ( next, refind ctx next, None )

                    else
                        ( model, Cmd.none, None )

                Err _ ->
                    ( model, Cmd.none, None )

        GotBanner want result ->
            if model.banner /= BannerAsked want then
                ( model, Cmd.none, None )

            else
                case result of
                    Ok search ->
                        ( { model | banner = Banner search }, Cmd.none, None )

                    -- An id that names nothing: the plain search.
                    Err _ ->
                        ( { model | banner = NoBanner }, Cmd.none, None )


moved : Context -> Select.Selection -> Model -> ( Model, Cmd Msg, Out )
moved ctx to model =
    if to == selection model then
        ( model, Cmd.none, None )

    else
        said (selectTo ctx to model)


{-| Left or right: the thread's match before or after, once its matches
are known.
-}
stepped : Context -> Int -> Model -> ( Model, Cmd Msg, Out )
stepped ctx by model =
    case ( model.address.pick, model.matches ) of
        ( Just (Thread id), Just held ) ->
            if held.thread == id then
                moved ctx { pick = model.address.pick, message = Select.step by held.matches.ids model.address.message } model

            else
                ( model, Cmd.none, None )

        _ ->
            ( model, Cmd.none, None )


{-| Enter: what is selected, for real.
-}
opened : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Out )
opened ( model, cmd ) =
    let
        ( told, cmds, _ ) =
            said ( { model | recent = remembered model }, cmd )
    in
    case model.address.pick of
        Just (Thread id) ->
            ( told, cmds, OpenThread id model.address.message )

        Just (Doc slug) ->
            ( told, cmds, OpenDoc slug )

        Nothing ->
            said ( model, cmd )



-- VIEW


{-| What the page gives the view: the time, who is here, the threads it
knows (to jump back in), and how it draws a thread's messages and an
author's head (the page's own, so a message here is a message there).
-}
type alias View msg =
    { config : Config
    , zone : Time.Zone
    , now : Int
    , people : List W.Someone
    , threads : List W.Thread
    , toMsg : Msg -> msg
    , thread : W.ThreadPage -> Maybe Int -> List ( String, Html msg )
    , head : W.Author -> Html msg
    , authorName : W.Author -> String
    , backTo : Maybe Int -> String
    }


view : View msg -> Model -> Html msg
view v model =
    if not model.on then
        Html.text ""

    else
        Html.div
            [ class "av-desk"
            , id "av-desk"
            , classList [ ( "is-reading", model.reading && model.address.pick /= Nothing ) ]
            , E.preventDefaultOn "keydown" (D.map (\m -> ( v.toMsg m, True )) (keys model))
            ]
            [ Html.div [ class "av-desk-col" ]
                [ Html.map v.toMsg (topView v model)
                , bannerView v model
                , Html.map v.toMsg (noticeView model)
                , listView v model
                ]
            , paneView v model
            ]


{-| The Desk's keys (`Select.key`), and Escape.
-}
keys : Model -> D.Decoder Msg
keys model =
    D.map5
        (\name on atEnd composing held ->
            if composing || held then
                Nothing

            else if name == "Escape" then
                Just Escape

            else
                Select.key { browsing = model.browsing, on = on, atEnd = atEnd } name |> Maybe.map Key
        )
        (D.field "key" D.string)
        (D.oneOf [ D.at [ "target", "tagName" ] D.string, D.succeed "" ])
        -- The caret after the last letter, nothing selected.
        (D.oneOf
            [ D.map3 (\from to value -> from == to && to == String.length value)
                (D.at [ "target", "selectionStart" ] D.int)
                (D.at [ "target", "selectionEnd" ] D.int)
                (D.at [ "target", "value" ] D.string)
            , D.succeed False
            ]
        )
        (D.oneOf [ D.field "isComposing" D.bool, D.succeed False ])
        (D.map4 (\a b c d -> a || b || c || d)
            (D.field "metaKey" D.bool)
            (D.field "ctrlKey" D.bool)
            (D.field "altKey" D.bool)
            (D.field "shiftKey" D.bool)
        )
        |> D.andThen
            (\found ->
                case found of
                    Just msg ->
                        D.succeed msg

                    Nothing ->
                        D.fail "not the Desk's"
            )


topView : View msg -> Model -> Html Msg
topView v model =
    let
        a =
            model.address

        -- How many of each kind the search shown found (the last answer's,
        -- while the next is on its way).
        count kinds =
            case ( model.answer, kinds ) of
                ( Nothing, _ ) ->
                    Html.text ""

                ( Just { answer }, All ) ->
                    Html.span [ class "av-desk-chip-n" ] [ Html.text (String.fromInt (answer.docs + answer.threads)) ]

                ( Just { answer }, Threads ) ->
                    Html.span [ class "av-desk-chip-n" ] [ Html.text (String.fromInt answer.threads) ]

                ( Just { answer }, Docs ) ->
                    Html.span [ class "av-desk-chip-n" ] [ Html.text (String.fromInt answer.docs) ]

        chip kinds label =
            Html.button
                [ A.type_ "button"
                , class "av-desk-chip"
                , id ("av-desk-in-" ++ Address.kindsWord kinds)
                , classList [ ( "is-on", a.kinds == kinds ) ]
                , A.attribute "aria-pressed"
                    (if a.kinds == kinds then
                        "true"

                     else
                        "false"
                    )
                , E.onClick (SetKinds kinds)
                ]
                [ Html.text label, count kinds ]

        option value label now =
            Html.option [ A.value value, A.selected (value == now) ] [ Html.text label ]

        whose =
            Maybe.withDefault "" a.from

        names =
            List.map .name v.people

        unknown =
            if whose == "" || List.member whose ([ "agent", "deployer" ] ++ names) then
                []

            else
                [ option whose whose whose ]
    in
    Html.div [ class "av-desk-top" ]
        [ Html.div [ class "av-kn-search av-desk-box", A.attribute "role" "search" ]
            [ Html.label [ class "av-sr-only", A.for box ] [ Html.text "Search docs, threads and messages" ]
            , Icon.icon "magnifying-glass" Icon.S20
            , Html.input
                [ id box
                , class "av-kn-input"
                , A.type_ "text"
                , A.attribute "inputmode" "search"
                , A.attribute "enterkeyhint" "search"
                , A.placeholder "Search docs, threads and messages"
                , A.value a.q
                , A.autocomplete False
                , A.spellcheck False
                , A.attribute "autocapitalize" "off"
                , A.attribute "role" "combobox"
                , A.attribute "aria-expanded" "true"
                , A.attribute "aria-controls" "av-desk-list"
                , A.attribute "aria-autocomplete" "list"
                , A.attribute "aria-activedescendant" (a.pick |> Maybe.map rowId |> Maybe.withDefault "")
                , E.onInput Typed
                , E.onMouseDown Boxed
                ]
                []
            , if a.q == "" then
                Html.text ""

              else
                Html.button [ A.type_ "button", class "av-desk-x", id "av-desk-clear", A.attribute "aria-label" "Clear the search", E.onClick Clear ]
                    [ Icon.icon "x-mark" Icon.S16 ]
            ]
        , Html.div [ class "av-desk-filters" ]
            [ chip All "All"
            , chip Threads "Threads"
            , chip Docs "Docs"
            , if a.kinds == Docs then
                Html.text ""

              else
                Html.select
                    [ class "av-desk-menu", id "av-desk-state", A.attribute "aria-label" "Which threads", E.onInput SetState ]
                    [ option "all" "Open and archived" (Address.stateWord a.state)
                    , option "open" "Open" (Address.stateWord a.state)
                    , option "archived" "Archived" (Address.stateWord a.state)
                    ]
            , if a.kinds == Docs then
                Html.text ""

              else
                Html.select
                    [ class "av-desk-menu", id "av-desk-from", A.attribute "aria-label" "Whose messages", E.onInput SetFrom ]
                    ([ option "" "Anyone" whose ]
                        ++ List.map (\n -> option n n whose) names
                        ++ [ option "deployer" "The deployer" whose, option "agent" "Any agent" whose ]
                        ++ unknown
                    )
            ]
        ]


bannerView : View msg -> Model -> Html msg
bannerView v model =
    case model.banner of
        Banner s ->
            let
                title =
                    v.threads |> List.filter (\t -> t.id == s.threadId) |> List.head |> Maybe.map .title

                when =
                    if WTime.date v.zone s.atMs == WTime.date v.zone v.now then
                        WTime.clock v.zone s.atMs

                    else
                        WTime.clock v.zone s.atMs ++ " on " ++ WTime.date v.zone s.atMs

                now =
                    case ( fresh model, model.answer ) of
                        ( True, Just { answer } ) ->
                            " You see " ++ String.fromInt answer.count ++ " as of now."

                        _ ->
                            ""
            in
            Html.div [ class "av-desk-banner", id "av-desk-banner" ]
                [ Html.span [ class "av-av is-agent", A.attribute "aria-hidden" "true" ] [ Icon.icon "sparkles" Icon.S16 ]
                , Html.div [ class "av-desk-banner-words" ]
                    [ Html.p []
                        [ Html.b [] [ Html.text s.by ]
                        , Html.text (" searched this at " ++ when)
                        , case title of
                            Just t ->
                                Html.span [] [ Html.text ", in ", Html.b [] [ Html.text t ] ]

                            Nothing ->
                                Html.text ""
                        , Html.text
                            (". It found "
                                ++ (if s.found == 0 then
                                        "nothing"

                                    else
                                        String.fromInt s.found
                                   )
                                ++ "."
                                ++ now
                            )
                        ]
                    , Html.a [ class "av-desk-link", id "av-desk-banner-back", A.href (v.backTo (Just s.threadId)) ]
                        [ Icon.icon "chevron-left" Icon.S12, Html.text "Back to the thread" ]
                    ]
                ]

        _ ->
            Html.text ""


{-| What the reader should know of the rows: read another way, some of
the words only, slow, or not reached.
-}
noticeView : Model -> Html Msg
noticeView model =
    let
        read =
            model.answer |> Maybe.map (.answer >> .read)

        typed =
            String.trim model.address.q

        -- The words as the reader wrote them, without whose messages
        -- (`from:mara`): after `near` the answer's own `q` is what they
        -- were read as, which is not what was typed.
        written =
            typed |> String.words |> List.filter (\w -> not (String.startsWith "from:" (String.toLower w))) |> String.join " "

        notes =
            (case model.trouble of
                Slow ->
                    [ Html.p [ class "av-desk-note", id "av-desk-slow", A.attribute "role" "status" ] [ Html.text "Still searching. These are the results from before." ] ]

                Unreachable ->
                    [ Html.p [ class "av-desk-note is-error", id "av-desk-failed", A.attribute "role" "alert" ]
                        [ Html.text "The search could not be reached. These are the last results. "
                        , Html.button [ A.type_ "button", class "av-desk-link", id "av-desk-again", E.onClick Again ] [ Html.text "Try again" ]
                        ]
                    ]

                Fine ->
                    []
            )
                ++ (case ( fresh model, model.answer ) of
                        ( True, Just { answer } ) ->
                            (case ( answer.matched, answer.read.near ) of
                                ( "near", Just near ) ->
                                    [ Html.p [ class "av-desk-note", id "av-desk-near" ]
                                        [ Html.text "Showing results for "
                                        , Html.b [] [ Html.text near ]
                                        , Html.text ". "
                                        , Html.button [ A.type_ "button", class "av-desk-link", id "av-desk-exact", E.onClick Exactly ]
                                            [ Html.text ("Search for " ++ written ++ " instead") ]
                                        ]
                                    ]

                                ( "any", _ ) ->
                                    if answer.hits == [] then
                                        []

                                    else
                                        [ Html.p [ class "av-desk-note", id "av-desk-any" ]
                                            [ Html.text
                                                (if List.length (String.words answer.read.q) == 2 then
                                                    "Nothing has both words. These have one of them."

                                                 else
                                                    "Nothing has every word. These have some of them."
                                                )
                                            ]
                                        ]

                                _ ->
                                    []
                            )
                                ++ (case answer.read.maybe of
                                        Just words ->
                                            [ Html.p [ class "av-desk-note", id "av-desk-maybe" ]
                                                [ Html.text "Did you mean "
                                                , Html.button [ A.type_ "button", class "av-desk-link", id "av-desk-suggest", E.onClick (Suggest words) ] [ Html.text words ]
                                                , Html.text "?"
                                                ]
                                            ]

                                        Nothing ->
                                            []
                                   )
                                ++ (case answer.read.from of
                                        Just from ->
                                            if from.known then
                                                []

                                            else
                                                [ Html.p [ class "av-desk-note", id "av-desk-nobody" ] [ Html.text ("Nobody here is called “" ++ from.written ++ "”.") ] ]

                                        Nothing ->
                                            []
                                   )
                                ++ (if model.address.exact && typed /= "" then
                                        [ Html.p [ class "av-desk-note", id "av-desk-exactly" ] [ Html.text "The words exactly as typed." ] ]

                                    else
                                        []
                                   )

                        _ ->
                            []
                   )
    in
    if read == Nothing && notes == [] then
        Html.text ""

    else
        Html.div [ class "av-desk-notes" ] notes


listView : View msg -> Model -> Html msg
listView v model =
    let
        typed =
            String.trim model.address.q
    in
    case model.answer of
        Nothing ->
            if typed == "" then
                Html.div [ class "av-desk-list", id "av-desk-list" ] [ startView v model ]

            else
                -- The first search of all: there are no rows to keep.
                Html.div [ class "av-desk-list", id "av-desk-list", A.attribute "aria-busy" "true" ]
                    (if model.trouble == Unreachable then
                        []

                     else
                        [ Html.div [ class "av-desk-skel" ] [], Html.div [ class "av-desk-skel is-short" ] [], Html.div [ class "av-desk-skel" ] [], Html.div [ class "av-desk-skel is-short" ] [] ]
                    )

        Just { answer } ->
            if answer.hits == [] && fresh model then
                Html.div [ class "av-desk-list", id "av-desk-list" ] [ Html.map v.toMsg (noneView v model answer) ]

            else
                Html.div
                    [ class "av-desk-list"
                    , id "av-desk-list"
                    , classList [ ( "is-old", model.trouble /= Fine ) ]
                    , A.attribute "aria-busy"
                        (if fresh model then
                            "false"

                         else
                            "true"
                        )
                    ]
                    [ Html.p [ class "av-desk-count", id "av-desk-count", A.attribute "role" "status" ] [ Html.text (countWords answer) ]
                    , Keyed.node "div"
                        [ class "av-desk-rows", A.attribute "role" "listbox", A.attribute "aria-label" "Results" ]
                        (List.map (\hit -> ( rowId (Api.pickOf hit), hitView v model hit )) answer.hits)
                    , case answer.next of
                        Just _ ->
                            Html.button
                                [ A.type_ "button"
                                , class "av-desk-act av-desk-more-results"
                                , id "av-desk-more"
                                , A.disabled (model.moreAsked || not (fresh model))
                                , E.onClick (v.toMsg More)
                                ]
                                [ Html.text
                                    (if model.moreAsked then
                                        "Reading more"

                                     else
                                        "More results (" ++ String.fromInt (answer.count - List.length answer.hits) ++ ")"
                                    )
                                ]

                        Nothing ->
                            Html.text ""
                    ]


countWords : Api.Answer -> String
countWords answer =
    let
        shown =
            List.length answer.hits

        messages =
            answer.hits
                |> List.map
                    (\hit ->
                        case hit of
                            ThreadHit t ->
                                t.messageCount

                            DocHit _ ->
                                0
                    )
                |> List.sum

        plural n one many =
            String.fromInt n
                ++ " "
                ++ (if n == 1 then
                        one

                    else
                        many
                   )
    in
    (if answer.count > shown then
        "The best " ++ String.fromInt shown ++ " of " ++ plural answer.count "result" "results"

     else
        plural answer.count "result" "results"
    )
        ++ (if messages > 0 then
                ", " ++ plural messages "message" "messages" ++ " among them"

            else
                ""
           )
        ++ ". The words in order first, then titles, then the most matches, then the newest."


hitView : View msg -> Model -> Hit -> Html msg
hitView v model hit =
    let
        pick =
            Api.pickOf hit

        selected =
            model.address.pick == Just pick

        attrs kind =
            [ class ("av-desk-hit " ++ kind)
            , id (rowId pick)
            , classList [ ( "is-sel", selected ) ]
            , A.attribute "role" "option"
            , A.attribute "aria-selected"
                (if selected then
                    "true"

                 else
                    "false"
                )
            , E.onClick (v.toMsg (Picked pick Nothing))
            ]
    in
    case hit of
        ThreadHit t ->
            let
                thread =
                    t.found.thread

                more =
                    t.messageCount - List.length t.messages
            in
            Html.div (attrs "is-thread")
                [ Html.span [ class "av-desk-kind" ] [ Icon.icon "chat-bubble-left-right" Icon.S16 ]
                , Html.div [ class "av-desk-hit-main" ]
                    ([ Html.div [ class "av-desk-hit-top" ]
                        [ Html.span [ class "av-desk-hit-title" ] (Found.parts t.found.title)
                        , Html.span [ class "av-desk-hit-meta" ]
                            [ Html.text
                                (if thread.archived then
                                    "Archived · " ++ WTime.ago v.now thread.lastMessageMs

                                 else
                                    WTime.ago v.now thread.lastMessageMs
                                )
                            ]
                        ]
                     ]
                        ++ List.map (\q -> Html.span [ class "av-desk-hit-q" ] (Found.parts q)) (List.take 1 t.found.questions)
                        ++ (case ( t.found.summary, List.member "summary" t.found.matchedIn ) of
                                ( Just parts, True ) ->
                                    [ Html.span [ class "av-desk-hit-snip" ] (Found.parts parts) ]

                                _ ->
                                    []
                           )
                        ++ (if t.messages == [] then
                                []

                            else
                                [ Html.div [ class "av-desk-msgs" ]
                                    (List.map
                                        (\m ->
                                            Html.div
                                                [ class "av-desk-msg"
                                                , id ("av-desk-m-" ++ String.fromInt m.id)
                                                , classList [ ( "is-sel", selected && model.address.message == Just m.id ) ]
                                                , E.stopPropagationOn "click" (D.succeed ( v.toMsg (Picked pick (Just m.id)), True ))
                                                ]
                                                [ v.head m.author
                                                , Html.span [ class "av-desk-msg-body" ]
                                                    ([ Html.span [ class "av-desk-msg-who" ] [ Html.text (v.authorName m.author) ]
                                                     , Html.span [ class "av-desk-msg-when" ] [ Html.text (WTime.ago v.now m.at) ]
                                                     , if m.aside then
                                                        Html.span [ class "av-desk-aside" ] [ Html.text "Aside" ]

                                                       else
                                                        Html.text ""
                                                     ]
                                                        ++ Found.parts m.parts
                                                    )
                                                ]
                                        )
                                        t.messages
                                        ++ (if more > 0 then
                                                [ Html.span [ class "av-desk-more" ]
                                                    [ Html.text
                                                        ("+"
                                                            ++ String.fromInt more
                                                            ++ (if t.some then
                                                                    " more with some of the words"

                                                                else
                                                                    " more in this thread"
                                                               )
                                                        )
                                                    ]
                                                ]

                                            else
                                                []
                                           )
                                    )
                                ]
                           )
                    )
                ]

        DocHit d ->
            Html.div (attrs "is-doc")
                [ Html.span [ class "av-desk-kind" ] [ Icon.icon "document-text" Icon.S16 ]
                , Html.div [ class "av-desk-hit-main" ]
                    ([ Html.div [ class "av-desk-hit-top" ]
                        [ Html.span [ class "av-desk-hit-title" ] (Found.parts (Api.marked (Api.words (d.questions ++ List.map .parts d.snippets)) d.title))
                        , Html.span [ class "av-desk-hit-meta" ] [ Html.span [ class "av-desk-kindword" ] [ Html.text "Doc" ] ]
                        ]
                     ]
                        ++ List.map (\q -> Html.span [ class "av-desk-hit-q" ] (Found.parts q)) (List.take 1 d.questions)
                        ++ List.map
                            (\s ->
                                Html.span [ class "av-desk-hit-snip" ]
                                    (case s.heading of
                                        Just heading ->
                                            Html.span [ class "av-doc-row-head" ] [ Html.text heading ] :: Found.parts s.parts

                                        Nothing ->
                                            Found.parts s.parts
                                    )
                            )
                            (List.take 2 d.snippets)
                    )
                ]


{-| No words yet: the searches of this visit, and the threads to jump
back into.
-}
startView : View msg -> Model -> Html msg
startView v model =
    Html.div [ class "av-desk-start" ]
        ((if model.recent == [] then
            []

          else
            Html.p [ class "av-desk-label" ] [ Html.text "Recent searches" ]
                :: List.indexedMap
                    (\i words ->
                        Html.button [ A.type_ "button", class "av-desk-row", id ("av-desk-recent-" ++ String.fromInt i), E.onClick (v.toMsg (Recent words)) ]
                            [ Icon.icon "magnifying-glass" Icon.S16, Html.span [ class "av-desk-row-name is-plain" ] [ Html.text words ] ]
                    )
                    model.recent
         )
            ++ (if v.threads == [] then
                    []

                else
                    Html.p [ class "av-desk-label" ] [ Html.text "Jump back in" ]
                        :: List.map
                            (\t ->
                                Html.a [ class "av-desk-row", A.href (Route.toPath v.config.pageBase (Route.Thread t.id)) ]
                                    [ Icon.icon "chat-bubble-left-right" Icon.S16
                                    , Html.span [ class "av-desk-row-name" ] [ Html.text t.title ]
                                    , Html.span [ class "av-desk-row-meta" ] [ Html.text (WTime.ago v.now t.lastMessageMs) ]
                                    ]
                            )
                            (List.take 5 v.threads)
               )
        )


noneView : View msg -> Model -> Api.Answer -> Html Msg
noneView v model answer =
    let
        words =
            String.trim answer.read.q

        said_ =
            if words == "" || model.address.exact then
                String.trim model.address.q

            else
                words
    in
    Html.div [ class "av-desk-none", id "av-desk-none" ]
        [ Html.h3 [] [ Html.text ("Nothing has “" ++ said_ ++ "”") ]
        , Html.p []
            [ Html.text
                (if model.address.kinds /= All || model.address.state /= Any || model.address.from /= Nothing then
                    "Not with these filters, in what you may read."

                 else
                    "Not in a doc, a thread or a message you may read."
                )
            ]
        , if model.address.kinds /= All then
            Html.button [ A.type_ "button", class "av-desk-act", id "av-desk-none-all", E.onClick (SetKinds All) ]
                [ Icon.icon "magnifying-glass" Icon.S16, Html.text "Search everything" ]

          else
            Html.text ""
        , Html.button [ A.type_ "button", class "av-desk-act", id "av-desk-none-thread", E.onClick Start ]
            [ Icon.icon "chat-bubble-left-right" Icon.S16, Html.text ("Start a thread about “" ++ said_ ++ "”") ]
        , Html.a [ class "av-desk-act", id "av-desk-none-doc", A.href (Route.toPath v.config.pageBase (Route.Docs Route.DocNew)) ]
            [ Icon.icon "document-text" Icon.S16, Html.text "Write a doc" ]
        ]


paneView : View msg -> Model -> Html msg
paneView v model =
    let
        loading =
            model.paneAsked /= Nothing

        back =
            Html.button [ A.type_ "button", class "av-icon-btn av-desk-unread", id "av-desk-unread", A.attribute "aria-label" "Back to the results", E.onClick (v.toMsg Unread) ]
                [ Icon.icon "chevron-left" Icon.S20 ]

        open label =
            Html.button [ A.type_ "button", class "av-desk-open", id "av-desk-open", E.onClick (v.toMsg Open) ]
                [ Html.text "Open", Html.span [ class "av-desk-open-what" ] [ Html.text label ], Html.kbd [ class "av-desk-kbd" ] [ Html.text "Enter" ] ]

        foot =
            Html.div [ class "av-desk-foot", A.attribute "aria-hidden" "true" ]
                [ Html.span [] [ Html.kbd [ class "av-desk-kbd" ] [ Html.text "↑" ], Html.kbd [ class "av-desk-kbd" ] [ Html.text "↓" ], Html.text "results" ]
                , Html.span [] [ Html.kbd [ class "av-desk-kbd" ] [ Html.text "←" ], Html.kbd [ class "av-desk-kbd" ] [ Html.text "→" ], Html.text "matches in this thread" ]
                , Html.span [] [ Html.kbd [ class "av-desk-kbd" ] [ Html.text "Enter" ], Html.text "open it" ]
                , Html.span [] [ Html.kbd [ class "av-desk-kbd" ] [ Html.text "Esc" ], Html.text "back to where you were" ]
                ]
    in
    -- What the pane shows stays (dimmed) while what is selected now is
    -- read: it never blinks to nothing between two results.
    case ( model.pane, model.address.pick /= Nothing ) of
        ( Just (ThreadPane page), True ) ->
            let
                place =
                    case model.matches of
                        Just held ->
                            if held.thread == page.thread.id then
                                Select.place held.matches.ids model.address.message

                            else
                                Nothing

                        Nothing ->
                            Nothing

                step by label icon =
                    Html.button
                        [ A.type_ "button"
                        , class "av-desk-step"
                        , id
                            (if by < 0 then
                                "av-desk-prev"

                             else
                                "av-desk-next"
                            )
                        , A.attribute "aria-label" label
                        , E.onClick (v.toMsg (StepMatch by))
                        ]
                        [ Icon.icon icon Icon.S16 ]
            in
            Html.section [ class "av-desk-pane", classList [ ( "is-loading", loading ) ], A.attribute "aria-label" "The thread around the match" ]
                [ Html.div [ class "av-head av-desk-head" ]
                    [ back
                    , Html.span [ class "av-desk-kind is-thread" ] [ Icon.icon "chat-bubble-left-right" Icon.S16 ]
                    , Html.div [ class "av-desk-head-words" ]
                        [ Html.h2 [ class "av-desk-head-title", id "av-desk-title" ] [ Html.text page.thread.title ]
                        , Html.span [ class "av-desk-head-tag" ]
                            [ Html.text
                                ("Thread · "
                                    ++ (if page.thread.archived then
                                            "Archived"

                                        else
                                            "Open"
                                       )
                                    ++ (case page.record of
                                            Just record ->
                                                if record.messages > 0 then
                                                    " · " ++ String.fromInt record.messages ++ " messages"

                                                else
                                                    ""

                                            Nothing ->
                                                ""
                                       )
                                )
                            ]
                        ]
                    , case place of
                        Just ( i, n ) ->
                            Html.span [ class "av-desk-place", id "av-desk-place" ]
                                [ step -1 "The match before" "chevron-left"
                                , Html.span [ class "av-desk-place-n" ] [ Html.text (String.fromInt i ++ " of " ++ String.fromInt n) ]
                                , step 1 "The match after" "chevron-right"
                                ]

                        Nothing ->
                            Html.text ""
                    , open " thread"
                    ]
                , Html.div [ class "av-desk-read", id paneId, A.tabindex -1 ]
                    [ Keyed.node "div" [ class "av-rows", A.attribute "inert" "" ] (v.thread page model.address.message) ]
                , foot
                ]

        ( Just (DocPane doc), True ) ->
            Html.section [ class "av-desk-pane", classList [ ( "is-loading", loading ) ], A.attribute "aria-label" "The doc at the match" ]
                [ Html.div [ class "av-head av-desk-head" ]
                    [ back
                    , Html.span [ class "av-desk-kind is-doc" ] [ Icon.icon "document-text" Icon.S16 ]
                    , Html.div [ class "av-desk-head-words" ]
                        [ Html.h2 [ class "av-desk-head-title", id "av-desk-title" ] [ Html.text doc.title ]
                        , Html.span [ class "av-desk-head-tag" ] [ Html.text "Doc" ]
                        ]
                    , open " doc"
                    ]
                , Html.div [ class "av-desk-read is-doc", id paneId, A.tabindex -1 ]
                    [ Html.div [ class "av-md av-desk-doc", A.attribute "inert" "" ] (Markdown.view doc.body) ]
                , foot
                ]

        _ ->
            Html.section [ class "av-desk-pane is-blank", A.attribute "aria-label" "How to search" ]
                [ if model.paneFailed then
                    Html.div [ class "av-desk-tips", id "av-desk-pane-failed" ]
                        [ Html.h2 [] [ Html.text "This could not be read" ]
                        , Html.p [] [ Html.text "Pick it again, or open it." ]
                        ]

                  else if loading then
                    Html.div [ class "av-desk-tips" ] [ Html.div [ class "av-desk-skel" ] [], Html.div [ class "av-desk-skel is-short" ] [] ]

                  else
                    tipsView v model
                , foot
                ]


{-| Nothing selected: how to search, said once.
-}
tipsView : View msg -> Model -> Html msg
tipsView v model =
    let
        row code words =
            [ Html.dt [] [ Html.code [] [ Html.text code ] ], Html.dd [] [ Html.text words ] ]
    in
    Html.div [ class "av-desk-tips", id "av-desk-tips" ]
        [ Html.h2 []
            [ Html.text
                (if model.answer /= Nothing && String.trim model.address.q /= "" then
                    "Try it another way"

                 else
                    "Search everything"
                )
            ]
        , Html.p [] [ Html.text "One search of the docs, the threads and every message in them. A few words are enough." ]
        , Html.dl []
            (row "\"crop box\"" "the words together, in that order"
                ++ row "-draft" "without this word"
                ++ row "from:name" "what one person wrote (from:agent, from:deployer)"
                ++ row "in:docs" "docs alone (in:threads)"
                ++ row "is:archived" "archived threads alone (is:open)"
                ++ row "v20" "what a release shipped"
            )
        ]


{-| A form typed among the words (`from:mara`, `in:docs`, `is:open`).
-}
isForm : String -> Bool
isForm word =
    let
        low =
            String.toLower word
    in
    List.any (\form -> String.startsWith form low) [ "from:", "in:", "is:" ]
