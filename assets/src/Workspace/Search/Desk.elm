module Workspace.Search.Desk exposing (Context, Find, Model, Msg(..), Out(..), Pane(..), View, arrive, bannerThread, forget, fresh, init, leave, marks, recents, recentsKey, refinds, selectedHit, update, view)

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
import Json.Encode as Encode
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
import Workspace.Search.Ask as Ask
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

    -- The pane's own moves (`workspaceDesk`): "pageup", "pagedown",
    -- "halfup", "halfdown" scroll it; "hold" keeps what is on screen
    -- where it is while older messages go in above.
    , pane : String -> Cmd Msg

    -- The recent searches, kept on the device.
    , keep : { key : String, value : String } -> Cmd Msg
    }


type Pane
    = ThreadPane W.ThreadPage
    | DocPane { slug : String, title : String, body : String }
    | SkillPane Api.Skill


type Trouble
    = Fine
    | Slow
    | Unreachable
      -- too many searches in a minute
    | Limited
      -- refused, in the server's words
    | Refused String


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

    -- The last key stepped through a thread's matches (left or right).
    , stepping : Bool

    -- The search (its key) the selection was last settled on, how many
    -- more pages to look through for a result the address names, and
    -- whether the words typed were cut at 200 characters.
    , settled : String
    , seeking : Int
    , cut : Bool

    -- the pane: what it shows, and what it waits for
    , pane : Maybe Pane
    , paneAsked : Maybe ( Pick, Maybe Int )
    , paneFailed : Bool
    , matches : Maybe { thread : Int, key : String, matches : Api.Matches }
    , finds : Int
    , brought : Maybe ( Pick, Maybe Int )

    -- The search (its key) the pane was brought to its match for: other
    -- words under the same doc or skill bring it to their match.
    , broughtKey : String

    -- A skill a sync removed while its row was shown: said, its row gone.
    , gone : Maybe String
    , banner : Banner
    , recent : List String

    -- The recent search the arrows are on, with the box empty (Down from
    -- the box, Enter searches it).
    , recentAt : Maybe Int

    -- The reader's own last search, set aside while the Desk shows an
    -- agent's (opened from its line): it is the last search again once
    -- the Desk is left.
    , before : Maybe Address

    -- The second step (under 1024px: the pane is up, `address.reading`)
    -- was entered in this visit, with a history entry of its own.
    , pushed : Bool

    -- The results after the ones shown are asked for.
    , moreAsked : Bool

    -- The page of the pane's thread asked for: before its first message
    -- (`True`) or after its last, and that message.
    , paneMore : Maybe ( Bool, Int )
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
      -- a row tapped: `True` when the screen is narrow (two steps)
    | Tapped Pick (Maybe Int) Bool
    | PaneAt { top : Float, height : Float, view : Float }
    | PaneKey String
    | GotPage Bool Int Int (Result Http.Error W.ThreadPage)
    | Forget String
    | ForgetAll
      -- A key that is not the Desk's: left and right are the caret's again.
    | Unstep
    | Untag String
    | DropFrom
    | StepMatch Int
    | Open
    | Unread
    | Clear
    | Recent String
    | Start
    | Boxed
    | GotThread ( Pick, Maybe Int ) (Result Http.Error W.ThreadPage)
    | GotDoc ( Pick, Maybe Int ) (Result Http.Error { slug : String, title : String, body : String })
    | GotSkill ( Pick, Maybe Int ) (Result Http.Error Api.Skill)
    | GotMatches Int String (Result Http.Error Api.Matches)
    | GotBanner Int (Result Http.Error Api.AgentSearch)


{-| What the page does: put the Desk's query in the address (replacing
the entry), leave, open a result for real, start a thread about the
words.
-}
type Out
    = None
    | Replace String
      -- a new history entry (the second step on a narrow screen)
    | Push String
      -- the browser's Back, one step
    | Back
    | Leave
    | OpenThread Int (Maybe Int)
      -- a doc, and the words to mark in it
    | OpenDoc String (List String)
    | OpenSkill String (List String)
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
    , stepping = False
    , settled = ""
    , seeking = 0
    , cut = False
    , pane = Nothing
    , paneAsked = Nothing
    , paneFailed = False
    , matches = Nothing
    , finds = 0
    , brought = Nothing
    , broughtKey = ""
    , gone = Nothing
    , banner = NoBanner
    , recent = []
    , recentAt = Nothing
    , before = Nothing
    , pushed = False
    , moreAsked = False
    , paneMore = Nothing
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
                -- The Desk's own echo asks nothing while it is up
                -- (`Ask.echo`): the words half typed that a rest wrote
                -- to the address are asked when the typing rests.
                if Ask.echo { up = model.on, fresh = fresh up, flying = up.asked /= Nothing, empty = Address.isEmpty up.address } then
                    ask ctx up

                else
                    ( up, Cmd.none )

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

            named =
                Address.fromQuery query

            address =
                if query == "" || (named.kinds == kept.kinds && named.tags == kept.tags) then
                    { kept | reading = False }

                else
                    { kept | kinds = named.kinds, tags = named.tags, pick = Nothing, message = Nothing, agentSearch = Nothing, reading = False }

            next =
                { up | address = address, wrote = Address.toQuery address, pushed = False }

            ( searched, cmd ) =
                if fresh next then
                    ( next, refind ctx next )

                else
                    ask ctx { next | banner = NoBanner }
        in
        ( searched, Cmd.batch [ focus, cmd ], Replace (Address.toQuery address) )

    else
        let
            named =
                Address.fromQuery query

            same =
                Address.sameSearch named model.address

            -- Back from the second step (under 1024px, the entry it
            -- pushed): the results, with the row just read still the one
            -- selected, not the one that was selected before it.
            unread =
                up.pushed && model.address.reading && not named.reading && same

            address =
                if unread then
                    { named | pick = model.address.pick, message = model.address.message }

                else
                    named

            next =
                { up
                    | address = address
                    , wrote = Address.toQuery address
                    , recentAt = Nothing

                    -- An agent's search is shown: the reader's own last one
                    -- is set aside, to be the last search again.
                    , before =
                        if address.agentSearch == Nothing then
                            Nothing

                        else if model.address.agentSearch == Nothing then
                            Just model.address

                        else
                            model.before
                    , waiting = []
                    , stepping = False
                    , pushed = up.pushed && address.reading

                    -- What the address picks is the selection of its own
                    -- search: kept as it is, and looked for past the
                    -- first results when it is not among them.
                    , settled =
                        if address.pick /= Nothing then
                            Address.searchKey address

                        else
                            up.settled
                    , seeking =
                        if address.pick /= Nothing then
                            5

                        else
                            0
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
        ( bannered
        , Cmd.batch
            [ focus
            , cmd
            , bannerCmd
            ]
        , if unread then
            Replace bannered.wrote

          else
            None
        )


{-| The address names another place: the Desk is put away as it is.
-}
leave : Context -> Model -> ( Model, Cmd Msg )
leave ctx model =
    if model.address.agentSearch /= Nothing then
        -- An agent's search, opened from its line: it is not the reader's
        -- own. Nothing of it is kept: not among the recent searches, not
        -- as the last search the Desk opens with.
        ( { model
            | on = False
            , waiting = []
            , address = model.before |> Maybe.withDefault Address.empty |> (\a -> { a | reading = False })
            , before = Nothing
            , wrote = ""
            , answer = Nothing
            , asked = Nothing
            , pane = Nothing
            , paneAsked = Nothing
            , matches = Nothing
            , banner = NoBanner
            , settled = ""
            , trouble = Fine
          }
        , Cmd.none
        )

    else
        remember ctx { model | on = False, waiting = [] }


{-| The words searched are the newest of the recent searches (the last
eight, each once), kept on the device.
-}
remember : Context -> Model -> ( Model, Cmd Msg )
remember ctx model =
    let
        q =
            String.trim model.address.q

        recent =
            List.take 8 (q :: List.filter (\r -> r /= q) model.recent)
    in
    if q == "" || recent == model.recent || model.address.agentSearch /= Nothing then
        ( model, Cmd.none )

    else
        ( { model | recent = recent }, keepRecent ctx recent )


keepRecent : Context -> List String -> Cmd Msg
keepRecent ctx recent =
    ctx.keep
        { key = recentsKey ctx.config
        , value =
            if recent == [] then
                ""

            else
                Encode.encode 0 (Encode.list Encode.string recent)
        }


{-| Where a person's recent searches in a workspace are kept on the
device: theirs alone (another person signed in on the same browser has
their own), and gone when they log out (`Device.forget`).
-}
recentsKey : { a | slug : String, readerId : String } -> String
recentsKey config =
    "av-searches-" ++ config.slug ++ "-" ++ config.readerId ++ "-0"


{-| The recent searches as the device kept them (text that is not a
list of words: none).
-}
recents : Maybe String -> Model -> Model
recents kept model =
    { model
        | recent =
            kept
                |> Maybe.andThen (D.decodeString (D.list D.string) >> Result.toMaybe)
                |> Maybe.withDefault []
                |> List.map String.trim
                |> List.filter (\w -> w /= "" && String.length w <= 200)
                |> List.take 8
    }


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


{-| Ask the search as it is typed now, unless that very search is
already on its way (`Ask.next`): one search for one question. One that
takes long is said ("Still searching"), with the rows before kept.
-}
ask : Context -> Model -> ( Model, Cmd Msg )
ask ctx model =
    case Ask.next { key = Address.searchKey model.address, flying = Maybe.map .key model.asked } of
        Ask.Wait ->
            ( model, Cmd.none )

        Ask.Send ->
            askAgain ctx model


{-| Ask it whatever is on its way (Try again): the one before is dropped.
-}
askAgain : Context -> Model -> ( Model, Cmd Msg )
askAgain ctx model =
    let
        seq =
            model.seq + 1
    in
    ( { model | seq = seq, asked = Just { seq = seq, key = Address.searchKey model.address }, trouble = Fine, moreAsked = False, gone = Nothing }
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
    if query == model.wrote || not model.on then
        -- A Desk that is not up says nothing of the address: an answer that
        -- arrives after Escape must not bring the Desk back.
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

        key =
            Address.searchKey model.address

        counted =
            { model | finds = model.finds + 1, brought = want, broughtKey = key, paneFailed = False }

        -- A doc or a skill is brought to its first match of the words:
        -- with other words (the same one still selected) that is
        -- another place. A thread's place is its message, which the
        -- selection already names.
        sameWords =
            case model.address.pick of
                Just (Thread _) ->
                    True

                _ ->
                    Address.sameWords model.broughtKey key

        -- What the pane already shows and was brought to is only marked
        -- again (the same asking): a reader who has scrolled away from the
        -- message, or read on past the page, is not taken back to it.
        again =
            if model.brought == want && sameWords then
                { model | paneFailed = False }

            else
                counted

        shown =
            ( { again | paneAsked = Nothing }, findCmd ctx again )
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
                        ( { counted | paneAsked = want, paneMore = Nothing }
                        , case message of
                            Just m ->
                                W.fetchThreadAround ctx.config thread m (GotThread ( Thread thread, message ))

                            Nothing ->
                                W.fetchThread ctx.config thread Nothing (GotThread ( Thread thread, message ))
                        )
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

        ( Just ( Skill name, _ ), pane ) ->
            case pane of
                Just (SkillPane skill) ->
                    let
                        -- The row is of another sync than the text read:
                        -- the skill is read again.
                        current =
                            case selectedHit model of
                                Just (SkillHit s) ->
                                    s.commit == "" || skill.commit == "" || s.commit == skill.commit

                                _ ->
                                    True
                    in
                    if skill.name == name && current then
                        shown

                    else
                        readSkill ctx name want counted

                _ ->
                    readSkill ctx name want counted


readSkill : Context -> String -> Maybe ( Pick, Maybe Int ) -> Model -> ( Model, Cmd Msg )
readSkill ctx name want model =
    if model.paneAsked == want then
        ( model, Cmd.none )

    else
        ( { model | paneAsked = want }, Api.skill ctx.config name (GotSkill ( Skill name, Nothing )) )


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
            selectedHit model |> Maybe.map Api.hitWords |> Maybe.withDefault []

        typed =
            Api.plainWords model.address.q
    in
    if not (fresh model) then
        -- The rows are another search's: so are their words.
        typed

    else
        case ( model.address.pick, model.matches ) of
            ( Just (Thread id), Just held ) ->
                if held.thread == id && held.matches.words /= [] then
                    held.matches.words

                else if fromHit == [] then
                    typed

                else
                    fromHit

            ( Just (Thread _), Nothing ) ->
                if fromHit == [] then
                    typed

                else
                    fromHit

            _ ->
                -- A doc or a skill: the words its row shows marked, and
                -- every word of the search besides (a row shows two
                -- snippets; the text may hold the others elsewhere).
                Api.both fromHit typed


rowId : Pick -> String
rowId pick =
    case pick of
        Thread thread ->
            "av-desk-r-t" ++ String.fromInt thread

        Doc slug ->
            "av-desk-r-d-" ++ slug

        Skill name ->
            "av-desk-r-s-" ++ name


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
    if refinds model then
        findCmd ctx model

    else
        Cmd.none


{-| Whether the pane may be marked again now. Not while it still shows
the result before (`paneAsked`): the script would bring that one's
first mark into view and count this asking as done, so the result
selected would arrive with nothing brought (its answer asks again when
it arrives).
-}
refinds : Model -> Bool
refinds model =
    model.pane /= Nothing && model.paneAsked == Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx msg model =
    let
        address =
            model.address
    in
    case msg of
        Typed all ->
            let
                -- A search is 200 characters at most: a paste longer than
                -- that is cut there, and said.
                text =
                    String.left 200 all

                next =
                    { model
                        | address = { address | q = text, exact = False, agentSearch = Nothing }
                        , banner = NoBanner
                        , typed = model.typed + 1
                        , stepping = False
                        , recentAt = Nothing
                        , cut = String.length all > 200
                    }
            in
            if String.trim text == "" then
                said ( { next | answer = Nothing, asked = Nothing, trouble = Fine, waiting = [], pane = Nothing, paneAsked = Nothing, address = { address | q = text, exact = False, agentSearch = Nothing, pick = Nothing, message = Nothing, reading = False } }, Cmd.none )

            else if Address.sameSearch next.address model.address && not (Ask.unasked { key = Address.searchKey next.address, flying = Maybe.map .key next.asked, shown = Maybe.map .key next.answer }) then
                -- A space after the word: the same search, shown or on
                -- its way. (One still waiting for its rest goes on
                -- waiting below: this key took the rest's place.)
                ( next, Cmd.none, None )

            else
                ( next, Task.perform (\_ -> Settled next.typed) (Process.sleep 160), None )

        Settled n ->
            if n /= model.typed || Address.isEmpty address then
                said ( model, Cmd.none )

            else if fresh model then
                -- The words came back to the search shown (typed on, then
                -- taken back): its rows are theirs again.
                if model.settled == Address.searchKey address then
                    said ( model, Cmd.none )

                else
                    finish ctx (settle ctx model)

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
                        finish ctx (settle ctx { model | asked = Nothing, answer = Just { key = asked.key, answer = answer }, trouble = Fine })

                ( Just asked, Err error ) ->
                    if asked.seq /= seq then
                        ( model, Cmd.none, None )

                    else
                        ( { model
                            | asked = Nothing
                            , waiting = []
                            , trouble =
                                case error of
                                    Http.ApiError { code, message } ->
                                        if code == "search_limited" then
                                            Limited

                                        else
                                            Refused message

                                    _ ->
                                        Unreachable
                          }
                        , Cmd.none
                        , None
                        )

                ( Nothing, _ ) ->
                    ( model, Cmd.none, None )

        Again ->
            if Address.isEmpty address then
                ( model, Cmd.none, None )

            else
                let
                    ( asked, cmd ) =
                        askAgain ctx model
                in
                said ( asked, Cmd.batch [ cmd, ctx.focus box ] )

        SetKinds kinds ->
            -- The chip is the filter: what the words said of it (`in:`,
            -- and a tag, which means docs alone) is taken out of them.
            changed ctx
                { address
                    | kinds = kinds

                    -- Skills have no author: the chip drops whose
                    -- messages as it drops a tag.
                    , from =
                        if kinds == Skills then
                            Nothing

                        else
                            address.from
                    , q =
                        without
                            (if kinds == Skills then
                                [ "in:", "tag:", "from:" ]

                             else
                                [ "in:", "tag:" ]
                            )
                            address.q
                    , tags =
                        if kinds == Docs && (Address.typed address.q).tags == [] then
                            address.tags

                        else
                            []
                }
                model

        DropFrom ->
            let
                ( next, cmd, out_ ) =
                    changed ctx { address | from = Nothing, q = without [ "from:" ] address.q } model
            in
            ( next, Cmd.batch [ cmd, ctx.focus box ], out_ )

        Untag tag ->
            -- The chip goes with its tag: the focus goes to the box, so the
            -- keys are still the Desk's.
            let
                ( next, cmd, out ) =
                    changed ctx { address | tags = List.filter ((/=) tag) address.tags, q = without [ "tag:" ] address.q } model
            in
            ( next, Cmd.batch [ cmd, ctx.focus box ], out )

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
            let
                ( asked, cmd ) =
                    askMore ctx model
            in
            ( asked, Cmd.batch [ cmd, ctx.focus box ], None )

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

                            appended =
                                { model | moreAsked = False, answer = Just { held | answer = { answer | hits = answer.hits ++ added, next = got.next } } }
                        in
                        if (model.seeking > 0 || model.waiting /= []) && fresh appended then
                            -- A key waited for these rows (down from the last
                            -- one), or the address's result is looked for.
                            finish ctx (settle ctx { appended | seeking = max 0 (model.seeking - 1) })

                        else
                            ( appended, Cmd.none, None )

                    else
                        ( { model | moreAsked = False }, Cmd.none, None )

                _ ->
                    ( { model | moreAsked = False, waiting = [], seeking = 0 }, Cmd.none, None )

        Key press ->
            if not (fresh model) then
                if Address.isEmpty address then
                    -- No words: the arrows go through the recent searches,
                    -- and Enter searches the one they are on.
                    case ( press, model.recentAt |> Maybe.andThen (\i -> List.drop i model.recent |> List.head) ) of
                        ( Enter, Just words ) ->
                            update ctx (Recent words) model

                        ( Down, _ ) ->
                            ( { model | recentAt = Select.among (List.length model.recent) 1 model.recentAt }, Cmd.none, None )

                        ( Up, _ ) ->
                            ( { model | recentAt = Select.among (List.length model.recent) -1 model.recentAt }, Cmd.none, None )

                        _ ->
                            ( model, Cmd.none, None )

                else
                    ( { model | waiting = Select.queue press model.waiting }, Cmd.none, None )

            else
                let
                    rows =
                        Api.rows (hits model)

                    among =
                        { model | stepping = False }
                in
                case press of
                    Up ->
                        moved ctx (Select.move -1 rows (selection model)) among

                    Down ->
                        if Select.atLast rows (selection model) && (model.answer |> Maybe.andThen (.answer >> .next)) /= Nothing then
                            -- Past the last row shown: the next ones are
                            -- read, and the key goes on into them.
                            let
                                ( asked, cmd ) =
                                    askMore ctx { among | waiting = [ Down ] }
                            in
                            ( asked, cmd, None )

                        else
                            moved ctx (Select.move 1 rows (selection model)) among

                    Left ->
                        stepped ctx -1 { model | stepping = True }

                    Right ->
                        stepped ctx 1 { model | stepping = True }

                    Enter ->
                        opened ctx ( model, Cmd.none )

        StepMatch by ->
            if fresh model then
                stepped ctx by model

            else
                ( model, Cmd.none, None )

        Escape ->
            ( model, Cmd.none, Leave )

        Picked pick message ->
            update ctx (Tapped pick message False) model

        Tapped pick message narrow ->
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
                                    Select.keep False (Api.rows (hits model)) { pick = Just pick, message = Nothing }

                            _ ->
                                { pick = Just pick, message = message }

                    ( kept, keepCmd ) =
                        remember ctx { model | stepping = False }

                    ( selected, cmd ) =
                        if to == selection kept then
                            ( kept, Cmd.none )

                        else
                            selectTo ctx to kept

                    cmds =
                        Cmd.batch [ keepCmd, cmd ]
                in
                if narrow && not address.reading then
                    -- The second step: an entry of its own, so the
                    -- browser's Back is the results.
                    let
                        there =
                            selected.address

                        read =
                            { there | reading = True }

                        -- The pane was not on screen until now: what was
                        -- brought into its view there was brought nowhere.
                        -- A new asking, for the pane as it opens.
                        shownNow =
                            { selected | address = read, wrote = Address.toQuery read, pushed = True, finds = selected.finds + 1 }

                        -- A skill read while its pane was hidden may have
                        -- been synced away since: it is read again as the
                        -- pane opens (a 404 says it is gone).
                        ( reread, readCmd ) =
                            case ( read.pick, shownNow.pane ) of
                                ( Just (Skill name), Just (SkillPane _) ) ->
                                    readSkill ctx name (Just ( Skill name, Nothing )) shownNow

                                _ ->
                                    ( shownNow, Cmd.none )
                    in
                    ( reread, Cmd.batch [ cmds, readCmd, refind ctx reread ], Push (Address.toQuery read) )

                else
                    said ( selected, cmds )

        Unread ->
            if model.pushed then
                ( model, Cmd.none, Back )

            else
                said ( { model | address = { address | reading = False } }, ctx.focus box )

        Open ->
            opened ctx ( model, Cmd.none )

        PaneKey how ->
            ( model, ctx.pane how, None )

        PaneAt at ->
            case ( model.pane, model.paneMore ) of
                ( Just (ThreadPane page), Nothing ) ->
                    case ( List.head page.messages, List.head (List.reverse page.messages) ) of
                        ( Just first, Just last ) ->
                            if at.top < 600 && page.more then
                                ( { model | paneMore = Just ( True, first.id ) }
                                , W.fetchThread ctx.config page.thread.id (Just first.id) (GotPage True page.thread.id first.id)
                                , None
                                )

                            else if at.height - at.top - at.view < 600 && last.id < page.thread.lastMessageId then
                                ( { model | paneMore = Just ( False, last.id ) }
                                , W.fetchThreadAfter ctx.config page.thread.id last.id (GotPage False page.thread.id last.id)
                                , None
                                )

                            else
                                ( model, Cmd.none, None )

                        _ ->
                            ( model, Cmd.none, None )

                _ ->
                    ( model, Cmd.none, None )

        GotPage older thread edge result ->
            case ( model.pane, result ) of
                ( Just (ThreadPane page), Ok got ) ->
                    if page.thread.id /= thread || model.paneMore /= Just ( older, edge ) then
                        ( model, Cmd.none, None )

                    else
                        let
                            have =
                                List.map .id page.messages

                            new =
                                List.filter (\m -> not (List.member m.id have)) got.messages

                            next =
                                { model
                                    | paneMore = Nothing
                                    , pane =
                                        Just
                                            (ThreadPane
                                                (if older then
                                                    { page | messages = new ++ page.messages, more = got.more, docEvents = got.docEvents ++ page.docEvents }

                                                 else
                                                    { page
                                                        | messages = page.messages ++ new

                                                        -- Nothing came: these are the last.
                                                        , thread =
                                                            if new == [] then
                                                                let
                                                                    t =
                                                                        page.thread
                                                                in
                                                                { t | lastMessageId = edge }

                                                            else
                                                                page.thread
                                                        , docEvents = page.docEvents ++ got.docEvents
                                                    }
                                                )
                                            )
                                }
                        in
                        ( next
                        , if older then
                            -- What is on screen stays where it is.
                            ctx.pane "hold"

                          else
                            Cmd.none
                        , None
                        )

                _ ->
                    ( { model | paneMore = Nothing }, Cmd.none, None )

        Forget words ->
            let
                recent =
                    List.filter (\r -> r /= words) model.recent
            in
            ( { model | recent = recent, recentAt = Nothing }, keepRecent ctx recent, None )

        ForgetAll ->
            ( { model | recent = [] }, Cmd.batch [ keepRecent ctx [], ctx.focus box ], None )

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
                    , stepping = False
                    , cut = False
                  }
                , ctx.focus box
                )

        Recent words ->
            let
                ( next, cmd, out ) =
                    changed ctx { address | q = words, pick = Nothing, message = Nothing, exact = False } model
            in
            ( { next | recentAt = Nothing }, Cmd.batch [ cmd, ctx.focus box ], out )

        Unstep ->
            ( { model | stepping = False }, Cmd.none, None )

        Start ->
            let
                ( kept, cmd ) =
                    remember ctx model
            in
            ( kept, cmd, StartThread (String.trim address.q) )

        Boxed ->
            ( { model | stepping = False }, Cmd.none, None )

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

        GotSkill want result ->
            if model.paneAsked /= Just want then
                ( model, Cmd.none, None )

            else
                case result of
                    Ok skill ->
                        let
                            next =
                                { model | pane = Just (SkillPane skill), paneAsked = Nothing }
                        in
                        ( next, findCmd ctx next, None )

                    Err error ->
                        case ( Http.errorCode error, want ) of
                            ( "not_found", ( Skill name, _ ) ) ->
                                -- A sync removed it since the search
                                -- answered: said, its row taken away, the
                                -- next result selected.
                                let
                                    forgot =
                                        forget name model
                                in
                                -- (On a phone the pane had opened for it: the results again.)
                                finish ctx (settle ctx { forgot | paneAsked = Nothing, address = { address | pick = Nothing, message = Nothing, reading = False } })

                            _ ->
                                ( { model | paneAsked = Nothing, paneFailed = True }, Cmd.none, None )

        GotMatches thread key result ->
            case result of
                Ok got ->
                    if address.pick == Just (Thread thread) && key == Address.searchKey address then
                        let
                            next =
                                { model | matches = Just { thread = thread, key = key, matches = got } }

                            shown =
                                case selectedHit model of
                                    Just (ThreadHit t) ->
                                        List.map .id t.messages

                                    _ ->
                                        []

                            message =
                                Select.settle got.ids shown address.message
                        in
                        if message /= address.message then
                            -- The message picked is not one that matches
                            -- (the row showed none, or an old one): the
                            -- nearest that does, so Enter opens a match.
                            said (selectTo ctx { pick = address.pick, message = message } next)

                        else
                            -- The marks as the server has them; nothing moves.
                            ( next, refind ctx next, None )

                    else
                        ( model, Cmd.none, None )

                Err _ ->
                    ( model, Cmd.none, None )

        GotBanner want result ->
            let
                -- A plain search: no banner, and the address no longer
                -- names an agent's search.
                plain =
                    said ( { model | banner = NoBanner, address = { address | agentSearch = Nothing }, before = Nothing }, Cmd.none )
            in
            if model.banner /= BannerAsked want then
                ( model, Cmd.none, None )

            else
                case result of
                    Ok search ->
                        if Api.sameAsked search address then
                            ( { model | banner = Banner search }, Cmd.none, None )

                        else
                            -- The address's words are not the agent's search:
                            -- the banner would say what was never searched.
                            plain

                    -- An id that names nothing: the plain search.
                    Err _ ->
                        plain


{-| The rows shown are the typed search's own: the selection is settled
on them. It stays on its row (`Select.keep`), the keys that waited run,
and the pane reads what is then selected; `True` when Enter was among
the keys. A result the address names that is not among the rows yet
(a reload on a row past the first twenty) is kept and looked for in the
results after these, a few pages at most.
-}
settle : Context -> Model -> ( Model, Cmd Msg, Bool )
settle ctx model =
    let
        key =
            Address.searchKey model.address

        rows =
            Api.rows (hits model)

        now =
            selection model

        missing =
            now.pick /= Nothing && (now.pick |> Maybe.andThen (\p -> Select.at p rows)) == Nothing

        next =
            model.answer |> Maybe.andThen (.answer >> .next)
    in
    if missing && model.seeking > 0 && next /= Nothing then
        let
            ( paned, paneCmd ) =
                load ctx { model | settled = key }

            ( asked, moreCmd ) =
                askMore ctx paned
        in
        ( asked, Cmd.batch [ paneCmd, moreCmd ], False )

    else
        let
            ( to, enter ) =
                Select.run rows model.waiting (Select.keep (Address.sameWords model.settled key) rows now)

            ( selected, cmd ) =
                selectTo ctx to { model | settled = key, waiting = [], seeking = 0 }
        in
        ( selected, cmd, enter )


finish : Context -> ( Model, Cmd Msg, Bool ) -> ( Model, Cmd Msg, Out )
finish ctx ( model, cmd, enter ) =
    if enter then
        opened ctx ( model, cmd )

    else
        said ( model, cmd )


{-| A skill that is no longer here (its pane or its page answered not
there): taken from the results kept, and from the pane if it is the
one drawn there; said until the next search.
-}
forget : String -> Model -> Model
forget name model =
    { model
        | answer = model.answer |> Maybe.map (\held -> { held | answer = withoutSkill name held.answer })
        , pane =
            case model.pane of
                Just (SkillPane skill) ->
                    if skill.name == name then
                        Nothing

                    else
                        model.pane

                _ ->
                    model.pane
        , brought = Nothing
        , gone = Just name
    }


{-| An answer without a skill that is no longer there.
-}
withoutSkill : String -> Api.Answer -> Api.Answer
withoutSkill name answer =
    let
        kept =
            List.filter (\hit -> Api.pickOf hit /= Skill name) answer.hits

        dropped =
            List.length answer.hits - List.length kept
    in
    { answer | hits = kept, count = max 0 (answer.count - dropped), skills = max 0 (answer.skills - dropped) }


{-| The results after the ones shown, asked for once.
-}
askMore : Context -> Model -> ( Model, Cmd Msg )
askMore ctx model =
    case ( model.answer, fresh model, model.moreAsked ) of
        ( Just { key, answer }, True, False ) ->
            case answer.next of
                Just offset ->
                    ( { model | moreAsked = True }, Api.more ctx.config model.address offset (GotMore key offset) )

                Nothing ->
                    ( { model | waiting = [] }, Cmd.none )

        _ ->
            ( model, Cmd.none )


{-| The words without the forms that begin with one of `forms`
(`in:`, `tag:`), outside quotes.
-}
without : List String -> String -> String
without forms q =
    String.words q
        |> List.foldl
            (\word ( inQuote, kept ) ->
                let
                    quotes =
                        String.length (String.filter (\c -> c == '"') word)

                    closes =
                        if modBy 2 quotes == 1 then
                            not inQuote

                        else
                            inQuote
                in
                if not inQuote && quotes == 0 && List.any (\f -> String.startsWith f (String.toLower word)) forms then
                    ( closes, kept )

                else
                    ( closes, word :: kept )
            )
            ( False, [] )
        |> Tuple.second
        |> List.reverse
        |> String.join " "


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
opened : Context -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Out )
opened ctx ( model, cmd ) =
    let
        ( kept, keepCmd ) =
            remember ctx model

        ( told, cmds, _ ) =
            said ( kept, Cmd.batch [ cmd, keepCmd ] )
    in
    case model.address.pick of
        Just (Thread id) ->
            ( told, cmds, OpenThread id model.address.message )

        Just (Doc slug) ->
            ( told, cmds, OpenDoc slug (marks model) )

        Just (Skill name) ->
            ( told, cmds, OpenSkill name (marks model) )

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
            , classList [ ( "is-reading", model.address.reading && model.address.pick /= Nothing ) ]
            , E.preventDefaultOn "keydown" (D.map (\( m, mine ) -> ( v.toMsg m, mine )) (keys model))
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
keys : Model -> D.Decoder ( Msg, Bool )
keys model =
    D.map6
        (\name on atEnd composing held alt ->
            if composing || held then
                Nothing

            else if alt then
                -- Alt with up or down: the pane, half a screen.
                case name of
                    "ArrowUp" ->
                        Just (PaneKey "halfup")

                    "ArrowDown" ->
                        Just (PaneKey "halfdown")

                    _ ->
                        Nothing

            else if name == "Escape" then
                Just Escape

            else if name == "PageUp" then
                -- The pane's, with the caret still in the box.
                Just (PaneKey "pageup")

            else if name == "PageDown" then
                Just (PaneKey "pagedown")

            else
                Select.key { stepping = model.stepping, on = on, atEnd = atEnd } name |> Maybe.map Key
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
        (D.map3 (\a b c -> a || b || c)
            (D.field "metaKey" D.bool)
            (D.field "ctrlKey" D.bool)
            (D.field "shiftKey" D.bool)
        )
        (D.field "altKey" D.bool)
        |> D.andThen
            (\found ->
                case found of
                    Just msg ->
                        D.succeed ( msg, True )

                    Nothing ->
                        -- Not the Desk's: the key does what it does (Home, a
                        -- letter), and left and right are the caret's again.
                        if model.stepping then
                            D.succeed ( Unstep, False )

                        else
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
                    Html.span [ class "av-desk-chip-n" ] [ Html.text (String.fromInt (answer.docs + answer.threads + answer.skills)) ]

                ( Just { answer }, Threads ) ->
                    Html.span [ class "av-desk-chip-n" ] [ Html.text (String.fromInt answer.threads) ]

                ( Just { answer }, Docs ) ->
                    Html.span [ class "av-desk-chip-n" ] [ Html.text (String.fromInt answer.docs) ]

                ( Just { answer }, Skills ) ->
                    Html.span [ class "av-desk-chip-n" ] [ Html.text (String.fromInt answer.skills) ]

        -- The kinds searched: what the words say (`in:docs`) presses the
        -- chip as the chip itself does.
        searched =
            Address.kindsOf a

        chip kinds label =
            Html.button
                [ A.type_ "button"
                , class "av-desk-chip"
                , id ("av-desk-in-" ++ Address.kindsWord kinds)
                , classList [ ( "is-on", searched == kinds ) ]
                , A.attribute "aria-pressed"
                    (if searched == kinds then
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
            , chip Skills "Skills"
            , -- The Docs page's tag filter, carried here: each tag a chip
              -- that one tap takes off.
              Html.span [ class "av-desk-tags" ]
                (List.map
                    (\tag ->
                        Html.button [ A.type_ "button", class "av-desk-chip is-on av-desk-tag", id ("av-desk-tag-" ++ tag), A.attribute "aria-label" ("Tagged " ++ tag ++ ": remove the tag"), E.onClick (Untag tag) ]
                            [ Icon.icon "tag" Icon.S12, Html.text tag, Icon.icon "x-mark" Icon.S12 ]
                    )
                    a.tags
                )
            , if searched == Docs || searched == Skills then
                Html.text ""

              else
                Html.select
                    [ class "av-desk-menu", id "av-desk-state", A.attribute "aria-label" "Which threads", E.onInput SetState ]
                    [ option "all" "Open and archived" (Address.stateWord a.state)
                    , option "open" "Open" (Address.stateWord a.state)
                    , option "archived" "Archived" (Address.stateWord a.state)
                    ]
            , if searched == Docs || searched == Skills then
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

                Limited ->
                    [ Html.p [ class "av-desk-note is-error", id "av-desk-limited", A.attribute "role" "alert" ]
                        [ Html.text "That was a lot of searches in one minute. Wait a moment, then "
                        , Html.button [ A.type_ "button", class "av-desk-link", id "av-desk-again", E.onClick Again ] [ Html.text "search again" ]
                        , Html.text ". These are the last results."
                        ]
                    ]

                Refused why ->
                    [ Html.p [ class "av-desk-note is-error", id "av-desk-refused", A.attribute "role" "alert" ] [ Html.text why ] ]

                Fine ->
                    []
            )
                ++ (if model.cut then
                        [ Html.p [ class "av-desk-note", id "av-desk-cut", A.attribute "role" "status" ] [ Html.text "A search is 200 characters at most: what was pasted is cut there." ] ]

                    else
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
                                                (if
                                                    List.any
                                                        (\hit ->
                                                            case hit of
                                                                SkillHit s ->
                                                                    s.every

                                                                _ ->
                                                                    False
                                                        )
                                                        answer.hits
                                                 then
                                                    -- A skill listed holds them all in its
                                                    -- long text (which does not make the
                                                    -- search one of every word).
                                                    "No doc or thread has every word. These have some of them."

                                                 else if List.length (String.words answer.read.q) == 2 then
                                                    "Nothing has both words. These have one of them."

                                                 else
                                                    "Nothing has every word. These have some of them."
                                                )
                                            ]
                                        ]

                                _ ->
                                    []
                            )
                                ++ (case model.gone of
                                        Just name ->
                                            [ Html.p [ class "av-desk-note", id "av-desk-gone", A.attribute "role" "status" ]
                                                [ Html.text "The skill ", Html.b [] [ Html.text name ], Html.text " is no longer here: a sync took it away." ]
                                            ]

                                        Nothing ->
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
                                ++ (case answer.read.noTags of
                                        [] ->
                                            []

                                        [ tag ] ->
                                            [ Html.p [ class "av-desk-note", id "av-desk-notag" ] [ Html.text ("No tag here is called “" ++ tag ++ "”.") ] ]

                                        tags ->
                                            [ Html.p [ class "av-desk-note", id "av-desk-notag" ] [ Html.text ("No tags here are called " ++ String.join ", " (List.map (\t -> "“" ++ t ++ "”") tags) ++ ".") ] ]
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
                    (if List.member model.trouble [ Fine, Slow ] |> not then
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
                    [ Html.p [ class "av-desk-count", id "av-desk-count", A.attribute "role" "status" ] [ Html.text (countWords (Address.kindsOf model.address == Skills) answer) ]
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


countWords : Bool -> Api.Answer -> String
countWords skills answer =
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

                            _ ->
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

        ( one_, many_ ) =
            if skills then
                ( "skill", "skills" )

            else
                ( "result", "results" )
    in
    (if answer.count > shown then
        String.fromInt shown ++ " of " ++ plural answer.count one_ many_

     else
        plural answer.count one_ many_
    )
        ++ (if messages > 0 then
                " · " ++ plural messages "message" "messages"

            else
                ""
           )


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
            , E.on "click" (D.map (\narrow -> v.toMsg (Tapped pick Nothing narrow)) narrowScreen)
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
                                                , E.stopPropagationOn "click" (D.map (\narrow -> ( v.toMsg (Tapped pick (Just m.id) narrow), True )) narrowScreen)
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

        SkillHit s ->
            Html.div (attrs "is-skill")
                [ Html.span [ class "av-desk-kind" ] [ Icon.icon "command-line" Icon.S16 ]
                , Html.div [ class "av-desk-hit-main" ]
                    ([ Html.div [ class "av-desk-hit-top" ]
                        [ Html.span [ class "av-desk-hit-title" ] (Found.parts (s.named |> Maybe.withDefault [ s.name ]))
                        , Html.span [ class "av-desk-hit-meta" ] [ Html.span [ class "av-desk-kindword" ] [ Html.text "Skill" ] ]
                        ]
                     ]
                        -- What it is for, when the words are there.
                        ++ (case s.described of
                                Just parts ->
                                    [ Html.span [ class "av-desk-hit-q" ] (Found.parts parts) ]

                                Nothing ->
                                    []
                           )
                        ++ List.map
                            (\snippet ->
                                Html.span [ class "av-desk-hit-snip" ]
                                    (case snippet.heading of
                                        Just heading ->
                                            Html.span [ class "av-doc-row-head" ] [ Html.text heading ] :: Found.parts snippet.parts

                                        Nothing ->
                                            Found.parts snippet.parts
                                    )
                            )
                            (List.take 2 s.snippets)
                    )
                ]


{-| The screen is narrow (under 1024px: the Desk is two steps), read
off the click itself.
-}
narrowScreen : D.Decoder Bool
narrowScreen =
    D.oneOf [ D.map (\w -> w < 1024) (D.at [ "view", "innerWidth" ] D.float), D.succeed False ]


{-| No words yet: the recent searches (the last eight, kept on the
device, each one removable), and the threads to jump back into.
-}
startView : View msg -> Model -> Html msg
startView v model =
    Html.div [ class "av-desk-start" ]
        ((if model.recent == [] then
            []

          else
            Html.div [ class "av-desk-label-row" ]
                [ Html.p [ class "av-desk-label" ] [ Html.text "Recent searches" ]
                , Html.button [ A.type_ "button", class "av-desk-link", id "av-desk-recent-clear", E.onClick (v.toMsg ForgetAll) ] [ Html.text "Clear all" ]
                ]
                :: List.indexedMap
                    (\i words ->
                        Html.div [ class "av-desk-recent", classList [ ( "is-sel", model.recentAt == Just i ) ] ]
                            [ Html.button [ A.type_ "button", class "av-desk-row", id ("av-desk-recent-" ++ String.fromInt i), E.onClick (v.toMsg (Recent words)) ]
                                [ Icon.icon "magnifying-glass" Icon.S16, Html.span [ class "av-desk-row-name is-plain" ] [ Html.text words ] ]
                            , Html.button
                                [ A.type_ "button"
                                , class "av-desk-x"
                                , id ("av-desk-recent-x-" ++ String.fromInt i)
                                , A.attribute "aria-label" ("Remove “" ++ words ++ "” from the recent searches")
                                , E.onClick (v.toMsg (Forget words))
                                ]
                                [ Icon.icon "x-mark" Icon.S16 ]
                            ]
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

        others =
            answer.docs + answer.threads
    in
    if Address.kindsOf model.address == Skills && answer.read.skillsOut == Just "from" then
        -- Whose messages was asked of the skills: they were not
        -- searched, and saying "no skill has it" would not be true.
        Html.div [ class "av-desk-none", id "av-desk-none" ]
            [ Html.h3 [] [ Html.text "The skills were not searched" ]
            , Html.p [ id "av-desk-none-from" ] [ Html.text "Skills have no author, so from: leaves them out." ]
            , Html.button [ A.type_ "button", class "av-desk-act", id "av-desk-none-nofrom", E.onClick DropFrom ]
                [ Icon.icon "magnifying-glass" Icon.S16, Html.text "Search skills without it" ]
            ]

    else if Address.kindsOf model.address == Skills && others > 0 then
        -- Under Skills, with nothing: what the other kinds hold says
        -- where to look, and nothing else is offered.
        Html.div [ class "av-desk-none", id "av-desk-none" ]
            [ Html.h3 [] [ Html.text ("Nothing has “" ++ said_ ++ "”") ]
            , Html.p [ id "av-desk-none-skill" ]
                [ Html.text
                    ("No skill has it. Threads and docs do: "
                        ++ String.fromInt others
                        ++ (if others == 1 then
                                " result."

                            else
                                " results."
                           )
                    )
                ]
            , Html.button [ A.type_ "button", class "av-desk-act", id "av-desk-none-all", E.onClick (SetKinds All) ]
                [ Icon.icon "magnifying-glass" Icon.S16, Html.text "Search everything" ]
            ]

    else
        noneOf v model said_


noneOf : View msg -> Model -> String -> Html Msg
noneOf v model said_ =
    Html.div [ class "av-desk-none", id "av-desk-none" ]
        [ Html.h3 [] [ Html.text ("Nothing has “" ++ said_ ++ "”") ]
        , Html.p []
            [ Html.text
                (if model.address.kinds /= All || model.address.state /= Any || model.address.from /= Nothing then
                    "Not with these filters, in what you may read."

                 else
                    "Not in a doc, a thread, a skill or a message you may read."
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

        -- The keys: left and right are a thread's (its matches); a doc
        -- and a skill have none to step through.
        footOf thread =
            Html.div [ class "av-desk-foot", A.attribute "aria-hidden" "true" ]
                [ Html.span [] [ Html.kbd [ class "av-desk-kbd" ] [ Html.text "↑" ], Html.kbd [ class "av-desk-kbd" ] [ Html.text "↓" ], Html.text "results" ]
                , if thread then
                    Html.span [ id "av-desk-foot-matches" ] [ Html.kbd [ class "av-desk-kbd" ] [ Html.text "←" ], Html.kbd [ class "av-desk-kbd" ] [ Html.text "→" ], Html.text "matches in this thread" ]

                  else
                    Html.text ""
                , Html.span [ class "av-desk-foot-scroll" ] [ Html.kbd [ class "av-desk-kbd" ] [ Html.text "PgUp" ], Html.kbd [ class "av-desk-kbd" ] [ Html.text "PgDn" ], Html.text "scroll" ]
                , Html.span [] [ Html.kbd [ class "av-desk-kbd" ] [ Html.text "Enter" ], Html.text "open it" ]
                , Html.span [] [ Html.kbd [ class "av-desk-kbd" ] [ Html.text "Esc" ], Html.text "back to where you were" ]
                ]

        foot =
            footOf False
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
                            -- A narrow phone reads "Archived · 11".
                            ([ Html.span [ class "av-desk-tag-more" ] [ Html.text "Thread · " ]
                             , Html.text
                                (if page.thread.archived then
                                    "Archived"

                                 else
                                    "Open"
                                )
                             ]
                                ++ (case page.record of
                                        Just record ->
                                            if record.messages > 0 then
                                                [ Html.text (" · " ++ String.fromInt record.messages), Html.span [ class "av-desk-tag-more" ] [ Html.text " messages" ] ]

                                            else
                                                []

                                        Nothing ->
                                            []
                                   )
                            )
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
                , Html.div
                    [ class "av-desk-read"
                    , id paneId
                    , A.tabindex -1

                    -- Near either end: the page before or after is read.
                    , E.on "scroll"
                        (D.map3 (\top height view_ -> { top = top, height = height, view = view_ })
                            (D.at [ "target", "scrollTop" ] D.float)
                            (D.at [ "target", "scrollHeight" ] D.float)
                            (D.at [ "target", "clientHeight" ] D.float)
                            |> D.andThen
                                (\at ->
                                    if at.top < 600 || at.height - at.top - at.view < 600 then
                                        D.succeed (v.toMsg (PaneAt at))

                                    else
                                        D.fail "not near an end"
                                )
                        )
                    ]
                    [ Keyed.node "div" [ class "av-rows", A.attribute "inert" "" ] (v.thread page model.address.message) ]
                , footOf True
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

        ( Just (SkillPane skill), True ) ->
            Html.section [ class "av-desk-pane", classList [ ( "is-loading", loading ) ], A.attribute "aria-label" "The skill at the match" ]
                [ Html.div [ class "av-head av-desk-head" ]
                    [ back
                    , Html.span [ class "av-desk-kind is-skill" ] [ Icon.icon "command-line" Icon.S16 ]
                    , Html.div [ class "av-desk-head-words" ]
                        [ Html.h2 [ class "av-desk-head-title is-skill", id "av-desk-title" ]
                            -- The words found in its name are marked here
                            -- (the head is not the text the page marks).
                            (case selectedHit model of
                                Just (SkillHit s) ->
                                    if s.name == skill.name then
                                        Found.parts (s.named |> Maybe.withDefault [ skill.name ])

                                    else
                                        [ Html.text skill.name ]

                                _ ->
                                    [ Html.text skill.name ]
                            )
                        , Html.span [ class "av-desk-head-tag" ]
                            [ Html.text
                                (if skill.commit == "" then
                                    "Skill"

                                 else
                                    "Skill · " ++ String.left 7 skill.commit
                                )
                            ]
                        ]
                    , open " in Skills"
                    ]
                , Html.div [ class "av-desk-read is-doc", id paneId, A.tabindex -1 ]
                    [ Html.div [ class "av-md av-desk-doc", A.attribute "inert" "" ]
                        ((case skill.description of
                            Just description ->
                                -- What it is for, first; its words are
                                -- marked as the text's are, by the page.
                                [ Html.p [ class "av-desk-lead", id "av-desk-lead" ] [ Html.text description ] ]

                            Nothing ->
                                []
                         )
                            ++ Markdown.view skill.body
                        )
                    ]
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
        , Html.p [] [ Html.text "One search of the docs, the threads, every message in them, and the skills. A few words are enough." ]
        , Html.dl []
            (row "\"crop box\"" "the words together, in that order"
                ++ row "-draft" "without this word"
                ++ row "from:name" "what one person wrote (from:agent, from:deployer)"
                ++ row "in:docs" "docs alone (in:threads, in:skills)"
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
