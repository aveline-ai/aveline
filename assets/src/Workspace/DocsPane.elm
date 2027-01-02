module Workspace.DocsPane exposing
    ( By
    , Context
    , Doc
    , Draft
    , History
    , Item
    , Model
    , Msg(..)
    , Page
    , Pinned
    , Tag
    , Thing(..)
    , boardShown
    , columnView
    , detailOpen
    , detailView
    , docChanged
    , editing
    , heard
    , init
    , itemDecoder
    , looked
    , lost
    , pinHeard
    , pinRefused
    , pressDecoder
    , searchQuery
    , show
    , unsaved
    , update
    )

{-| Docs (`<pageBase>/docs`; docs/client.md, "Docs"): this app's own
notes, written by people and agents alike, every save a version with the
reason for it.

The column: its title is the menu of saved views (`Workspace.DocsMenus`),
beside the one New button; under it, over the list and never scrolled
away, the way to the Search Desk, Filter (a menu of tags) and what is on; then the list
(All docs leads with the reader's own pinned docs, then the orientation,
"Agents read this first"). Filter's Manage
tags puts the tags by scope in its place. What filters the list is the
model's (`viewSlug`, `filter`), never read off the address: a doc
opened from a view keeps it. The detail: a doc read like a
README (the title, its tags, the version, who and when, a link to its
history and the latest version's why under it); an old version, read
only, with Restore; the history, each version's why its main line; the
editor (the title, the tags, a textarea beside a preview drawn by the
same renderer, side by side from 1024px and as Write | Preview tabs
under it, the why required beside Save); a tag's form.

Every text is drawn as text (`Workspace.Markdown`), never as HTML. A
draft is kept while the page is up (leaving the editor and coming back
finds it) and on the device (`Workspace.DocDraft`: a reload finds it
too, said in a line with Discard draft), and while one has unsaved words
the page asks the browser to warn before the tab closes
(`Context.guard`). A write elsewhere is said
on the lobby: an open doc then says a newer version exists, and nothing
moves under the reader.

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
import Ui.Person as Person
import Ui.Pin as Pin
import Ui.TextArea as TextArea
import Url
import Workspace.Actor as Actor
import Workspace.Config exposing (Config)
import Workspace.DocDraft as DocDraft
import Workspace.DocsMenus as Menus exposing (Menu(..))
import Workspace.Follow as Follow
import Workspace.Http as Api
import Workspace.Icon as Icon
import Workspace.Markdown as Markdown
import Workspace.Pins as Pins exposing (Pins)
import Workspace.QueriesPane as Q
import Workspace.Route as Route exposing (DocsAt(..))
import Workspace.TagFilter as TagFilter exposing (Key(..), Tally, scope, scopes)
import Workspace.Text as Text
import Workspace.Time as WTime
import Workspace.Views as V



-- TYPES


{-| What the page tells the pane: where things are, the time, and three
of its ports (the focus; the unsaved-words guard; the focus kept).
-}
type alias Context =
    { config : Config
    , now : Int
    , focus : String -> Cmd Msg
    , guard : Bool -> Cmd Msg

    -- The device's own keeping (a doc's draft): written, and asked back.
    , stash : { key : String, value : String } -> Cmd Msg
    , unstash : String -> Cmd Msg

    -- Rows are about to change places: the focus stays on what it is on.
    , keep : Cmd Msg

    -- Whether the reader sees this pane: the tab shows, and it is open.
    , seen : Bool

    -- The people, as the page knows them
    , faces : Person.Faces
    }


{-| Who wrote a version (`Workspace.Actor.Writer`): a person and their
role then, an agent and for whom, or Aveline (the starter orientation).
-}
type alias By =
    Actor.Writer


type alias Item =
    { slug : String
    , title : String
    , tags : List String
    , version : Int
    , orientation : Bool
    , by : By
    , atMs : Int
    }


type alias Doc =
    { slug : String
    , title : String
    , body : String
    , tags : List String
    , version : Int
    , latest : Int
    , orientation : Bool
    , deleted : Bool
    , why : String
    , by : By
    , atMs : Int

    -- The questions it answers; where it is mentioned (its current
    -- version's read, people's: threads and releases, newest first).
    , questions : List String
    , mentions : List Mention

    -- The docs, views and queries its text references, as they are now.
    , links : List ( String, String, String )

    -- Whether the reader pinned it, when the answer says.
    , pinned : Maybe (Pins.Read Bool)
    }


{-| Where a doc is mentioned: a thread (its id and title) or a release
(its version).
-}
type alias Mention =
    { kind : String, id : Int, label : String }


{-| An answer to the list: its rows, where the next page starts, the docs
the reader pinned, in order, and how many
there are (both a first page's alone), and the view they are the docs of,
as it is now.
-}
type alias Page =
    { docs : List Item, more : Maybe String, pins : Maybe (Pins.Read (List Item)), tally : Maybe Tally, view : Maybe V.View }


type alias Version =
    { version : Int, deleted : Bool, why : String, by : By, atMs : Int }


type alias History =
    { slug : String
    , title : String
    , latest : Int
    , versions : List Version
    , more : Maybe Int
    , deleted : Bool
    , pinned : Maybe (Pins.Read Bool)
    }


{-| What the reader pins here.
-}
type Thing
    = ADoc
    | AView


{-| A pin as the server says it, answering a press or to another tab; its
row, when it is a doc's and pinned.
-}
type alias Pinned =
    { thing : Thing, slug : String, pinned : Bool, doc : Maybe Item }


{-| A tag; `position` its place within its scope (none: by name).
-}
type alias Tag =
    { slug : String, description : String, color : String, position : Maybe Int, count : Int }


type Load a
    = Waiting
    | Got a
    | Failed String


{-| An editor's words: a new doc's (`slug` Nothing) or one doc's from
version `base`.
-}
type alias Draft =
    { slug : Maybe String
    , base : Int
    , title : String
    , body : String
    , tags : List String

    -- The questions it answers, one a line.
    , questions : String
    , why : String
    , preview : Bool
    , busy : Bool
    , error : Maybe String
    , changed : Bool

    -- A draft from before (read back from the device, or left by Close):
    -- said over the editor, with Discard draft; when it was last written
    -- (ms; 0: not known), and whether its person has typed in it here.
    , restored : Bool
    , keptAt : Int
    , touched : Bool

    -- The draft just discarded, while the editor stays open: Undo puts
    -- it back.
    , discarded : Maybe DocDraft.Kept

    -- The words a save on its way was sent with.
    , sent : Maybe DocDraft.Kept

    -- The device did not keep the last words written (storage full or
    -- blocked, or nobody known to keep them for): the page's guard is
    -- for these alone, and the line says so.
    , unkept : Bool
    , refused : Bool
    }


type alias TagForm =
    { original : Maybe Tag
    , slug : String
    , description : String
    , color : String
    , position : String
    , busy : Bool
    , error : Maybe String
    , deleting : Bool
    }


type alias Prompt =
    { why : String, busy : Bool, error : Maybe String }


type alias Model =
    { at : DocsAt

    -- The tags on, over the view's own.
    , filter : List String
    , asked : Int

    -- Written to since it was asked for, with a board up in its place.
    , old : Bool

    -- How many docs there are, as the rows shown were answered; whether a
    -- change to the filter is still being asked (the rows are the last ones).
    , tally : Maybe Tally
    , settling : Bool
    , menu : Menu
    , list : Load (List Item)

    -- The reader's own pins; whether the rows shown are All docs', with
    -- nothing on, which the pinned lead.
    , pins : Pins Item
    , viewPins : Pins ()
    , led : Bool
    , more : Maybe String
    , loadingMore : Bool
    , tags : Load (List Tag)
    , doc : Load Doc
    , docKey : Maybe ( String, Maybe Int )
    , history : Load History
    , newer : Maybe ( String, Int )
    , drafts : Dict String Draft

    -- Drafts the device answered with before their editor was ready (a
    -- doc still being read).
    , keptBack : Dict String DocDraft.Kept

    -- The docs whose draft the device has answered for: nothing is
    -- written for a doc before that, so a key typed in the frame before
    -- the answer never overwrites a draft not yet read.
    , answered : Set String
    , deleting : Maybe Prompt
    , acting : Bool
    , actError : Maybe String
    , tagForm : Maybe TagForm
    , queries : Q.Model
    , views : V.Model

    -- The view the list shows (none: every doc) and how its address last
    -- showed it; whether the server knows no such view.
    , viewSlug : Maybe String
    , viewLayout : Maybe Bool
    , viewGone : Bool

    -- The list was refused for what it asks: asked again, it is again.
    , refused : Bool
    }


type Msg
    = GotList Int Bool (Result Api.Error Page)
    | GotTags (Result Api.Error (List Tag))
    | GotDoc ( String, Maybe Int ) (Result Api.Error Doc)
    | GotHistory String (Result Api.Error History)
    | Filter String
    | Unfilter String
    | ClearFilter
    | OpenViews
    | OpenFilter Bool
    | CloseMenu Bool
    | MenuKey Key
    | ButtonKey Key
    | PickView Menus.Choice
    | FindTag String
    | SaveAsView
    | Idle
    | More
    | Retry
    | ReadNewer
    | DraftTitle String
    | DraftBody String
    | DraftWhy String
    | DraftTag String
    | DraftQuestions String
    | DraftPreview Bool
    | Save
    | Saved String (Result Api.Error Doc)
    | Discard
    | Kept String (Maybe String)
    | KeptGone String
    | Wrote String Bool
    | DiscardDraft
    | UndoDiscard
    | KeepOnLatest
    | AskDelete
    | DeleteWhy String
    | CancelDelete
    | Delete
    | Undelete
    | Restore Int
    | Acted (Result Api.Error Doc)
    | PickTag Tag
    | NewTag
    | TagSlug String
    | TagDescription String
    | TagColor String
    | TagPosition String
    | SaveTag
    | TagSaved (Result Api.Error Tag)
    | AskDeleteTag Bool
    | CloseTag
    | QueriesMsg Q.Msg
    | ViewsMsg V.Msg
    | Pin Thing String Bool String
    | PinSaid Thing String Bool (Result Api.Error Pinned)
    | DeleteTag
    | TagDeleted (Result Api.Error ())


colors : List String
colors =
    [ "grey", "blue", "green", "amber", "red", "pink", "violet", "ink" ]



-- INIT AND ADDRESSES


init : Context -> DocsAt -> ( Model, Cmd Msg )
init ctx at =
    let
        views =
            V.init { config = ctx.config, now = ctx.now, seen = ctx.seen, pins = 0 }

        model =
            { at = DocList
            , filter = []
            , asked = 0
            , old = False
            , tally = Nothing
            , settling = False
            , menu = Closed
            , list = Waiting
            , pins = Pins.start
            , viewPins = Pins.start
            , led = False
            , more = Nothing
            , loadingMore = False
            , tags = Waiting
            , doc = Waiting
            , docKey = Nothing
            , history = Waiting
            , newer = Nothing
            , drafts = Dict.empty
            , keptBack = Dict.empty
            , answered = Set.empty
            , deleting = Nothing
            , acting = False
            , actError = Nothing
            , tagForm = Nothing
            , queries = Q.init
            , views = Tuple.first views
            , viewSlug = Nothing
            , viewLayout = Nothing
            , viewGone = False
            , refused = False
            }

        ( shown, cmd ) =
            show ctx at model
    in
    ( shown
    , Cmd.batch
        [ if shown.asked == 0 then
            fetchList ctx shown False

          else
            -- A view's address asked for its own list.
            Cmd.none
        , fetchTags ctx
        , cmd
        , Cmd.map ViewsMsg (Tuple.second views)
        ]
    )


{-| Another docs address while the pane is up: the list and the drafts
stay, and an open menu closes. An address that names a view, or All docs,
is what the list shows from then on; a change of it starts clean, with no
tag and no search left from the last (so it shows what the menu counted).
Every other address leaves what filters the list alone.
-}
show : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
show ctx at model00 =
    let
        ( wanted, layout ) =
            case at of
                DocView slug as_ ->
                    ( Just slug, as_ )

                DocList ->
                    ( Nothing, Nothing )

                _ ->
                    ( model00.viewSlug, model00.viewLayout )

        ( viewed, viewCmd ) =
            V.show (vctx ctx model00) at model00.views

        kept =
            { model00 | views = viewed, menu = Closed, viewLayout = layout }

        ( model0, listCmd ) =
            if wanted == model00.viewSlug then
                if kept.old && not (boardShown { kept | at = at }) then
                    -- The list comes back from behind a board.
                    refetch ctx kept

                else
                    ( kept, Cmd.none )

            else
                refetch ctx
                    { kept
                        | viewSlug = wanted
                        , viewGone = False
                        , filter = []
                        , list = Waiting
                        , more = Nothing
                        , tally = Nothing
                    }

        ( done, cmd ) =
            showRoute ctx at model0
    in
    ( done
    , Cmd.batch
        [ cmd
        , listCmd
        , Cmd.map ViewsMsg viewCmd
        , if V.behind model00.views viewed then
            fetchTags ctx

          else
            Cmd.none
        ]
    )


{-| The list asked again from its top, for what filters it now; an answer
to an older ask is dropped. One that failed waits again.
-}
refetch : Context -> Model -> ( Model, Cmd Msg )
refetch ctx model =
    let
        waiting =
            case model.list of
                Failed _ ->
                    Waiting

                Waiting ->
                    Waiting

                Got _ ->
                    model.list

        next =
            { model | asked = model.asked + 1, old = False, loadingMore = False, list = waiting }
    in
    ( next, fetchList ctx next False )


{-| What the rail shows, as an address: a way back to it.
-}
railAt : Model -> DocsAt
railAt model =
    case model.viewSlug of
        Just slug ->
            DocView slug model.viewLayout

        Nothing ->
            DocList


vctx : Context -> Model -> V.Context
vctx ctx model =
    { config = ctx.config, now = ctx.now, seen = ctx.seen, pins = Pins.now model.viewPins }


showRoute : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
showRoute ctx at model0 =
    if Q.onQueries at then
        let
            ( queries, cmd ) =
                Q.show (qctx ctx) at model0.queries
        in
        ( { model0 | at = at, queries = queries }, Cmd.map QueriesMsg cmd )

    else
        showDocs ctx at model0


qctx : Context -> Q.Context
qctx ctx =
    { config = ctx.config, now = ctx.now }


{-| A chart block where a doc or its preview has one.
-}
chartOf : Context -> Model -> String -> Html Msg
chartOf ctx model =
    Q.chart (qctx ctx) model.queries QueriesMsg


showDocs : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
showDocs ctx at model0 =
    let
        model =
            -- (Another address: a draft discarded is past its Undo.)
            { model0 | at = at, deleting = Nothing, actError = Nothing, drafts = Dict.map (\_ d -> { d | discarded = Nothing }) model0.drafts }

        doc key =
            if model.docKey == Just key then
                ( model, Cmd.none )

            else
                ( { model | doc = Waiting, docKey = Just key, newer = Nothing }, fetchDoc ctx model key )
    in
    case at of
        DocNew ->
            ( { model
                | drafts =
                    if Dict.member "" model.drafts then
                        model.drafts

                    else
                        Dict.insert "" (blank Nothing 0 "" "" []) model.drafts
                , answered = asking "" model
              }
            , Cmd.batch [ ctx.focus "av-doc-title-input", askKept ctx model "" ]
            )

        DocPage slug ->
            -- (The device is asked too: Edit says when a draft is kept.)
            doc ( slug, Nothing ) |> (\( m, c ) -> ( { m | answered = asking slug m }, Cmd.batch [ c, askKept ctx m slug ] ))

        DocVersion slug n ->
            doc ( slug, Just n )

        DocEdit slug ->
            -- The latest is read again, so a draft begun now starts from it.
            ( { model | doc = Waiting, docKey = Just ( slug, Nothing ), newer = Nothing, answered = asking slug model }
            , Cmd.batch [ fetchDoc ctx model ( slug, Nothing ), askKept ctx model slug ]
            )

        DocHistory slug ->
            ( { model | history = Waiting }, fetchHistory ctx model slug )

        DocTags ->
            ( model, Cmd.none )

        DocList ->
            ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


blank : Maybe String -> Int -> String -> String -> List String -> Draft
blank slug base t body tags =
    { slug = slug, base = base, title = t, body = body, tags = tags, questions = "", why = "", preview = False, busy = False, error = Nothing, changed = False, restored = False, keptAt = 0, touched = False, discarded = Nothing, sent = Nothing, unkept = False, refused = False }


{-| The device is asked for a doc's draft when its editor opens with no
words of this visit's in it.
-}
askKept : Context -> Model -> String -> Cmd Msg
askKept ctx model doc =
    if Dict.member doc model.drafts then
        Cmd.none

    else
        DocDraft.key ctx.config doc |> Maybe.map ctx.unstash |> Maybe.withDefault Cmd.none


{-| The device is being asked again for a doc (`askKept`): until it
answers nothing is written for that doc.
-}
asking : String -> Model -> Set String
asking doc model =
    if Dict.member doc model.drafts then
        model.answered

    else
        Set.remove doc model.answered


{-| A draft's words, as the device keeps them.
-}
keptOf : Draft -> DocDraft.Kept
keptOf d =
    { base = d.base, title = d.title, body = d.body, questions = d.questions, why = d.why, tags = d.tags, at = d.keptAt }


{-| The device told of a draft after its person's act (never otherwise),
and never before it has answered for that doc.
-}
keep : Context -> Model -> String -> Draft -> Cmd Msg
keep ctx model doc d =
    case ( Set.member doc model.answered, DocDraft.key ctx.config doc ) of
        ( True, Just key ) ->
            ctx.stash { key = key, value = DocDraft.value { changed = d.changed } (keptOf { d | keptAt = ctx.now }) }

        _ ->
            Cmd.none


forget : Context -> String -> Cmd Msg
forget ctx doc =
    DocDraft.key ctx.config doc |> Maybe.map (\key -> ctx.stash { key = key, value = "" }) |> Maybe.withDefault Cmd.none


{-| What a doc's editor opens with when nothing is kept: the saved doc's
words (a new doc's: nothing).
-}
savedDraft : Model -> String -> Maybe Draft
savedDraft model doc =
    case ( doc, model.doc ) of
        ( "", _ ) ->
            Just (blank Nothing 0 "" "" [])

        ( _, Got d ) ->
            if d.slug == doc then
                Just (blank (Just doc) d.version d.title d.body d.tags |> (\b -> { b | questions = String.join "\n" d.questions }))

            else
                Nothing

        _ ->
            Nothing


{-| A draft's words put into an editor's.
-}
worded : DocDraft.Kept -> Draft -> Draft
worded k d =
    { d | base = k.base, title = k.title, body = k.body, questions = k.questions, why = k.why, tags = k.tags, keptAt = k.at, changed = True, restored = True, discarded = Nothing }


{-| A draft the device answered with goes into its editor once that is
there: the words, and the version they began from, so a doc that moved
on since is refused by the save as it always was. An editor its person
has typed nothing in takes them as they are (`DocDraft.takes`); one typed
in before the answer (a frame, on a new doc) keeps both, joined
(`DocDraft.joined`), and only then is anything written.
-}
settleKept : Context -> String -> Model -> ( Model, Cmd Msg )
settleKept ctx doc model =
    case ( Dict.get doc model.keptBack, Dict.get doc model.drafts ) of
        ( Just k, Just d ) ->
            let
                rest =
                    { model | keptBack = Dict.remove doc model.keptBack }
            in
            if DocDraft.takes { changed = d.changed, why = d.why } then
                ( { rest | drafts = Dict.insert doc (worded k d) model.drafts }, Cmd.none )

            else
                let
                    both =
                        worded (DocDraft.joined { blank = savedDraft model doc |> Maybe.map keptOf |> Maybe.withDefault (keptOf (blank Nothing 0 "" "" [])), typed = keptOf d, kept = k }) d
                            |> (\j -> { j | touched = True })
                in
                ( { rest | drafts = Dict.insert doc both model.drafts }, keep ctx rest doc both )

        _ ->
            ( model, Cmd.none )


draftKey : DocsAt -> Maybe String
draftKey at =
    case at of
        DocNew ->
            Just ""

        DocEdit slug ->
            Just slug

        _ ->
            Nothing


{-| Whether a draft holds words of its person's.
-}
worded_ : Draft -> Bool
worded_ d =
    d.changed || String.trim d.why /= ""


{-| Whether the guard's state changed: the page is told only then.
-}
guardFor : Context -> Model -> Model -> Cmd Msg
guardFor ctx before after =
    if unsaved before == unsaved after then
        Cmd.none

    else
        ctx.guard (unsaved after)


{-| Whether any draft has words the device did not keep (it keeps a
draft's words as they are typed, so leaving loses nothing: the browser is
asked to warn only when it could not), or a move on a board no answer yet
(the page's guard).
-}
unsaved : Model -> Bool
unsaved model =
    V.moving model.views || (Dict.values model.drafts |> List.any (\d -> d.unkept && worded_ d))


{-| The editor is open (a doc's or a new one's): it takes the page's
whole width.
-}
editing : Model -> Bool
editing model =
    draftKey model.at /= Nothing || boardShown model


boardShown : Model -> Bool
boardShown model =
    case model.at of
        DocView slug layout ->
            V.isBoard model.views slug layout

        _ ->
            False


{-| On a phone the detail replaces the list: a doc, its history, an
editor, or a tag picked.
-}
detailOpen : Model -> Bool
detailOpen model =
    case model.at of
        DocList ->
            False

        DocTags ->
            model.tagForm /= Nothing

        DocView _ _ ->
            boardShown model

        other ->
            if Q.onQueries other then
                Q.detailOpen model.queries

            else
                True



-- HTTP


fetchList : Context -> Model -> Bool -> Cmd Msg
fetchList ctx model more =
    let
        q =
            [ if model.filter == [] then
                Nothing

              else
                Just ("tag=" ++ percent (String.join "," model.filter))
            , Maybe.map (\v -> "view=" ++ v) model.viewSlug
            , if more then
                Maybe.map
                    (\c ->
                        if model.viewSlug == Nothing then
                            "before=" ++ c

                        else
                            "offset=" ++ c
                    )
                    model.more

              else
                Just "counts=1"
            ]
                |> List.filterMap identity
                |> String.join "&"
    in
    Api.get ctx.config
        (ctx.config.apiBase
            ++ "/docs"
            ++ (if q == "" then
                    ""

                else
                    "?" ++ q
               )
        )
        (D.map5 Page
            (D.field "docs" (D.list itemDecoder))
            (D.field "more" (D.nullable D.string))
            (TagFilter.optional "pins" (D.list itemDecoder |> D.map (Pins.Read (Pins.now model.pins))))
            TagFilter.tallyDecoder
            (TagFilter.optional "view" V.viewDecoder)
        )
        (GotList model.asked more)


percent : String -> String
percent =
    String.toList
        >> List.map
            (\c ->
                if Char.isAlphaNum c || c == '-' || c == '_' || c == '.' then
                    String.fromChar c

                else if c == ' ' then
                    "%20"

                else if c == ':' then
                    "%3A"

                else if c == ',' then
                    "%2C"

                else
                    encodeChar c
            )
        >> String.concat


encodeChar : Char -> String
encodeChar c =
    -- Anything else goes as its UTF-8 bytes; Elm has no encoder for a
    -- query, so the few the docs need are done here.
    let
        code =
            Char.toCode c

        byte n =
            "%" ++ hex2 n

        hex2 n =
            String.fromList [ hexDigit (n // 16), hexDigit (modBy 16 n) ]

        hexDigit n =
            String.toList "0123456789ABCDEF" |> List.drop n |> List.head |> Maybe.withDefault '0'
    in
    if code < 0x80 then
        byte code

    else if code < 0x0800 then
        byte (0xC0 + code // 64) ++ byte (0x80 + modBy 64 code)

    else if code < 0x00010000 then
        byte (0xE0 + code // 4096) ++ byte (0x80 + modBy 64 (code // 64)) ++ byte (0x80 + modBy 64 code)

    else
        byte (0xF0 + code // 262144) ++ byte (0x80 + modBy 64 (code // 4096)) ++ byte (0x80 + modBy 64 (code // 64)) ++ byte (0x80 + modBy 64 code)


fetchTags : Context -> Cmd Msg
fetchTags ctx =
    Api.get ctx.config (ctx.config.apiBase ++ "/doc-tags") (D.field "tags" (D.list tagDecoder)) GotTags


fetchDoc : Context -> Model -> ( String, Maybe Int ) -> Cmd Msg
fetchDoc ctx model ( slug, v ) =
    Api.get ctx.config
        (ctx.config.apiBase
            ++ "/docs/"
            ++ slug
            ++ (case v of
                    Just n ->
                        "?v=" ++ String.fromInt n

                    Nothing ->
                        ""
               )
        )
        (D.field "doc" (docDecoder (Pins.now model.pins)))
        (GotDoc ( slug, v ))


fetchHistory : Context -> Model -> String -> Cmd Msg
fetchHistory ctx model slug =
    Api.get ctx.config (ctx.config.apiBase ++ "/docs/" ++ slug ++ "/history") (historyDecoder (Pins.now model.pins)) (GotHistory slug)


byDecoder : D.Decoder By
byDecoder =
    Actor.writerDecoder


{-| A row of the list, as the server answers it (exposed for the tests:
an answer from a server before 0.14.2 must still decode).
-}
itemDecoder : D.Decoder Item
itemDecoder =
    D.map7 Item
        (D.field "slug" D.string)
        (D.field "title" D.string)
        (D.field "tags" (D.list D.string))
        (D.field "version" D.int)
        (D.field "orientation" D.bool)
        (D.field "by" byDecoder)
        (D.field "at_ms" D.int)


{-| A doc; `at`: the changes of pins known as it is asked for (`Pins.now`).
-}
docDecoder : Int -> D.Decoder Doc
docDecoder at =
    D.map8 Doc
        (D.field "slug" D.string)
        (D.field "title" D.string)
        (D.field "body" D.string)
        (D.field "tags" (D.list D.string))
        (D.field "version" D.int)
        (D.field "latest" D.int)
        (D.field "orientation" D.bool)
        (D.field "deleted" D.bool)
        |> D.andThen
            (\d ->
                D.map5 d
                    (D.field "why" D.string)
                    (D.field "by" byDecoder)
                    (D.field "at_ms" D.int)
                    (D.oneOf [ D.field "questions" (D.list D.string), D.succeed [] ])
                    (D.oneOf [ D.field "mentions" (D.list mentionDecoder), D.succeed [] ])
                    |> D.andThen
                        (\withMentions ->
                            D.map2 withMentions
                                (D.oneOf
                                    [ D.field "links" (D.list (D.map3 (\k key t -> ( k, key, t )) (D.field "kind" D.string) (D.field "key" D.string) (D.field "title" D.string)))
                                    , D.succeed []
                                    ]
                                )
                                (TagFilter.optional "pinned" (D.map (Pins.Read at) D.bool))
                        )
            )


mentionDecoder : D.Decoder Mention
mentionDecoder =
    D.field "kind" D.string
        |> D.andThen
            (\kind ->
                if kind == "release" then
                    D.map (\v -> { kind = kind, id = 0, label = v }) (D.field "version" D.string)

                else
                    D.map2 (\i t -> { kind = kind, id = i, label = t }) (D.field "id" D.int) (D.field "title" D.string)
            )


historyDecoder : Int -> D.Decoder History
historyDecoder at =
    D.map7 History
        (D.at [ "doc", "slug" ] D.string)
        (D.at [ "doc", "title" ] D.string)
        (D.at [ "doc", "latest" ] D.int)
        (D.field "versions"
            (D.list
                (D.map5 Version
                    (D.field "version" D.int)
                    (D.field "deleted" D.bool)
                    (D.field "why" D.string)
                    (D.field "by" byDecoder)
                    (D.field "at_ms" D.int)
                )
            )
        )
        (D.field "more" (D.nullable D.int))
        (TagFilter.optional "deleted" D.bool |> D.field "doc" |> D.map ((==) (Just True)))
        (TagFilter.optional "pinned" (D.map (Pins.Read at) D.bool) |> D.field "doc")


{-| A pin pressed, as its door answers it and the lobby says it.
-}
pressDecoder : D.Decoder Pinned
pressDecoder =
    D.map4 Pinned
        (D.field "kind" D.string
            |> D.map
                (\kind ->
                    if kind == "view" then
                        AView

                    else
                        ADoc
                )
        )
        (D.field "slug" D.string)
        (D.field "pinned" D.bool)
        (D.field "doc" (D.nullable itemDecoder))


tagDecoder : D.Decoder Tag
tagDecoder =
    D.map5 Tag
        (D.field "slug" D.string)
        (D.field "description" D.string)
        (D.field "color" D.string)
        (D.oneOf [ D.field "position" (D.nullable D.int), D.succeed Nothing ])
        (D.field "count" D.int)



-- UPDATE


{-| The pane's step; a `Just path` asks the page to go there.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update ctx msg model =
    let
        go at =
            Just (Route.toPath ctx.config.pageBase (Route.Docs at))

        withDraft f =
            case draftKey model.at of
                Just key ->
                    case Dict.get key model.drafts of
                        Just d ->
                            let
                                next =
                                    f d

                                drafts =
                                    Dict.insert key next model.drafts
                            in
                            if keptOf next /= keptOf d then
                                -- The person's own input: the device keeps
                                -- it (with nobody known to keep it for, it
                                -- cannot), and a draft just discarded is
                                -- past its Undo.
                                let
                                    after =
                                        { model | drafts = Dict.insert key { next | touched = True, discarded = Nothing, unkept = d.unkept || DocDraft.key ctx.config key == Nothing } model.drafts }
                                in
                                ( after, Cmd.batch [ guardFor ctx model after, keep ctx model key next ], Nothing )

                            else
                                ( { model | drafts = drafts }, Cmd.none, Nothing )

                        Nothing ->
                            ( model, Cmd.none, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        typed d =
            { d | changed = True, error = Nothing }
    in
    case msg of
        GotList asked more result ->
            if asked /= model.asked then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok found ->
                        -- An older page of a view that has changed since is
                        -- of other docs than the rows over it.
                        told ctx
                            more
                            found.view
                            model
                            { model
                                | pins =
                                    found.pins
                                        |> Maybe.map (\pins -> Pins.came { at = pins.at, found = List.map (\i -> ( i.slug, Just i )) pins.found } model.pins)
                                        |> Maybe.withDefault model.pins
                                , led = model.viewSlug == Nothing && model.filter == []
                                , tally =
                                    if more then
                                        model.tally

                                    else
                                        found.tally
                                , list =
                                    case ( more, model.list ) of
                                        ( True, Got old ) ->
                                            Got (old ++ found.docs)

                                        _ ->
                                            Got found.docs
                                , more = found.more
                                , loadingMore = False
                                , settling = False
                                , viewGone = False
                            }

                    Err e ->
                        ( { model
                            | list = Failed (Api.errorMessage e)
                            , loadingMore = False
                            , settling = False
                            , tally = Nothing
                            , more = Nothing
                            , viewGone = model.viewSlug /= Nothing && Api.errorCode e == "not_found"
                            , refused = Api.errorCode e == "validation_failed"
                          }
                        , Cmd.none
                        , Nothing
                        )

        GotTags result ->
            ( { model
                | tags =
                    case result of
                        Ok t ->
                            Got t

                        Err e ->
                            case model.tags of
                                Got t ->
                                    -- The ones we have stay.
                                    Got t

                                _ ->
                                    Failed (Api.errorMessage e)
              }
            , Cmd.none
            , Nothing
            )

        GotDoc key result ->
            if model.docKey /= Just key then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok d ->
                        let
                            drafts =
                                case model.at of
                                    DocEdit slug ->
                                        if slug == d.slug && not (Dict.get slug model.drafts |> Maybe.map (\had -> worded_ had || had.discarded /= Nothing || had.busy) |> Maybe.withDefault False) then
                                            -- No editor yet, or one nothing
                                            -- was typed in: it is the doc as
                                            -- it is now (read again after a
                                            -- save elsewhere, it follows).
                                            Dict.insert slug (blank (Just slug) d.version d.title d.body d.tags |> (\b -> { b | questions = String.join "\n" d.questions, preview = Dict.get slug model.drafts |> Maybe.map .preview |> Maybe.withDefault False })) model.drafts

                                        else
                                            -- (A refused save's re-read: the
                                            -- line is brought into view below.)
                                            Dict.update slug (Maybe.map (\had -> { had | refused = False })) model.drafts

                                    _ ->
                                        model.drafts
                        in
                        settleKept ctx
                            d.slug
                            ({ model
                                | doc = Got d
                                , drafts = drafts

                                -- (The newer version it was told of is
                                -- the one now read: nothing more to say.)
                                , newer =
                                    case model.newer of
                                        Just ( slug, v ) ->
                                            if slug == d.slug && d.latest >= v then
                                                Nothing

                                            else
                                                model.newer

                                        Nothing ->
                                            Nothing
                             }
                                |> pinSaid d.slug d.pinned
                            )
                            |> (\( m, c ) ->
                                    ( m
                                    , if Dict.get d.slug model.drafts |> Maybe.map .refused |> Maybe.withDefault False then
                                        Cmd.batch [ c, ctx.focus "av-doc-draft-onto" ]

                                      else
                                        c
                                    , Nothing
                                    )
                               )

                    Err e ->
                        ( { model
                            | doc =
                                Failed
                                    (if Api.errorCode e == "not_found" then
                                        "No doc at this address."

                                     else
                                        Api.errorMessage e
                                    )
                          }
                        , Cmd.none
                        , Nothing
                        )

        GotHistory slug result ->
            if Route.docSlug model.at /= Just slug then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok h ->
                        ( { model | history = Got h } |> pinSaid h.slug h.pinned, Cmd.none, Nothing )

                    Err e ->
                        ( { model | history = Failed (Api.errorMessage e) }, Cmd.none, Nothing )

        Filter tag ->
            if TagFilter.full model.filter && not (List.member tag model.filter) then
                ( model, Cmd.none, Nothing )

            else
                filtered ctx (TagFilter.toggle tag model.filter) model

        Unfilter tag ->
            filtered ctx (List.filter ((/=) tag) model.filter) model
                |> alongside (ctx.focus "av-filter")

        ClearFilter ->
            cleared ctx model
                |> alongside
                    (ctx.focus
                        (case model.menu of
                            FilterOpen _ ->
                                "av-tagpick"

                            ViewsOpen _ ->
                                "av-filter"

                            Closed ->
                                "av-filter"
                        )
                    )

        OpenViews ->
            let
                rows =
                    choices model

                at =
                    { at = placeOf .current rows, pin = False }
            in
            -- The views and their counts are asked again: they may be old.
            ( { model | menu = ViewsOpen at }
            , Cmd.batch [ focusRow ctx rows at, Cmd.map ViewsMsg (V.refresh (vctx ctx model)) ]
            , Nothing
            )

        OpenFilter byTouch ->
            -- The tags are asked again: one may have been made elsewhere.
            ( { model | menu = FilterOpen { find = "", at = Nothing, pinned = model.filter } }
            , Cmd.batch
                [ ctx.focus
                    (if byTouch then
                        "av-tagpick"

                     else
                        "av-tag-find"
                    )
                , fetchTags ctx
                ]
            , Nothing
            )

        CloseMenu back ->
            ( { model | menu = Closed }
            , if back then
                ctx.focus (menuButton model.menu)

              else
                Cmd.none
            , Nothing
            )

        FindTag words ->
            case model.menu of
                FilterOpen picker ->
                    ( { model
                        | menu =
                            FilterOpen
                                { picker
                                    | find = words
                                    , at =
                                        if String.trim words == "" then
                                            Nothing

                                        else
                                            Just 0
                                }
                      }
                    , Cmd.none
                    , Nothing
                    )

                ViewsOpen _ ->
                    ( model, Cmd.none, Nothing )

                Closed ->
                    ( model, Cmd.none, Nothing )

        ButtonKey key ->
            -- A key on the views' button itself (`Menus.onButtonKey`): an
            -- arrow opens the menu, and a key pressed after the menu
            -- opened and before the focus was in it does what it would
            -- there: it is not lost.
            case model.menu of
                ViewsOpen at ->
                    viewsKey ctx key at model

                FilterOpen _ ->
                    ( model, Cmd.none, Nothing )

                Closed ->
                    if Menus.opens key then
                        update ctx OpenViews model

                    else
                        ( model, Cmd.none, Nothing )

        MenuKey key ->
            case model.menu of
                ViewsOpen at ->
                    viewsKey ctx key at model

                FilterOpen picker ->
                    filterKey ctx key picker model

                Closed ->
                    ( model, Cmd.none, Nothing )

        PickView choice ->
            let
                closed =
                    { model | menu = Closed }

                -- The row goes with the menu: back to its button, or on to
                -- the form it opens.
                focus =
                    ctx.focus
                        (if choice.act then
                            "av-view-name"

                         else
                            "av-views-button"
                        )
            in
            -- The one shown already: its own docs again, nothing on top,
            -- and asked again when they did not come.
            -- (Any other is its address's, `show`.)
            if choice.current && model.filter /= [] then
                cleared ctx closed |> alongside focus

            else if choice.current && failed model then
                again ctx closed |> alongside focus

            else
                ( closed, focus, Nothing )

        SaveAsView ->
            case TagFilter.both (viewTags model) model.filter of
                Just tags ->
                    ( { model | views = V.saveAs (viewShown model) tags model.views }
                    , ctx.focus "av-view-name"
                    , go ViewNew
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Idle ->
            ( model, Cmd.none, Nothing )

        More ->
            if model.more == Nothing || model.loadingMore || model.settling then
                ( model, Cmd.none, Nothing )

            else
                ( { model | loadingMore = True }, fetchList ctx model True, Nothing )

        Retry ->
            again ctx model |> alongside (ctx.focus "av-filter")

        ReadNewer ->
            case model.docKey of
                Just ( slug, _ ) ->
                    ( { model | doc = Waiting, docKey = Just ( slug, Nothing ), newer = Nothing }
                    , fetchDoc ctx model ( slug, Nothing )
                    , case model.at of
                        DocVersion _ _ ->
                            go (DocPage slug)

                        _ ->
                            Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        DraftTitle t ->
            withDraft (\d -> typed { d | title = t })

        DraftBody b ->
            withDraft (\d -> typed { d | body = b })

        DraftWhy w ->
            withDraft (\d -> { d | why = w, error = Nothing })

        DraftQuestions text ->
            withDraft (\d -> { d | questions = text, changed = True })

        DraftTag tag ->
            withDraft
                (\d ->
                    typed
                        { d
                            | tags = TagFilter.wear tag d.tags
                        }
                )

        DraftPreview on ->
            withDraft (\d -> { d | preview = on })

        Save ->
            case draftKey model.at |> Maybe.andThen (\k -> Dict.get k model.drafts |> Maybe.map (Tuple.pair k)) of
                Just ( key, d ) ->
                    if d.busy then
                        ( model, Cmd.none, Nothing )

                    else if movedOf model d /= Nothing then
                        -- The doc moved on: the save would be refused, so
                        -- none is sent. The line that says so, and its
                        -- Keep my words, is brought into view and said.
                        ( model, ctx.focus "av-doc-draft-onto", Nothing )

                    else if String.trim d.why == "" then
                        ( { model | drafts = Dict.insert key { d | error = Just "Say why, in a line: it is kept in the doc's history." } model.drafts }
                        , ctx.focus "av-doc-why"
                        , Nothing
                        )

                    else if String.trim d.title == "" then
                        ( { model | drafts = Dict.insert key { d | error = Just "A doc needs a title." } model.drafts }
                        , ctx.focus "av-doc-title-input"
                        , Nothing
                        )

                    else
                        let
                            fields =
                                [ ( "title", Enc.string d.title )
                                , ( "body", Enc.string d.body )
                                , ( "tags", Enc.list Enc.string d.tags )
                                , ( "questions", Enc.list Enc.string (String.lines d.questions |> List.map String.trim |> List.filter ((/=) "")) )
                                , ( "why", Enc.string d.why )
                                ]

                            ( url, body ) =
                                case d.slug of
                                    Just slug ->
                                        ( "/docs/" ++ slug, ( "base", Enc.int d.base ) :: fields )

                                    Nothing ->
                                        ( "/docs", fields )
                        in
                        ( { model | drafts = Dict.insert key { d | busy = True, error = Nothing, sent = Just (keptOf d) } model.drafts }
                        , Api.post ctx.config (ctx.config.apiBase ++ url) (Enc.object body) (D.field "doc" (docDecoder (Pins.now model.pins))) (Saved key)
                        , Nothing
                        )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Saved key result ->
            case result of
                Ok d ->
                    let
                        -- Words typed while the save was on its way are
                        -- not in what was saved: they stay in the editor,
                        -- a draft begun from the new version.
                        left =
                            Dict.get key model.drafts
                                |> Maybe.andThen
                                    (\dr ->
                                        dr.sent
                                            |> Maybe.andThen (\sent -> DocDraft.after { sent = sent, now = keptOf dr, version = d.version })
                                            |> Maybe.map (\k -> worded k { dr | slug = Just d.slug, busy = False, error = Nothing, sent = Nothing, touched = True })
                                    )

                        drafts =
                            case left of
                                Just dr ->
                                    Dict.insert d.slug dr (Dict.remove key model.drafts)

                                Nothing ->
                                    Dict.remove key model.drafts

                        ( next, cmd ) =
                            refetch ctx { model | drafts = drafts, doc = Got d, docKey = Just ( d.slug, Nothing ), newer = Nothing, answered = Set.insert d.slug model.answered }
                    in
                    ( next
                    , Cmd.batch
                        [ cmd
                        , fetchTags ctx
                        , case left of
                            Just dr ->
                                Cmd.batch
                                    [ if key == d.slug then
                                        Cmd.none

                                      else
                                        forget ctx key
                                    , keep ctx next d.slug dr
                                    ]

                            Nothing ->
                                forget ctx key
                        , if unsaved next then
                            Cmd.none

                          else
                            ctx.guard False
                        ]
                    , case left of
                        Just _ ->
                            if key == d.slug then
                                Nothing

                            else
                                go (DocEdit d.slug)

                        Nothing ->
                            go (DocPage d.slug)
                    )

                Err e ->
                    let
                        -- Refused because the doc moved on, or was
                        -- deleted: the doc is read again, and the line
                        -- over the editor says which, with the ways on
                        -- (one message, naming the real latest version).
                        conflict =
                            List.member (Api.errorCode e) [ "changed", "deleted" ]
                    in
                    ( { model
                        | drafts =
                            Dict.update key
                                (Maybe.map
                                    (\d ->
                                        { d
                                            | busy = False
                                            , sent = Nothing
                                            , refused = conflict
                                            , error =
                                                if conflict then
                                                    Nothing

                                                else
                                                    Just (Api.errorMessage e)
                                        }
                                    )
                                )
                                model.drafts
                      }
                    , if conflict && key /= "" then
                        fetchDoc ctx model ( key, Nothing )

                      else
                        Cmd.none
                    , Nothing
                    )

        Kept doc kept ->
            let
                answeredFor =
                    { model | answered = Set.insert doc model.answered }
            in
            case kept |> Maybe.andThen DocDraft.decode of
                Just k ->
                    settleKept ctx doc { answeredFor | keptBack = Dict.insert doc k answeredFor.keptBack }
                        |> (\( m, c ) -> ( m, c, Nothing ))

                Nothing ->
                    -- Nothing was kept: what was typed before the answer
                    -- is written now.
                    ( { answeredFor | keptBack = Dict.remove doc answeredFor.keptBack }
                    , case Dict.get doc answeredFor.drafts of
                        Just d ->
                            if d.touched then
                                keep ctx answeredFor doc d

                            else
                                Cmd.none

                        Nothing ->
                            Cmd.none
                    , Nothing
                    )

        KeptGone doc ->
            -- The device's copy went away in another tab (saved there, or
            -- discarded). Heard, so nothing is written: an editor showing
            -- that draft and not typed in here reads the saved doc again.
            -- One typed in here has its words written back: they are this
            -- tab's, and the line says they are kept. (That cannot go
            -- round: a tab hears only a draft going, never one written.)
            let
                gone =
                    { model | keptBack = Dict.remove doc model.keptBack }
            in
            case Dict.get doc gone.drafts of
                Just d ->
                    case DocDraft.gone { restored = d.restored, touched = d.touched, worded = worded_ d } of
                        DocDraft.Reread ->
                            let
                                dropped =
                                    { gone | drafts = Dict.remove doc gone.drafts, answered = Set.insert doc gone.answered }

                                ( next, cmd ) =
                                    if draftKey model.at == Just doc then
                                        show ctx model.at dropped

                                    else
                                        ( dropped, Cmd.none )
                            in
                            ( next, Cmd.batch [ cmd, guardFor ctx model next ], Nothing )

                        DocDraft.WriteBack ->
                            ( gone, keep ctx { gone | answered = Set.insert doc gone.answered } doc d, Nothing )

                        DocDraft.Leave ->
                            ( gone, Cmd.none, Nothing )

                Nothing ->
                    ( gone, Cmd.none, Nothing )

        Wrote doc ok ->
            -- The device's word on a write: kept, or not (storage full or
            -- blocked). Only words it did not keep are guarded.
            let
                next =
                    { model | drafts = Dict.update doc (Maybe.map (\d -> { d | unkept = not ok })) model.drafts }
            in
            ( next, guardFor ctx model next, Nothing )

        DiscardDraft ->
            -- The draft goes, from here and from the device, and the
            -- editor shows the saved version again (a new doc's: nothing);
            -- Undo is offered while the editor stays open.
            case draftKey model.at |> Maybe.andThen (\k -> Dict.get k model.drafts |> Maybe.map (Tuple.pair k)) of
                Just ( key, d ) ->
                    let
                        -- (Only with the saved doc at hand, as the line
                        -- offers it: there is always something to show,
                        -- and to undo to.)
                        next =
                            case savedDraft model key of
                                Just b ->
                                    { model | drafts = Dict.insert key { b | discarded = Just (keptOf d) } model.drafts }

                                Nothing ->
                                    model
                    in
                    ( next
                    , if savedDraft model key == Nothing then
                        Cmd.none

                      else
                        Cmd.batch [ forget ctx key, guardFor ctx model next, ctx.focus "av-doc-draft-undo" ]
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        UndoDiscard ->
            case draftKey model.at |> Maybe.andThen (\k -> Dict.get k model.drafts |> Maybe.map (Tuple.pair k)) of
                Just ( key, d ) ->
                    case d.discarded of
                        Just k ->
                            let
                                back =
                                    worded k d
                            in
                            ( { model | drafts = Dict.insert key back model.drafts }
                            , Cmd.batch
                                [ keep ctx model key back, ctx.focus "av-doc-draft-discard" ]
                            , Nothing
                            )

                        Nothing ->
                            ( model, Cmd.none, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        KeepOnLatest ->
            -- The person's choice: their words go onto the latest saved
            -- version, so the save goes through and replaces it.
            case ( draftKey model.at |> Maybe.andThen (\k -> Dict.get k model.drafts |> Maybe.map (Tuple.pair k)), model.doc ) of
                ( Just ( key, d ), Got saved ) ->
                    if Just saved.slug == d.slug && not saved.deleted then
                        let
                            on =
                                { d | base = saved.version, error = Nothing, touched = True }
                        in
                        ( { model | drafts = Dict.insert key on model.drafts }, Cmd.batch [ keep ctx model key on, ctx.focus "av-doc-why" ], Nothing )

                    else
                        ( model, Cmd.none, Nothing )

                _ ->
                    ( model, Cmd.none, Nothing )

        Discard ->
            -- Close: the editor is left as Back leaves it. A draft with
            -- words stays, here and on the device, and says so when the
            -- editor is opened again; one with none goes.
            case draftKey model.at of
                Just key ->
                    let
                        next =
                            { model
                                | drafts =
                                    Dict.update key
                                        (Maybe.andThen
                                            (\d ->
                                                if d.changed || String.trim d.why /= "" then
                                                    Just { d | restored = True, error = Nothing }

                                                else
                                                    Nothing
                                            )
                                        )
                                        model.drafts
                            }
                    in
                    ( next
                    , if unsaved next then
                        Cmd.none

                      else
                        ctx.guard False
                    , case model.at of
                        DocEdit slug ->
                            go (DocPage slug)

                        _ ->
                            go (railAt model)
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        AskDelete ->
            ( { model | deleting = Just { why = "", busy = False, error = Nothing } }, ctx.focus "av-doc-delete-why", Nothing )

        DeleteWhy w ->
            ( { model | deleting = Maybe.map (\p -> { p | why = w, error = Nothing }) model.deleting }, Cmd.none, Nothing )

        CancelDelete ->
            ( { model | deleting = Nothing }, Cmd.none, Nothing )

        Delete ->
            case ( model.deleting, model.doc ) of
                ( Just p, Got d ) ->
                    if String.trim p.why == "" then
                        ( { model | deleting = Just { p | error = Just "Say why, in a line: it is kept in the doc's history." } }, ctx.focus "av-doc-delete-why", Nothing )

                    else if p.busy then
                        ( model, Cmd.none, Nothing )

                    else
                        ( { model | deleting = Just { p | busy = True } }
                        , Api.post ctx.config (ctx.config.apiBase ++ "/docs/" ++ d.slug ++ "/delete") (Enc.object [ ( "why", Enc.string p.why ) ]) (D.field "doc" (docDecoder (Pins.now model.pins))) Acted
                        , Nothing
                        )

                _ ->
                    ( model, Cmd.none, Nothing )

        Undelete ->
            case model.doc of
                Got d ->
                    ( { model | acting = True, actError = Nothing }
                    , Api.post ctx.config (ctx.config.apiBase ++ "/docs/" ++ d.slug ++ "/undelete") (Enc.object [ ( "why", Enc.string "Brought back from deleted." ) ]) (D.field "doc" (docDecoder (Pins.now model.pins))) Acted
                    , Nothing
                    )

                _ ->
                    ( model, Cmd.none, Nothing )

        Restore n ->
            case model.doc of
                Got d ->
                    if model.acting then
                        ( model, Cmd.none, Nothing )

                    else
                        ( { model | acting = True, actError = Nothing }
                        , Api.post ctx.config
                            (ctx.config.apiBase ++ "/docs/" ++ d.slug ++ "/restore")
                            (Enc.object [ ( "version", Enc.int n ), ( "why", Enc.string ("Restored v" ++ String.fromInt n ++ ".") ) ])
                            (D.field "doc" (docDecoder (Pins.now model.pins)))
                            Acted
                        , Nothing
                        )

                _ ->
                    ( model, Cmd.none, Nothing )

        Acted result ->
            case result of
                Ok d ->
                    let
                        ( next, cmd ) =
                            refetch ctx { model | doc = Got d, docKey = Just ( d.slug, Nothing ), deleting = Nothing, acting = False, newer = Nothing }
                    in
                    ( next
                    , cmd
                    , case model.at of
                        DocPage _ ->
                            Nothing

                        _ ->
                            go (DocPage d.slug)
                    )

                Err e ->
                    case model.deleting of
                        Just p ->
                            ( { model | deleting = Just { p | busy = False, error = Just (Api.errorMessage e) } }, Cmd.none, Nothing )

                        Nothing ->
                            ( { model | acting = False, actError = Just (Api.errorMessage e) }, Cmd.none, Nothing )

        PickTag tag ->
            ( { model | tagForm = Just { original = Just tag, slug = tag.slug, description = tag.description, color = tag.color, position = Maybe.withDefault "" (Maybe.map String.fromInt tag.position), busy = False, error = Nothing, deleting = False } }
            , Cmd.none
            , if model.at /= DocTags then
                go DocTags

              else
                Nothing
            )

        NewTag ->
            ( { model | tagForm = Just { original = Nothing, slug = "", description = "", color = "grey", position = "", busy = False, error = Nothing, deleting = False } }
            , ctx.focus "av-tag-slug"
            , if model.at /= DocTags then
                go DocTags

              else
                Nothing
            )

        TagSlug s ->
            ( { model | tagForm = Maybe.map (\f -> { f | slug = String.toLower s, error = Nothing }) model.tagForm }, Cmd.none, Nothing )

        TagDescription s ->
            ( { model | tagForm = Maybe.map (\f -> { f | description = s, error = Nothing }) model.tagForm }, Cmd.none, Nothing )

        TagColor c ->
            ( { model | tagForm = Maybe.map (\f -> { f | color = c }) model.tagForm }, Cmd.none, Nothing )

        TagPosition n ->
            ( { model | tagForm = Maybe.map (\f -> { f | position = String.filter Char.isDigit n |> String.left 3, error = Nothing }) model.tagForm }, Cmd.none, Nothing )

        SaveTag ->
            case model.tagForm of
                Just f ->
                    if f.busy then
                        ( model, Cmd.none, Nothing )

                    else
                        let
                            body =
                                Enc.object
                                    [ ( "slug", Enc.string (String.trim f.slug) )
                                    , ( "description", Enc.string f.description )
                                    , ( "color", Enc.string f.color )
                                    , ( "position"
                                      , case String.toInt f.position of
                                            Just n ->
                                                Enc.int n

                                            Nothing ->
                                                Enc.null
                                      )
                                    ]

                            url =
                                case f.original of
                                    Just o ->
                                        "/doc-tags/" ++ o.slug

                                    Nothing ->
                                        "/doc-tags"
                        in
                        ( { model | tagForm = Just { f | busy = True, error = Nothing } }
                        , Api.post ctx.config (ctx.config.apiBase ++ url) body (D.field "tag" tagDecoder) TagSaved
                        , Nothing
                        )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        TagSaved result ->
            case result of
                Ok tag ->
                    let
                        -- A tag that is on keeps its place under its new name.
                        renamed t =
                            if Maybe.andThen .original model.tagForm |> Maybe.map .slug |> (==) (Just t) then
                                tag.slug

                            else
                                t

                        ( next, cmd ) =
                            refetch ctx { model | filter = List.map renamed model.filter, tagForm = Just { original = Just tag, slug = tag.slug, description = tag.description, color = tag.color, position = Maybe.withDefault "" (Maybe.map String.fromInt tag.position), busy = False, error = Nothing, deleting = False } }
                    in
                    ( next, Cmd.batch [ fetchTags ctx, Cmd.map ViewsMsg (V.refresh (vctx ctx model)), cmd ], Nothing )

                Err e ->
                    ( { model | tagForm = Maybe.map (\f -> { f | busy = False, error = Just (Api.errorMessage e) }) model.tagForm }, Cmd.none, Nothing )

        ViewsMsg m ->
            let
                ( views, cmd, to ) =
                    V.update (vctx ctx model) model.at m model.views

                ( next, held ) =
                    holds ctx
                        model
                        { model
                            | views = views
                            , viewPins =
                                case m of
                                    V.GotViews (Ok got) ->
                                        Pins.came { at = got.pins.at, found = List.map (\slug -> ( slug, Nothing )) got.pins.found } model.viewPins

                                    _ ->
                                        model.viewPins
                        }

                ( done, more, _ ) =
                    -- The view the list shows is another now, changed here
                    -- or elsewhere, or is gone: its docs again.
                    if viewMoved model next then
                        again ctx { next | viewGone = viewShown { next | viewGone = False } == Nothing }

                    else if V.settled model.views next.views then
                        -- Docs were moved on the board: the list, and how
                        -- many docs a tag has, are older.
                        refetch ctx next |> (\( asked, ask ) -> ( asked, Cmd.batch [ ask, fetchTags ctx ], Nothing ))

                    else
                        ( next, Cmd.none, Nothing )
            in
            ( done
            , Cmd.batch
                [ Cmd.map ViewsMsg cmd
                , held
                , more
                , if V.behind model.views views then
                    fetchTags ctx

                  else
                    Cmd.none
                , if unsaved model == unsaved done then
                    Cmd.none

                  else
                    ctx.guard (unsaved done)
                ]
            , to
            )

        Pin thing slug on from ->
            let
                ( next, ask ) =
                    case thing of
                        ADoc ->
                            Pins.press slug on (rowOf slug model) model.pins |> Tuple.mapFirst (\pins -> { model | pins = pins })

                        AView ->
                            Pins.press slug on Nothing model.viewPins |> Tuple.mapFirst (\pins -> { model | viewPins = pins })

                ( kept, focus ) =
                    follow ctx slug from model next
            in
            ( kept
            , Cmd.batch
                [ if ask then
                    postPin ctx thing slug on

                  else
                    Cmd.none
                , focus
                ]
            , Nothing
            )

        PinSaid thing slug _ result ->
            case result of
                Ok said ->
                    let
                        ( next, again_ ) =
                            case thing of
                                ADoc ->
                                    Pins.answered slug said.doc model.pins |> Tuple.mapFirst (\pins -> { model | pins = pins })

                                AView ->
                                    Pins.answered slug Nothing model.viewPins |> Tuple.mapFirst (\pins -> { model | viewPins = pins })
                    in
                    ( next, Maybe.map (postPin ctx thing slug) again_ |> Maybe.withDefault Cmd.none, Nothing )

                Err _ ->
                    -- As it was; why is the page's to say (`pinRefused`).
                    holds ctx
                        model
                        (case thing of
                            ADoc ->
                                { model | pins = Pins.refused slug model.pins }

                            AView ->
                                { model | viewPins = Pins.refused slug model.viewPins }
                        )
                        |> (\( next, focus ) -> ( next, Cmd.batch [ ctx.keep, focus ], Nothing ))

        QueriesMsg m ->
            let
                ( queries, cmd, to ) =
                    Q.update (qctx ctx) m model.queries
            in
            ( { model | queries = queries }, Cmd.map QueriesMsg cmd, to )

        CloseTag ->
            ( { model | tagForm = Nothing }, Cmd.none, Nothing )

        AskDeleteTag on ->
            ( { model | tagForm = Maybe.map (\f -> { f | deleting = on }) model.tagForm }, Cmd.none, Nothing )

        DeleteTag ->
            case model.tagForm |> Maybe.andThen (\f -> Maybe.map (Tuple.pair f) f.original) of
                Just ( f, o ) ->
                    ( { model | tagForm = Just { f | busy = True } }
                    , Api.post ctx.config (ctx.config.apiBase ++ "/doc-tags/" ++ o.slug ++ "/delete") (Enc.object []) (D.succeed ()) TagDeleted
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        TagDeleted result ->
            case result of
                Ok () ->
                    let
                        gone =
                            Maybe.andThen .original model.tagForm |> Maybe.map .slug

                        ( next, cmd ) =
                            refetch ctx { model | tagForm = Nothing, filter = List.filter (\t -> Just t /= gone) model.filter }
                    in
                    ( next, Cmd.batch [ fetchTags ctx, Cmd.map ViewsMsg (V.refresh (vctx ctx model)), cmd ], Nothing )

                Err e ->
                    ( { model | tagForm = Maybe.map (\f -> { f | busy = False, error = Just (Api.errorMessage e) }) model.tagForm }, Cmd.none, Nothing )


{-| The lobby said a doc changed (`{kind: "doc", slug, version}`): the
doc open, if it is that one and the change is newer, says so. Nothing
else moves.
-}
docChanged : { slug : String, version : Int } -> Model -> Model
docChanged change model =
    case model.doc of
        Got d ->
            if d.slug == change.slug && change.version > d.latest then
                { model | newer = Just ( change.slug, change.version ) }

            else
                model

        _ ->
            model


{-| A pin pressed in another of the reader's tabs, or in this one.
-}
pinHeard : Context -> Pinned -> Model -> ( Model, Cmd Msg )
pinHeard ctx press model =
    holds ctx
        model
        (case press.thing of
            ADoc ->
                { model | pins = Pins.hear press.slug press.pinned press.doc model.pins }

            AView ->
                { model | viewPins = Pins.hear press.slug press.pinned Nothing model.viewPins }
        )
        |> Tuple.mapSecond (\focus -> Cmd.batch [ ctx.keep, focus ])


{-| What an answer says of one doc's pin, when it says (a server before
pins does not).
-}
pinSaid : String -> Maybe (Pins.Read Bool) -> Model -> Model
pinSaid slug pinned model =
    case pinned of
        Just read ->
            { model | pins = Pins.learn slug read (rowOf slug model) model.pins }

        Nothing ->
            model


{-| A press that was refused, or lost, in words; the pin is back as it was.
-}
pinRefused : Msg -> Maybe String
pinRefused msg =
    case msg of
        PinSaid thing _ on (Err e) ->
            Just
                ((if on then
                    "Not pinned. "

                  else
                    "Still pinned. "
                 )
                    ++ (if Api.errorCode e == "not_found" then
                            case thing of
                                ADoc ->
                                    "That doc is gone."

                                AView ->
                                    "That view is gone."

                        else
                            Api.errorMessage e
                       )
                )

        _ ->
            Nothing


postPin : Context -> Thing -> String -> Bool -> Cmd Msg
postPin ctx thing slug on =
    Api.post ctx.config
        (ctx.config.apiBase
            ++ (case thing of
                    ADoc ->
                        "/docs/"

                    AView ->
                        "/doc-views/"
               )
            ++ slug
            ++ (if on then
                    "/pin"

                else
                    "/unpin"
               )
        )
        (Enc.object [])
        pressDecoder
        (PinSaid thing slug on)


{-| A doc's row, as far as the page knows it: the list's, the pinned ones',
or the doc open at its latest version.
-}
rowOf : String -> Model -> Maybe Item
rowOf slug model =
    let
        open =
            case model.doc of
                Got d ->
                    if d.version == d.latest then
                        [ { slug = d.slug, title = d.title, tags = d.tags, version = d.version, orientation = d.orientation, by = d.by, atMs = d.atMs } ]

                    else
                        []

                Waiting ->
                    []

                Failed _ ->
                    []
    in
    Pins.lead model.pins (open ++ listed model) |> List.filter (\i -> i.slug == slug) |> List.head


listed : Model -> List Item
listed model =
    case model.list of
        Got items ->
            items

        Waiting ->
            []

        Failed _ ->
            []


{-| The list's rows as drawn: in the server's order, and All docs led by
the pinned.
-}
drawn : Model -> List Item
drawn model =
    if model.led then
        Pins.lead model.pins (listed model)

    else
        listed model


{-| A row moves as it is pinned or not: the focus goes with the pin pressed
(`from`), and the place in the open menu. A row that has left the list (its
place is past the pages here) leaves the focus to the one now there.
-}
follow : Context -> String -> String -> Model -> Model -> ( Model, Cmd Msg )
follow ctx slug from before now =
    case now.menu of
        ViewsOpen _ ->
            let
                rows =
                    choices now

                at =
                    { at = placeOf (\c -> Maybe.map Tuple.first c.pin == Just slug) rows, pin = True }
            in
            ( { now | menu = ViewsOpen at }, focusRow ctx rows at )

        FilterOpen _ ->
            ( now, landing ctx slug from before now )

        Closed ->
            ( now, landing ctx slug from before now )


landing : Context -> String -> String -> Model -> Model -> Cmd Msg
landing ctx slug from before now =
    if from /= rowPinId slug then
        Cmd.none

    else if List.any (\i -> i.slug == slug) (drawn now) then
        ctx.focus from

    else
        List.drop (placeOf (\i -> i.slug == slug) (drawn before)) (drawn now)
            |> List.head
            |> Maybe.map (.slug >> rowPinId >> ctx.focus)
            |> Maybe.withDefault Cmd.none


{-| The views menu is open and its rows are in another order by no press
here: the focus stays on the row it was on.
-}
holds : Context -> Model -> Model -> ( Model, Cmd Msg )
holds ctx before now =
    case now.menu of
        ViewsOpen here ->
            let
                was =
                    choices before |> List.drop here.at |> List.head |> Maybe.map .key

                rows =
                    choices now

                at =
                    { here | at = placeOf (\c -> Just c.key == was) rows }
            in
            if at == here then
                ( now, Cmd.none )

            else
                ( { now | menu = ViewsOpen at }, focusRow ctx rows at )

        FilterOpen _ ->
            ( now, Cmd.none )

        Closed ->
            ( now, Cmd.none )


rowPinId : String -> String
rowPinId slug =
    "av-doc-pin-" ++ slug


placeOf : (a -> Bool) -> List a -> Int
placeOf is rows =
    List.indexedMap Tuple.pair rows |> List.filter (Tuple.second >> is) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0


choices : Model -> List Menus.Choice
choices model =
    Menus.choices model.views model.viewPins model.viewSlug


{-| The lobby said something was written. A board up is asked for again
(`Workspace.Follow`), and the list behind it once it is back; with none
up, the views are asked again at the next address. A list in sight stays
as it is, as its rows would move under a finger.
-}
heard : Context -> Follow.Heard -> Model -> ( Model, Cmd Msg )
heard ctx what model =
    (case
        if what == Follow.Opened then
            Follow.opened (V.opening model.at model.views)

        else
            Just what
     of
        Just news ->
            V.hear (vctx ctx model) model.at news model.views
                |> (\( views, cmd ) -> ( { model | views = views, old = model.old || boardShown model }, Cmd.map ViewsMsg cmd ))

        Nothing ->
            ( model, Cmd.none )
    )
        |> Tuple.mapSecond
            (\cmd ->
                -- The doc being edited was saved elsewhere: it is read
                -- again, so the line over the editor names the real
                -- latest version (and an editor nothing was typed in
                -- follows it).
                case ( what, draftKey model.at ) of
                    ( Follow.Doc slug _, Just key ) ->
                        if slug == key then
                            Cmd.batch [ cmd, fetchDoc ctx model ( slug, Nothing ) ]

                        else
                            cmd

                    _ ->
                        cmd
            )


{-| The page is seen again.
-}
looked : Context -> Model -> ( Model, Cmd Msg )
looked ctx model =
    V.look (vctx ctx model) model.at model.views
        |> (\( views, cmd ) -> ( { model | views = views }, Cmd.map ViewsMsg cmd ))


{-| The tags on are now these: the list asked again, the rows shown
dimmed until it answers.
-}
filtered : Context -> List String -> Model -> ( Model, Cmd Msg, Maybe String )
filtered ctx tags model =
    again ctx { model | filter = tags }


{-| No tag on.
-}
cleared : Context -> Model -> ( Model, Cmd Msg, Maybe String )
cleared ctx model =
    filtered ctx [] model


{-| Whether the list did not come.
-}
failed : Model -> Bool
failed model =
    case model.list of
        Failed _ ->
            True

        Waiting ->
            False

        Got _ ->
            False


{-| The list asked again, the rows shown dimmed until it answers.
-}
again : Context -> Model -> ( Model, Cmd Msg, Maybe String )
again ctx model =
    let
        ( next, cmd ) =
            refetch ctx { model | settling = True }
    in
    ( next, cmd, Nothing )


{-| Whether the view the list shows is another now than it was (changed, or
gone), so its rows are of another filter than the rail says.
-}
viewMoved : Model -> Model -> Bool
viewMoved before now =
    case now.viewSlug of
        Just slug ->
            V.moved slug before.views now.views

        Nothing ->
            False


{-| A list's answer names its view as it is now, and the rail goes by that.
`stale`: rows shown with it are older, so when the view has changed they
are asked again.
-}
told : Context -> Bool -> Maybe V.View -> Model -> Model -> ( Model, Cmd Msg, Maybe String )
told ctx stale view before model =
    case view of
        Just v ->
            let
                ( views, cmd ) =
                    V.learn (vctx ctx model) model.at v model.views

                next =
                    { model | views = views }
            in
            if stale && viewMoved before next then
                again ctx next |> alongside (Cmd.map ViewsMsg cmd)

            else
                ( next, Cmd.map ViewsMsg cmd, Nothing )

        Nothing ->
            ( model, Cmd.none, Nothing )


alongside : Cmd Msg -> ( Model, Cmd Msg, Maybe String ) -> ( Model, Cmd Msg, Maybe String )
alongside more ( model, cmd, to ) =
    ( model, Cmd.batch [ cmd, more ], to )


{-| The button an open menu hangs from: the focus goes back to it.
-}
menuButton : Menu -> String
menuButton menu =
    case menu of
        FilterOpen _ ->
            "av-filter"

        ViewsOpen _ ->
            "av-views-button"

        Closed ->
            "av-views-button"


focusRow : Context -> List Menus.Choice -> { at : Int, pin : Bool } -> Cmd Msg
focusRow ctx rows { at, pin } =
    case List.drop at rows |> List.head of
        Just row_ ->
            ctx.focus
                (case ( pin, row_.pin ) of
                    ( True, Just ( slug, _ ) ) ->
                        Menus.pinId slug

                    _ ->
                        row_.key
                )

        Nothing ->
            Cmd.none


{-| A key in the views menu: the focus moves up and down, a letter finds
the next view of that name, Right goes to the row's pin and Left back to
its name. Space presses what the focus is on (Enter is its own).
-}
viewsKey : Context -> Key -> { at : Int, pin : Bool } -> Model -> ( Model, Cmd Msg, Maybe String )
viewsKey ctx key here model =
    let
        rows =
            choices model

        at =
            here.at

        row_ =
            List.drop at rows |> List.head

        to place =
            ( { model | menu = ViewsOpen place }, focusRow ctx rows place, Nothing )

        moved =
            -- Down the pins, where the next row has one.
            let
                i =
                    TagFilter.move key (List.length rows) (Just at) |> Maybe.withDefault at
            in
            to { at = i, pin = here.pin && (List.drop i rows |> List.head |> Maybe.andThen .pin) /= Nothing }
    in
    case key of
        Away ->
            update ctx (CloseMenu True) model

        Letter letter ->
            to { at = TagFilter.startingWith letter (List.map .label rows) at, pin = False }

        Right ->
            to { at = at, pin = Maybe.andThen .pin row_ /= Nothing }

        Left ->
            to { at = at, pin = False }

        Press ->
            case ( here.pin, row_ ) of
                ( True, Just choice ) ->
                    case choice.pin of
                        Just ( slug, on ) ->
                            update ctx (Pin AView slug (not on) (Menus.pinId slug)) model

                        Nothing ->
                            ( model, Cmd.none, Nothing )

                ( False, Just choice ) ->
                    let
                        ( next, cmd, _ ) =
                            update ctx (PickView choice) model
                    in
                    ( next, cmd, Just (Route.toPath ctx.config.pageBase (Route.Docs choice.at)) )

                ( _, Nothing ) ->
                    ( model, Cmd.none, Nothing )

        Down ->
            moved

        Up ->
            moved

        Home ->
            moved

        End ->
            moved


{-| A key in the Filter list: the row lit moves and stays in sight, Enter
picks it.
-}
filterKey : Context -> Key -> Menus.Picker -> Model -> ( Model, Cmd Msg, Maybe String )
filterKey ctx key picker model =
    let
        rows =
            Menus.picked picker (known model)

        moved =
            case TagFilter.move key (List.length rows) picker.at of
                Just i ->
                    ( { model | menu = FilterOpen { picker | at = Just i } }
                    , List.drop i rows |> List.head |> Maybe.map (.slug >> reveal) |> Maybe.withDefault Cmd.none
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )
    in
    case key of
        Away ->
            update ctx (CloseMenu True) model

        Press ->
            case picker.at |> Maybe.andThen (\i -> List.head (List.drop i rows)) of
                Just tag ->
                    if List.member tag.slug (fixed model) then
                        ( model, Cmd.none, Nothing )

                    else
                        update ctx (Filter tag.slug) model

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Letter _ ->
            ( model, Cmd.none, Nothing )

        Right ->
            ( model, Cmd.none, Nothing )

        Left ->
            ( model, Cmd.none, Nothing )

        Down ->
            moved

        Up ->
            moved

        Home ->
            moved

        End ->
            moved


{-| The Filter list scrolled just enough to show a tag's row.
-}
reveal : String -> Cmd Msg
reveal slug =
    Task.map3
        (\row_ box seen ->
            let
                above =
                    row_.element.y - box.element.y

                below =
                    (row_.element.y + row_.element.height) - (box.element.y + box.element.height)
            in
            if above < 0 then
                Dom.setViewportOf "av-tagpick-list" 0 (seen.viewport.y + above - 32)

            else if below > 0 then
                Dom.setViewportOf "av-tagpick-list" 0 (seen.viewport.y + below + 8)

            else
                Task.succeed ()
        )
        (Dom.getElement ("av-tag-opt-" ++ slug))
        (Dom.getElement "av-tagpick-list")
        (Dom.getViewportOf "av-tagpick-list")
        |> Task.andThen identity
        |> Task.attempt (\_ -> Idle)


known : Model -> List Tag
known model =
    case model.tags of
        Got tags ->
            tags

        Waiting ->
            []

        Failed _ ->
            []


{-| The tags the view shown asks for itself.
-}
viewTags : Model -> List String
viewTags model =
    viewShown model |> Maybe.map .tags |> Maybe.withDefault []


{-| Those of them that every doc of it carries. One of several it asks for
is not: picked, it narrows the view to its own docs.
-}
fixed : Model -> List String
fixed model =
    TagFilter.asked (viewTags model)
        |> List.filter (\a -> List.length a.tags == 1)
        |> List.concatMap .tags


{-| The view the list shows, as the views say it; none once its list said
there is no such view.
-}
viewShown : Model -> Maybe V.View
viewShown model =
    if model.viewGone then
        Nothing

    else
        model.viewSlug |> Maybe.andThen (V.current model.views)



-- VIEW: THE COLUMN


{-| The rail's title: what the list shows, whatever the address is.
-}
title : Model -> String
title model =
    case model.viewSlug of
        Nothing ->
            "All docs"

        Just slug ->
            if model.viewGone then
                "No such view"

            else
                V.current model.views slug |> Maybe.map .name |> Maybe.withDefault "View"


{-| The way to the Search Desk (docs/client.md, "The Search Desk"), set
to the docs (All is one step from there): a magnifier in the head, the
key in its tip. A tag the list is filtered by goes with it (the first,
when there are several: the Desk searches within one tag), as a chip
there that one tap takes off.
-}
searchDoor : Context -> Model -> Html Msg
searchDoor ctx model =
    Html.a
        [ class "av-icon-btn av-search-door"
        , id "av-docs-search"
        , A.href (Route.toPath ctx.config.pageBase (Route.Search (searchQuery model.filter)))
        , A.attribute "aria-label" "Search docs"
        , A.attribute "data-tip" "Search docs ( / )"
        ]
        [ Icon.icon "magnifying-glass" Icon.S20 ]


{-| The Desk's address for the docs, within the list's tags when it is
filtered (all of them: the search filters as the list does).
-}
searchQuery : List String -> String
searchQuery filter =
    if filter == [] then
        "in=docs"

    else
        "in=docs&tag=" ++ Url.percentEncode (String.join "," filter)


newDoc : Context -> Html Msg
newDoc ctx =
    Html.a [ class "av-btn-primary av-new", id "av-doc-new", A.attribute "aria-label" "New doc", A.href (Route.toPath ctx.config.pageBase (Route.Docs DocNew)) ]
        [ Icon.icon "plus" Icon.S16, Html.span [ class "av-new-label" ] [ Html.text "New doc" ] ]


viewsButton : Model -> Html Msg
viewsButton model =
    let
        open =
            case model.menu of
                ViewsOpen _ ->
                    True

                FilterOpen _ ->
                    False

                Closed ->
                    False
    in
    Menus.viewsButton
        { title = title model
        , open = open
        , key = ButtonKey
        , press =
            if open then
                CloseMenu True

            else
                OpenViews
        }


{-| The title and, beside a saved view's, its pin.
-}
named : Model -> Html Msg
named model =
    Html.div [ class "av-named" ]
        (viewsButton model
            :: (case viewShown model of
                    Just v ->
                        let
                            on =
                                Pins.has v.slug model.viewPins
                        in
                        [ Pin.toggle { place = Pin.Head, id = "av-view-pin", name = Just v.name, on = on, press = Pin AView v.slug (not on) "av-view-pin" } ]

                    Nothing ->
                        []
               )
        )


{-| The pin of the doc open, beside what else its head does.
-}
docPin : Model -> String -> Html Msg
docPin model slug =
    let
        on =
            Pins.has slug model.pins
    in
    Pin.toggle { place = Pin.Head, id = "av-doc-pin", name = Nothing, on = on, press = Pin ADoc slug (not on) "av-doc-pin" }


{-| The column: its head, then the docs, the queries or the tags. What is
over the list's scroller (the search, Filter, what is on) is never
scrolled away.
-}
columnView : Context -> Model -> List (Html Msg)
columnView ctx model =
    let
        body more content =
            Html.div [ class ("av-col-body av-kn-log" ++ more), id "av-docs" ] [ Html.div [ class "av-kn" ] content ]
    in
    if Q.onQueries model.at then
        -- Queries is a section of its own (the top bar's).
        [ Html.div [ class "av-col-head av-docs-head" ]
            [ Html.span [ class "av-col-meta" ] [ Html.text "Saved queries" ]
            , Html.a [ class "av-btn-primary av-new", id "av-query-new", A.attribute "aria-label" "New query", A.href (Route.toPath ctx.config.pageBase (Route.Docs QueryNew)) ]
                [ Icon.icon "plus" Icon.S16, Html.span [ class "av-new-label" ] [ Html.text "New query" ] ]
            ]
        , body "" (Q.columnView (qctx ctx) model.queries |> List.map (Html.map QueriesMsg))
        ]

    else if model.at == DocTags then
        [ Html.div [ class "av-col-head av-docs-head" ]
            [ Html.div [ class "av-tags-head" ]
                [ Html.a
                    [ class "av-icon-btn av-tags-back"
                    , id "av-tags-back"
                    , A.href (Route.toPath ctx.config.pageBase (Route.Docs (railAt model)))
                    , A.attribute "aria-label" "Back to docs"
                    , A.attribute "data-tip" "Back to docs"
                    ]
                    [ Icon.icon "chevron-left" Icon.S20 ]
                , Html.h2 [ class "av-tags-title" ] [ Html.text "Tags" ]
                ]
            , Html.button [ A.type_ "button", class "av-btn-primary av-new", id "av-tag-new", A.attribute "aria-label" "New tag", E.onClick NewTag ]
                [ Icon.icon "plus" Icon.S16, Html.span [ class "av-new-label" ] [ Html.text "New tag" ] ]
            ]
        , body "" (tagsColumn model)
        ]

    else
        [ Html.div [ class "av-col-head av-docs-head" ] [ named model, searchDoor ctx model, newDoc ctx ]
        , docsTop ctx model
        , body " av-docs-log" (docsColumn ctx model)
        ]
            ++ openMenu ctx model


{-| The open menu and the layer under it, last in the rail (so opening one
moves nothing), or in the board's bar.
-}
openMenu : Context -> Model -> List (Html Msg)
openMenu ctx model =
    case model.menu of
        Closed ->
            []

        ViewsOpen _ ->
            [ Menus.scrim (CloseMenu True)
            , Menus.viewsMenu
                { href = \at -> Route.toPath ctx.config.pageBase (Route.Docs at)
                , pick = PickView
                , pin = \_ slug on -> Pin AView slug on (Menus.pinId slug)
                , key = MenuKey
                , failed = V.failed model.views
                }
                (choices model)
            ]

        FilterOpen picker ->
            [ Menus.scrim (CloseMenu True)
            , Menus.filterPanel
                { on = model.filter
                , fixed = fixed model
                , own = viewTags model
                , pick = Filter
                , find = FindTag
                , key = MenuKey
                , close = CloseMenu
                , clear = ClearFilter
                , newTag = NewTag
                , tagsHref = Route.toPath ctx.config.pageBase (Route.Docs DocTags)
                , idle = Idle
                , failed =
                    case model.tags of
                        Failed e ->
                            Just e

                        Got _ ->
                            Nothing

                        Waiting ->
                            Nothing
                }
                picker
                (case model.tags of
                    Got tags ->
                        Just tags

                    Waiting ->
                        Nothing

                    Failed _ ->
                        Nothing
                )
            ]


pickView : List (Html Msg)
pickView =
    [ Html.div [ class "av-pane-empty", id "av-docs-pick" ]
        [ Html.div [ class "av-empty-words" ]
            [ Html.p [ class "av-empty-title" ] [ Html.text "Pick a doc to read it" ]
            , Html.p [] [ Html.text "A saved view shows the docs it names; one that groups by a scope shows them as a board too." ]
            ]
        ]
    ]


viewForm : Context -> Model -> List (Html Msg)
viewForm ctx model =
    let
        tags =
            known model |> List.map (\t -> ( t.slug, t.color ))
    in
    V.formView { back = backLink ctx (railAt model) } tags (scopes (List.map Tuple.first tags)) model.views ViewsMsg


{-| The board, the whole width: its own bar (the views menu, List | Board,
New doc), what it groups by, then the columns (stacked sections on a
phone).
-}
boardPage : Context -> Model -> String -> List (Html Msg)
boardPage ctx model slug =
    let
        view =
            V.current model.views slug

        group =
            view |> Maybe.andThen .groupBy |> Maybe.withDefault ""

        order =
            view |> Maybe.andThen V.orderOf |> Maybe.map ((++) ", ") |> Maybe.withDefault ""
    in
    [ Html.div [ class "av-board-bar" ]
        (named model :: layoutSwitch True ctx model :: newDoc ctx :: openMenu ctx model)
    , Html.div [ class "av-log av-detail-log av-board-page", id "av-board-page" ]
        [ Html.p [ class "av-board-line" ]
            [ Html.span [] [ Html.text ("Grouped by " ++ group ++ order) ]
            , Html.span [ class "av-board-line-switch" ] [ layoutSwitch False ctx model ]
            ]
        , Html.div [] (V.boardView (vctx ctx model) model.views (tagChip model) ViewsMsg)
        ]
    , Html.div [ class "av-board-over" ]
        (V.overBoard (vctx ctx model) model.views { chip = tagChip model, wrap = ViewsMsg, scrim = Menus.scrim, onKey = Menus.onMenuKey })
    ]


{-| List | Board, for a view that groups. The bar's copy and the rail's
have `#av-layout-list` and `#av-layout-board`; the board's line repeats it
under 1024px as `#av-board-layout-list` and `#av-board-layout-board`.
-}
layoutSwitch : Bool -> Context -> Model -> Html Msg
layoutSwitch ids ctx model =
    case model.viewSlug |> Maybe.andThen (V.current model.views) |> Maybe.andThen (\v -> Maybe.map (always v.slug) v.groupBy) of
        Just slug ->
            let
                board =
                    boardShown model

                seg label value on =
                    Html.a
                        [ class "av-seg-btn"
                        , classList [ ( "is-on", on ) ]
                        , id
                            ((if ids then
                                "av-layout-"

                              else
                                "av-board-layout-"
                             )
                                ++ String.toLower label
                            )
                        , A.href (Route.toPath ctx.config.pageBase (Route.Docs (DocView slug (Just value))))
                        , A.attribute "aria-current"
                            (if on then
                                "page"

                             else
                                "false"
                            )
                        ]
                        [ Html.text label ]
            in
            Html.nav [ class "av-seg av-layout-seg", A.attribute "aria-label" "Show as" ] [ seg "List" False (not board), seg "Board" True board ]

        Nothing ->
            Html.text ""


{-| Over the list: the search and Filter on one row, then what is on (the
view's own tags and days, plain; the tags added, each taken off by a
press), then how many docs that leaves.
-}
docsTop : Context -> Model -> Html Msg
docsTop ctx model =
    let
        filterOpen =
            case model.menu of
                FilterOpen _ ->
                    True

                ViewsOpen _ ->
                    False

                Closed ->
                    False

        rows =
            case model.list of
                Got items ->
                    List.length items

                Waiting ->
                    0

                Failed _ ->
                    0

        -- How many, in words.
        count =
            case model.tally of
                Just tally ->
                    TagFilter.line { narrowed = model.filter /= [], best = Nothing } tally

                Nothing ->
                    ""

        number =
            Html.span [ class "av-on-count", classList [ ( "is-settling", model.settling ) ], id "av-on-count" ] [ Html.text count ]

        -- What the view shown asks for itself, plain.
        own =
            case viewShown model of
                Just v ->
                    List.concatMap (ownView model) (TagFilter.asked v.tags)
                        ++ (case v.editedDays of
                                Just n ->
                                    [ Html.span [ class "av-on-days" ] [ Html.text (within n) ] ]

                                Nothing ->
                                    []
                           )
                        ++ (case V.orderOf v of
                                Just order ->
                                    [ Html.span [ class "av-on-days" ] [ Html.text order ] ]

                                Nothing ->
                                    []
                           )

                Nothing ->
                    []
    in
    Html.div [ class "av-docs-top" ]
        [ Html.div [ class "av-docs-bar" ]
            [ Menus.filterButton
                { on = List.length model.filter
                , open = filterOpen
                , press =
                    \byTouch ->
                        if filterOpen then
                            CloseMenu True

                        else
                            OpenFilter byTouch
                }
            ]
        , if model.filter /= [] then
            Html.div [ class "av-on", id "av-on" ]
                [ Html.div [ class "av-on-chips", A.attribute "role" "group", A.attribute "aria-label" "Filtered by" ] (own ++ List.concatMap (onView model) (TagFilter.asked model.filter))
                , Html.div [ class "av-on-line" ]
                    [ number
                    , if TagFilter.both (viewTags model) model.filter == Nothing then
                        -- No doc, and no view that says why.
                        Html.text ""

                      else
                        Html.button [ A.type_ "button", class "av-link-btn", id "av-on-save", E.onClick SaveAsView ] [ Html.text "Save as view" ]
                    , Html.button [ A.type_ "button", class "av-link-btn", id "av-on-clear", E.onClick ClearFilter ] [ Html.text "Clear" ]
                    ]
                ]

          else
            case viewShown model of
                Just _ ->
                    Html.div [ class "av-on", id "av-on" ]
                        [ Html.div [ class "av-on-line" ]
                            [ Html.div [ class "av-on-view" ] (own ++ [ number ])
                            , layoutSwitch True ctx model
                            ]
                        ]

                Nothing ->
                    Html.text ""
        , Html.p [ class "av-sr-only", A.attribute "role" "status" ]
            [ Html.text
                (if model.filter /= [] then
                    count

                 else
                    ""
                )
            ]
        ]


within : Int -> String
within days =
    if days == 1 then
        "edited within a day"

    else
        "edited within " ++ String.fromInt days ++ " days"


{-| What is on, a chip a thing asked: a tag, which a press takes off, or
several of one scope, "status: open or done", each taken off by itself.
-}
onView : Model -> TagFilter.Asked -> List (Html Msg)
onView model on =
    case ( on.scope, on.tags ) of
        ( Just scope_, _ :: _ :: _ ) ->
            [ Html.span [ class "av-on-any", A.attribute "role" "group", A.attribute "aria-label" (anyOf scope_ on.tags) ]
                (anyView scope_ on.tags (\slug -> offBtn model "av-on-one" slug (valueOf slug)))
            ]

        ( _, tags ) ->
            List.map (\slug -> offBtn model "av-on-chip" slug slug) tags


{-| What the view shown asks for itself, the same words with nothing to
press.
-}
ownView : Model -> TagFilter.Asked -> List (Html msg)
ownView model on =
    case ( on.scope, on.tags ) of
        ( Just scope_, _ :: _ :: _ ) ->
            [ Html.span [ class "av-on-any is-own" ] (anyView scope_ on.tags (\slug -> tagNamed model slug (valueOf slug))) ]

        ( _, tags ) ->
            List.map (tagChip model) tags


{-| "status: open or done", each value drawn by `value`.
-}
anyView : String -> List String -> (String -> Html msg) -> List (Html msg)
anyView scope_ tags value =
    let
        one i slug =
            if i == 0 then
                value slug

            else
                -- "or" never ends a line.
                Html.span [ class "av-on-or" ] [ Html.span [ class "av-on-word" ] [ Html.text " or " ], value slug ]
    in
    Html.span [ class "av-on-word" ] [ Html.text (scope_ ++ ": ") ] :: List.indexedMap one tags


anyOf : String -> List String -> String
anyOf scope_ tags =
    scope_ ++ ": " ++ String.join " or " (List.map valueOf tags)


{-| `open` of `status:open`.
-}
valueOf : String -> String
valueOf slug =
    case scope slug of
        Just s ->
            String.dropLeft (String.length s + 1) slug

        Nothing ->
            slug


{-| A tag that is on, under this name: a press takes it off.
-}
offBtn : Model -> String -> String -> String -> Html Msg
offBtn model look slug name =
    let
        ( color, gone ) =
            case ( knownTag model slug, model.tags ) of
                ( Just tag, _ ) ->
                    ( tag.color, False )

                ( Nothing, Got _ ) ->
                    ( "grey", True )

                ( Nothing, _ ) ->
                    ( "grey", False )
    in
    Html.button
        [ A.type_ "button"
        , class look
        , classList [ ( "is-gone", gone ) ]
        , id ("av-on-" ++ slug)
        , A.attribute "aria-label" ("Remove " ++ slug)
        , E.onClick (Unfilter slug)
        ]
        [ dot color, Html.span [ class "av-on-name" ] [ Html.text name ], Html.span [ class "av-on-x" ] [ Icon.icon "x-mark" Icon.S12 ] ]


docsColumn : Context -> Model -> List (Html Msg)
docsColumn ctx model =
    [ case model.list of
        Waiting ->
            Html.div [ class "av-sk-rows" ] (List.repeat 4 (Html.div [ class "av-skel av-kn-skel" ] []))

        Failed e ->
            if model.viewGone then
                Html.p [ class "av-sk-none", id "av-docs-none" ]
                    [ Html.text "No view at this address. "
                    , Html.a [ class "av-link-btn", A.href (Route.toPath ctx.config.pageBase (Route.Docs DocList)) ] [ Html.text "All docs" ]
                    ]

            else
                Html.p [ class "av-kn-refused", id "av-docs-error" ]
                    (if model.refused then
                        [ Html.text e ]

                     else
                        [ Html.text (e ++ " "), Html.button [ A.type_ "button", class "av-link-btn", id "av-docs-retry", E.onClick Retry ] [ Html.text "Retry" ] ]
                    )

        Got items ->
            Html.div
                [ class "av-sk-rows"
                , classList [ ( "is-settling", model.settling ) ]
                , id "av-docs-rows"
                , A.attribute "aria-busy"
                    (if model.settling then
                        "true"

                     else
                        "false"
                    )
                ]
                (Keyed.node "div" [] (List.map (\i -> ( i.slug, row ctx model (Route.docSlug model.at) i )) (drawn model))
                    :: noneRow model items
                )
    , if model.more /= Nothing then
        Html.button [ A.type_ "button", class "av-link-btn av-docs-more", id "av-docs-more", E.onClick More ]
            [ Html.text
                (if model.loadingMore then
                    "Loading..."

                 else
                    "Older docs"
                )
            ]

      else
        Html.text ""
    ]


{-| What an empty list says. With tags on, Clear is in the line over it.
-}
noneRow : Model -> List Item -> List (Html Msg)
noneRow model items =
    let
        none content =
            [ Html.p [ class "av-sk-none", id "av-docs-none" ] content ]
    in
    if model.filter /= [] then
        if items /= [] then
            []

        else
            none [ Html.text "No doc matches." ]

    else if model.viewSlug /= Nothing then
        if items == [] then
            none [ Html.text "No docs in this view." ]

        else
            []

    else if List.all .orientation items then
        none [ Html.text "No docs yet but the orientation. New doc starts one." ]

    else
        []


row : Context -> Model -> Maybe String -> Item -> Html Msg
row ctx model shown item =
    let
        on =
            Pins.has item.slug model.pins
    in
    -- The pin floats over the room the first line keeps for it, beside the
    -- link and not in it.
    Html.div [ class "av-doc-item" ]
        [ rowLink ctx model shown item
        , Pin.toggle { place = Pin.Row, id = rowPinId item.slug, name = Just item.title, on = on, press = Pin ADoc item.slug (not on) (rowPinId item.slug) }
        ]


rowLink : Context -> Model -> Maybe String -> Item -> Html Msg
rowLink ctx model shown item =
    Html.a
        [ class "av-doc-row"
        , classList [ ( "is-selected", shown == Just item.slug ), ( "is-orientation", item.orientation ) ]
        , id ("av-doc-row-" ++ item.slug)
        , A.href (Route.toPath ctx.config.pageBase (Route.Docs (DocPage item.slug)))
        ]
        ([ Html.span [ class "av-doc-row-title" ] [ Html.text item.title ] ]
            ++ [ Html.span [ class "av-doc-row-meta" ]
                    ((if item.orientation then
                        [ Html.span [ class "av-doc-first" ] [ Html.text "Agents read this first" ] ]

                      else
                        []
                     )
                        ++ List.map (tagChip model) item.tags
                        ++ [ Html.span [ class "av-doc-row-by" ] [ Html.text (Actor.writerName ctx.config item.by ++ ", " ++ WTime.ago ctx.now item.atMs) ] ]
                    )
               ]
        )


{-| A tag where it is worn: its colour's dot and its name. A tag no
longer known (renamed or deleted since an old version) is muted.
-}
tagChip : Model -> String -> Html msg
tagChip model slug =
    tagNamed model slug slug


{-| The same, under a name of its own (its scope is said beside it).
-}
tagNamed : Model -> String -> String -> Html msg
tagNamed model slug name =
    case knownTag model slug of
        Just tag ->
            Html.span [ class "av-doc-tag", A.attribute "data-tip" tag.description ] [ dot tag.color, Html.text name ]

        Nothing ->
            Html.span [ class "av-doc-tag is-gone", A.attribute "data-tip" "No tag has this name now" ] [ dot "grey", Html.text name ]


knownTag : Model -> String -> Maybe Tag
knownTag model slug =
    case model.tags of
        Got tags ->
            List.filter (\t -> t.slug == slug) tags |> List.head

        _ ->
            Nothing


dot : String -> Html msg
dot color =
    Html.span [ class ("av-doc-dot is-" ++ color), A.attribute "aria-hidden" "true" ] []


tagsColumn : Model -> List (Html Msg)
tagsColumn model =
    case model.tags of
        Waiting ->
            [ Html.div [ class "av-sk-rows" ] (List.repeat 4 (Html.div [ class "av-skel av-kn-skel" ] [])) ]

        Failed e ->
            [ Html.p [ class "av-kn-refused" ] [ Html.text e ] ]

        Got [] ->
            [ Html.p [ class "av-sk-none", id "av-tags-none" ] [ Html.text "No tags yet. A tag names a kind of doc; a colon makes a scope (status:done), one a doc." ] ]

        Got tags ->
            let
                group label members =
                    if members == [] then
                        []

                    else
                        Html.p [ class "av-group-head av-tags-group" ] [ Html.text label ]
                            :: List.map (tagRow model) members
            in
            [ Html.p [ class "av-kn-note av-tags-note" ] [ Html.text "A scoped tag (scope:value) allows one a doc." ]
            , Html.div [ class "av-sk-rows", id "av-tags-rows" ]
                (List.concatMap (\s -> group (s ++ ", one a doc") (List.filter (\t -> scope t.slug == Just s) tags)) (scopes (List.map .slug tags))
                    ++ group "No scope" (List.filter (\t -> scope t.slug == Nothing) tags)
                )
            ]


tagRow : Model -> Tag -> Html Msg
tagRow model tag =
    Html.button
        [ A.type_ "button"
        , class "av-doc-row av-tag-row"
        , classList [ ( "is-selected", Maybe.andThen .original model.tagForm |> Maybe.map .slug |> (==) (Just tag.slug) ) ]
        , id ("av-tag-row-" ++ tag.slug)
        , E.onClick (PickTag tag)
        ]
        [ Html.span [ class "av-doc-row-title av-tag-name" ] [ dot tag.color, Html.text tag.slug ]
        , Html.span [ class "av-doc-row-meta" ]
            [ Html.span [ class "av-tag-desc" ] [ Html.text tag.description ]
            , Html.span [ class "av-doc-row-by" ] [ Html.text (TagFilter.sum tag.count) ]
            ]
        ]



-- VIEW: THE DETAIL


{-| The detail: what the address names.
-}
detailView : Context -> Model -> List (Html Msg)
detailView ctx model =
    case model.at of
        DocList ->
            [ Html.div [ class "av-pane-empty", id "av-docs-pick" ]
                [ Html.div [ class "av-empty-words" ]
                    [ Html.p [ class "av-empty-title" ] [ Html.text "Pick a doc to read it" ]
                    , Html.p [] [ Html.text "Docs are this workspace's notes, written by people and agents. Every change is a version that says why it was made." ]
                    ]
                ]
            ]

        DocTags ->
            tagDetail ctx model

        DocNew ->
            editorView ctx model ""

        DocEdit slug ->
            editorView ctx model slug

        DocHistory slug ->
            historyView ctx model slug

        DocPage slug ->
            docView ctx model slug Nothing

        DocVersion slug n ->
            docView ctx model slug (Just n)

        DocView slug _ ->
            if boardShown model then
                boardPage ctx model slug

            else
                pickView

        ViewNew ->
            viewForm ctx model

        ViewEdit _ ->
            viewForm ctx model

        _ ->
            Q.detailView (qctx ctx) model.queries |> List.map (Html.map QueriesMsg)


head : Context -> { back : DocsAt, title : String, sub : String, action : Html Msg } -> Html Msg
head ctx h =
    Html.header [ class "av-head av-detail-head av-docs-detail-head" ]
        [ backLink ctx h.back
        , Html.div [ class "av-head-main" ]
            [ Html.h2 [ class "av-head-title av-rel-title" ] [ Html.text h.title ]
            , Html.div [ class "av-head-status" ] [ Html.span [ class "av-head-quiet", id "av-doc-head-sub" ] [ Html.text h.sub ] ]
            ]
        , Html.div [ class "av-docs-head-action" ] [ h.action ]
        ]


{-| A detail's way back, shown under 1024px, where it has the screen.
-}
backLink : Context -> DocsAt -> Html Msg
backLink ctx at =
    Html.a
        [ class "av-icon-btn av-back av-kn-back"
        , id "av-doc-back"
        , A.href (Route.toPath ctx.config.pageBase (Route.Docs at))
        , A.attribute "aria-label" "Back"
        , A.attribute "data-tip" "Back"
        ]
        [ Icon.icon "chevron-left" Icon.S20 ]


byLine : Context -> By -> Int -> String
byLine ctx by at =
    Actor.writerName ctx.config by ++ ", " ++ WTime.ago ctx.now at


{-| Who wrote a version and when, plainly (decision 12): the name with
PERSON and the role then, or AGENT and for whom; then when.
-}
byView : Context -> By -> Int -> List (Html msg)
byView ctx by at =
    [ Actor.writerView ctx.config by, Html.text (", " ++ WTime.ago ctx.now at) ]


docView : Context -> Model -> String -> Maybe Int -> List (Html Msg)
docView ctx model slug version =
    case model.doc of
        Got d ->
            let
                old =
                    version /= Nothing && d.version /= d.latest

                path at =
                    Route.toPath ctx.config.pageBase (Route.Docs at)
            in
            [ head ctx
                { back = railAt model
                , title = "Doc"
                , sub =
                    if old then
                        "Reading v" ++ String.fromInt d.version ++ " of " ++ String.fromInt d.latest

                    else
                        "v" ++ String.fromInt d.version ++ " · " ++ byLine ctx d.by d.atMs
                , action =
                    if d.deleted then
                        Html.text ""

                    else if old then
                        docPin model d.slug

                    else
                        Html.div [ class "av-head-acts" ]
                            [ docPin model d.slug
                            , Html.a [ class "av-btn-primary", id "av-doc-edit", A.href (path (DocEdit slug)) ]
                                [ Html.text
                                    -- A draft of it is kept (in this visit, or on the device).
                                    (if Dict.get slug model.drafts |> Maybe.map (\had -> worded_ had && not had.unkept) |> Maybe.withDefault (Dict.member slug model.keptBack) then
                                        "Edit draft"

                                     else
                                        "Edit"
                                    )
                                ]
                            ]
                }
            , Html.div [ class "av-log av-detail-log", id "av-doc-page" ]
                [ Html.article [ class "av-detail av-doc av-doc-card", id "av-doc-card" ]
                    ([ newerBanner ctx model d
                     , if old then
                        Html.div [ class "av-doc-old", id "av-doc-old" ]
                            [ Html.p [ class "av-doc-old-line" ]
                                [ Html.strong [] [ Html.text ("You are reading v" ++ String.fromInt d.version ++ " of " ++ String.fromInt d.latest) ]
                                , Html.text ", saved by "
                                , Html.span [] (byView ctx d.by d.atMs)
                                , Html.text "."
                                ]
                            , Html.p [ class "av-doc-old-line" ] [ Html.strong [] [ Html.text "Why: " ], Html.text d.why ]
                            , Html.div [ class "av-doc-old-acts" ]
                                [ Html.button [ A.type_ "button", class "av-btn-primary", id "av-doc-restore", A.disabled model.acting, E.onClick (Restore d.version) ]
                                    [ Html.text ("Restore v" ++ String.fromInt d.version) ]
                                , Html.a [ class "av-link-btn", id "av-doc-latest", A.href (path (DocPage slug)) ]
                                    [ Html.text ("Back to v" ++ String.fromInt d.latest ++ ", the latest") ]
                                ]
                            , actError model
                            ]

                       else
                        Html.text ""
                     , if d.deleted && not old then
                        Html.div [ class "av-doc-old", id "av-doc-deleted" ]
                            [ Html.p [ class "av-doc-old-line" ] [ Html.strong [] [ Html.text "Deleted. " ], Html.text ("Why: " ++ d.why) ]
                            , Html.div [ class "av-doc-old-acts" ]
                                [ Html.button [ A.type_ "button", class "av-btn-secondary", id "av-doc-undelete", A.disabled model.acting, E.onClick Undelete ] [ Html.text "Bring it back" ] ]
                            , actError model
                            ]

                       else
                        Html.text ""
                     , Html.header [ class "av-doc-head" ]
                        [ Html.h1 [ class "av-doc-title", id "av-doc-title" ] [ Html.text d.title ]
                        , Html.p [ class "av-doc-tags" ]
                            ((if d.orientation then
                                [ Html.span [ class "av-doc-first" ] [ Html.text "Agents read this first" ] ]

                              else
                                []
                             )
                                ++ List.map (tagChip model) d.tags
                            )
                        , Html.p [ class "av-doc-meta av-doc-version", id "av-doc-version" ]
                            [ Html.strong [] [ Html.text ("v" ++ String.fromInt d.version) ]
                            , Html.text " · "
                            , Html.span [ id "av-doc-by" ] (byView ctx d.by d.atMs)
                            , Html.text " · "
                            , Html.a [ class "av-doc-history-link", id "av-doc-history", A.href (path (DocHistory slug)) ]
                                [ Html.text ("History (" ++ String.fromInt d.latest ++ ")") ]
                            ]
                        , Html.p [ class "av-doc-why", id "av-doc-why-line" ] [ Html.text d.why ]
                        ]
                     , answersView d
                     , Html.div [ class "av-md", id "av-doc-body" ] (Markdown.viewMarked { chart = chartOf ctx model, words = Text.viewLinks ctx.config.pageBase d.links } d.body)
                     , mentionsView ctx d
                     ]
                        ++ (if old || d.deleted then
                                []

                            else
                                [ deleteView model d ]
                           )
                    )
                ]
            ]

        Failed e ->
            [ head ctx { back = railAt model, title = "Doc", sub = "", action = Html.text "" }
            , Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.p [ class "av-kn-refused", id "av-doc-error" ] [ Html.text e ] ] ]
            ]

        Waiting ->
            skeleton ctx model


skeleton : Context -> Model -> List (Html Msg)
skeleton ctx model =
    [ head ctx { back = railAt model, title = "Doc", sub = "", action = Html.text "" }
    , Html.div [ class "av-log av-detail-log" ]
        [ Html.div [ class "av-detail" ] [ Html.div [ class "av-skel av-kn-skel" ] [], Html.div [ class "av-skel av-kn-skel" ] [] ] ]
    ]


actError : Model -> Html msg
actError model =
    case model.actError of
        Just e ->
            Html.p [ class "av-kn-refused", id "av-doc-act-error" ] [ Html.text e ]

        Nothing ->
            Html.text ""


newerBanner : Context -> Model -> Doc -> Html Msg
newerBanner _ model d =
    case model.newer of
        Just ( slug, v ) ->
            if slug == d.slug then
                Html.div [ class "av-doc-newer", id "av-doc-newer", A.attribute "role" "status" ]
                    [ Html.text ("A newer version exists (v" ++ String.fromInt v ++ "). ")
                    , Html.button [ A.type_ "button", class "av-link-btn", id "av-doc-read-newer", E.onClick ReadNewer ] [ Html.text "Read it" ]
                    ]

            else
                Html.text ""

        Nothing ->
            Html.text ""


{-| The quiet end of a doc: Delete, which asks why first. The
orientation says it cannot be deleted instead.
-}
deleteView : Model -> Doc -> Html Msg
deleteView model d =
    Html.footer [ class "av-doc-foot" ]
        [ if d.orientation then
            Html.p [ class "av-doc-meta", id "av-doc-kept" ] [ Html.text "The orientation cannot be deleted: every app has one, and the agents read it first." ]

          else
            case model.deleting of
                Nothing ->
                    Html.button [ A.type_ "button", class "av-link-btn av-doc-delete", id "av-doc-delete", E.onClick AskDelete ] [ Html.text "Delete this doc" ]

                Just p ->
                    Html.div [ class "av-doc-delete-ask", id "av-doc-delete-ask" ]
                        [ Html.label [ class "av-doc-label", A.for "av-doc-delete-why" ] [ Html.text "Why delete it? (kept in its history)" ]
                        , Html.div [ class "av-doc-delete-row" ]
                            [ Html.input [ id "av-doc-delete-why", class "av-input av-doc-field", A.value p.why, A.maxlength 500, E.onInput DeleteWhy ] []
                            , Html.button [ A.type_ "button", class "av-btn-secondary", id "av-doc-delete-go", A.disabled p.busy, E.onClick Delete ] [ Html.text "Delete" ]
                            , Html.button [ A.type_ "button", class "av-link-btn", E.onClick CancelDelete ] [ Html.text "Cancel" ]
                            ]
                        , Html.p [ class "av-doc-error-line", id "av-doc-delete-error" ] [ Html.text (Maybe.withDefault "" p.error) ]
                        ]
        ]


historyView : Context -> Model -> String -> List (Html Msg)
historyView ctx model slug =
    let
        path at =
            Route.toPath ctx.config.pageBase (Route.Docs at)
    in
    case model.history of
        Got h ->
            [ head ctx
                { back = DocPage slug
                , title = "History"
                , sub = h.title ++ " · " ++ String.fromInt h.latest ++ " versions"
                , action =
                    if h.deleted then
                        Html.text ""

                    else
                        docPin model h.slug
                }
            , Html.div [ class "av-log av-detail-log", id "av-doc-history-page" ]
                [ Html.ol [ class "av-detail av-doc-history", id "av-doc-versions" ]
                    (List.map
                        (\v ->
                            Html.li [ class "av-doc-ver", id ("av-doc-ver-" ++ String.fromInt v.version) ]
                                [ Html.span [ class "av-doc-ver-n" ]
                                    [ Html.text ("v" ++ String.fromInt v.version)
                                    , if v.version == h.latest then
                                        Html.span [ class "av-doc-ver-now" ] [ Html.text "now" ]

                                      else
                                        Html.text ""
                                    ]
                                , Html.div [ class "av-doc-ver-main" ]
                                    [ Html.p [ class "av-doc-ver-why" ] [ Html.text v.why ]
                                    , Html.p [ class "av-doc-meta" ]
                                        ([ Actor.writerSeen ctx.config ctx.faces v.by, Html.text (", " ++ WTime.ago ctx.now v.atMs) ]
                                            ++ (if v.deleted then
                                                    [ Html.text " · deleted" ]

                                                else
                                                    []
                                               )
                                            ++ (if v.version == h.latest then
                                                    []

                                                else
                                                    [ Html.text " · "
                                                    , Html.a [ class "av-doc-ver-open", A.href (path (DocVersion slug v.version)) ] [ Html.text "Open" ]
                                                    ]
                                               )
                                        )
                                    ]
                                ]
                        )
                        h.versions
                    )
                ]
            ]

        Failed e ->
            [ head ctx { back = DocPage slug, title = "History", sub = "", action = Html.text "" }
            , Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.p [ class "av-kn-refused" ] [ Html.text e ] ] ]
            ]

        Waiting ->
            [ head ctx { back = DocPage slug, title = "History", sub = "", action = Html.text "" }
            , Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.div [ class "av-skel av-kn-skel" ] [] ] ]
            ]


{-| The editor: the title, the tags, the text beside its preview (tabs
under 1024px), the why and Save at its foot.
-}
editorView : Context -> Model -> String -> List (Html Msg)
editorView ctx model key =
    case Dict.get key model.drafts of
        Nothing ->
            case model.doc of
                Failed e ->
                    [ head ctx { back = railAt model, title = "Editing", sub = "", action = Html.text "" }
                    , Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.p [ class "av-kn-refused" ] [ Html.text e ] ] ]
                    ]

                _ ->
                    skeleton ctx model

        Just d ->
            let
                isNew =
                    d.slug == Nothing

                docTitle =
                    case model.doc of
                        Got doc ->
                            doc.title

                        _ ->
                            ""

                closeLabel =
                    if not (worded_ d) then
                        "Close"

                    else if d.unkept then
                        "Close. Your draft is not saved on this device"

                    else
                        "Close. Your draft is kept"

                saveLabel =
                    if isNew then
                        "Save"

                    else
                        "Save v" ++ String.fromInt (d.base + 1)

                tab on label value =
                    Html.button
                        [ A.type_ "button"
                        , class "av-seg-btn"
                        , classList [ ( "is-on", on ) ]
                        , A.attribute "aria-pressed"
                            (if on then
                                "true"

                             else
                                "false"
                            )
                        , E.onClick (DraftPreview value)
                        ]
                        [ Html.text label ]
            in
            [ Html.header [ class "av-head av-detail-head av-docs-detail-head" ]
                [ Html.button
                    [ A.type_ "button"
                    , class "av-icon-btn av-back av-doc-close"
                    , id "av-doc-discard"
                    , A.attribute "aria-label" closeLabel
                    , A.attribute "data-tip" closeLabel
                    , E.onClick Discard
                    ]
                    [ Icon.icon "x-mark" Icon.S20 ]
                , Html.div [ class "av-head-main" ]
                    [ Html.h2 [ class "av-head-title av-rel-title" ]
                        [ Html.text
                            (if isNew then
                                "New doc"

                             else
                                "Editing"
                            )
                        ]
                    , Html.div [ class "av-head-status" ]
                        [ Html.span [ class "av-head-quiet", id "av-doc-head-sub" ]
                            [ Html.text
                                (if isNew then
                                    "Version 1 when saved"

                                 else
                                    docTitle ++ " · from v" ++ String.fromInt d.base
                                )
                            ]
                        ]
                    ]
                ]
            , Html.div [ class "av-doc-editor", classList [ ( "is-preview", d.preview ) ], id "av-doc-editor" ]
                [ Html.div [ class "av-doc-edit-top" ]
                    [ -- (The line under it says a newer version itself,
                      -- once the doc is read again: one message.)
                      if movedOf model d == Nothing then
                        newerBanner ctx model { emptyDoc | slug = Maybe.withDefault "" d.slug }

                      else
                        Html.text ""
                    , keptLine ctx model d
                    , Html.label [ class "av-sr-only", A.for "av-doc-title-input" ] [ Html.text "Title" ]
                    , Field.view
                        { id = "av-doc-title-input"
                        , kind = Field.Words
                        , named = Field.ByLabel
                        , look = "av-input av-doc-title-input"
                        , value = d.title
                        , onInput = DraftTitle
                        , attrs = [ A.placeholder "Title", A.maxlength 200 ]
                        }
                    , case model.tags of
                        Got tags ->
                            Html.div [ class "av-doc-pick-tags", A.attribute "aria-label" "Tags" ]
                                (List.map
                                    (\t ->
                                        let
                                            on =
                                                List.member t.slug d.tags
                                        in
                                        Html.button
                                            [ A.type_ "button"
                                            , class "av-doc-filter"
                                            , classList [ ( "is-on", on ) ]
                                            , A.attribute "aria-pressed"
                                                (if on then
                                                    "true"

                                                 else
                                                    "false"
                                                )
                                            , A.attribute "data-tip" t.description
                                            , E.onClick (DraftTag t.slug)
                                            ]
                                            [ dot t.color, Html.text t.slug ]
                                    )
                                    tags
                                    ++ List.map (\gone -> tagChip model gone) (List.filter (\s -> knownTag model s == Nothing) d.tags)
                                )

                        _ ->
                            Html.text ""
                    , Html.label [ class "av-doc-label av-doc-questions-label", A.for "av-doc-questions" ] [ Html.text "Answers: the questions it answers, one a line" ]
                    , TextArea.view
                        { id = "av-doc-questions"
                        , kind = Field.Words
                        , named = Field.ByLabel
                        , look = "av-input av-doc-questions"
                        , grow = TextArea.Grows { from = 2 }
                        , value = d.questions
                        , onInput = DraftQuestions
                        , attrs = [ A.placeholder "How many users signed up last week?" ]
                        }
                    , Html.div [ class "av-seg av-doc-tabs" ] [ tab (not d.preview) "Write" False, tab d.preview "Preview" True ]
                    ]
                , Html.div [ class "av-doc-split" ]
                    [ Html.label [ class "av-sr-only", A.for "av-doc-body-input" ] [ Html.text "Text, in Markdown" ]
                    , TextArea.view
                        { id = "av-doc-body-input"
                        , kind = Field.Words
                        , named = Field.ByLabel
                        , look = "av-doc-text"
                        , grow = TextArea.Fills
                        , value = d.body
                        , onInput = DraftBody
                        , attrs = []
                        }
                    , Html.div [ class "av-doc-preview av-doc", id "av-doc-preview" ]
                        [ Html.div [ class "av-md" ] (Markdown.viewWith (chartOf ctx model) d.body) ]
                    ]
                , Html.div [ class "av-doc-save" ]
                    [ Html.label [ class "av-sr-only", A.for "av-doc-why" ] [ Html.text "Why this change (kept in the history)" ]
                    , Field.view
                        { id = "av-doc-why"
                        , kind = Field.Words
                        , named = Field.ByLabel
                        , look = "av-input av-doc-why-input"
                        , value = d.why
                        , onInput = DraftWhy
                        , attrs = [ A.placeholder "Why this change, in a line (kept in the history)", A.maxlength 500 ]
                        }
                    , Html.button [ A.type_ "button", class "av-btn-primary", id "av-doc-save", A.disabled d.busy, E.onClick Save ] [ Html.text saveLabel ]
                    ]
                , Html.p [ class "av-doc-error-line", id "av-doc-save-error", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" d.error) ]
                ]
            ]


{-| Over an editor holding a draft from before (read back from the device,
or left by Close): said in a line, with when it was kept if that is more
than a day ago, and Discard draft. When the saved doc moved on since the
draft began: that, a link to read the new version, and "Keep my words on
v2" with what it will do (the save will not overwrite anything until the
person chooses that); the same whenever the doc moved on, with the
editor open too. A doc deleted since says so. Words the device could not
keep say that. After Discard draft, for as long as the editor stays open
and untouched: Undo.
-}
keptLine : Context -> Model -> Draft -> Html Msg
keptLine ctx model d =
    let
        saved =
            savedOf model d

        line =
            Html.div [ class "av-doc-newer av-doc-draft-kept", id "av-doc-draft-kept", A.attribute "role" "status" ]

        -- Only with the saved doc at hand: there is something to show in
        -- the draft's place, and to undo to.
        discard =
            if worded_ d && (d.slug == Nothing || saved /= Nothing) then
                Html.button [ A.type_ "button", class "av-link-btn", id "av-doc-draft-discard", E.onClick DiscardDraft ] [ Html.text "Discard draft" ]

            else
                Html.text ""

        yours =
            if d.unkept then
                "Your draft is not saved on this device: storage is full or blocked. "

            else
                "Your draft, kept on this device"
                    ++ (if DocDraft.old { now = ctx.now, at = d.keptAt } then
                            " " ++ WTime.ago ctx.now d.keptAt

                        else
                            ""
                       )
                    ++ ". "
    in
    case ( d.discarded, Maybe.map .deleted saved, movedOf model d ) of
        ( Just _, _, _ ) ->
            line
                [ Html.text "Draft discarded. "
                , Html.button [ A.type_ "button", class "av-link-btn", id "av-doc-draft-undo", E.onClick UndoDiscard ] [ Html.text "Undo" ]
                ]

        ( Nothing, Just True, _ ) ->
            line
                [ Html.text
                    (if not (worded_ d) then
                        "This doc was deleted. "

                     else if d.unkept then
                        "This doc was deleted. " ++ yours ++ "Copy what you need. "

                     else
                        "This doc was deleted. Your draft is kept: copy what you need. "
                    )
                , discard
                ]

        ( Nothing, _, Just ( from, to ) ) ->
            let
                v =
                    "v" ++ String.fromInt to
            in
            line
                [ Html.text (yours ++ "It began from v" ++ String.fromInt from ++ " and the doc is now at " ++ v ++ ", so it cannot be saved as it is. ")
                , Html.a [ class "av-link-btn", id "av-doc-draft-read", A.href (Route.toPath ctx.config.pageBase (Route.Docs (DocPage (Maybe.withDefault "" d.slug)))) ] [ Html.text ("Read " ++ v) ]
                , Html.text " or "
                , Html.button [ A.type_ "button", class "av-link-btn", id "av-doc-draft-onto", E.onClick KeepOnLatest ] [ Html.text ("Keep my words on " ++ v) ]
                , Html.text (": saving will then replace " ++ v ++ " with your draft. ")
                , discard
                ]

        _ ->
            if d.restored || (d.unkept && worded_ d) then
                line [ Html.text yours, discard ]

            else
                Html.text ""


{-| The saved doc an editor's draft is of, when it is at hand.
-}
savedOf : Model -> Draft -> Maybe Doc
savedOf model d =
    case model.doc of
        Got doc ->
            if Just doc.slug == d.slug then
                Just doc

            else
                Nothing

        _ ->
            Nothing


{-| The saved doc moved on since the draft began (whenever that is so:
read back from the device, or while the editor was open).
-}
movedOf : Model -> Draft -> Maybe ( Int, Int )
movedOf model d =
    DocDraft.moved { base = d.base, saved = savedOf model d |> Maybe.map .version }


{-| The questions a doc answers, under its head: "Answers", each a line.
-}
answersView : Doc -> Html Msg
answersView d =
    if d.questions == [] then
        Html.text ""

    else
        Html.section [ class "av-doc-answers", id "av-doc-answers", A.attribute "aria-label" "Questions this doc answers" ]
            [ Html.h2 [ class "av-doc-aside-title" ] [ Html.text "Answers" ]
            , Html.ul [] (List.map (\q -> Html.li [] [ Html.text q ]) d.questions)
            ]


{-| Where a doc is mentioned: threads and releases, newest first.
-}
mentionsView : Context -> Doc -> Html Msg
mentionsView ctx d =
    if d.mentions == [] then
        Html.text ""

    else
        Html.section [ class "av-doc-mentions", id "av-doc-mentions", A.attribute "aria-label" "Mentioned in" ]
            [ Html.h2 [ class "av-doc-aside-title" ] [ Html.text "Mentioned in" ]
            , Html.ul []
                (List.map
                    (\m ->
                        Html.li []
                            [ if m.kind == "release" then
                                Html.a [ class "av-ref", A.href (Route.toPath ctx.config.pageBase (Route.Release m.label)) ] [ Html.text ("Release " ++ m.label) ]

                              else
                                Html.a [ class "av-ref", A.href (Route.toPath ctx.config.pageBase (Route.Thread m.id)) ] [ Html.text ("#" ++ m.label) ]
                            ]
                    )
                    d.mentions
                )
            ]


emptyDoc : Doc
emptyDoc =
    { slug = "", title = "", body = "", tags = [], version = 0, latest = 0, orientation = False, deleted = False, why = "", by = { kind = "", id = Nothing, name = "", role = Nothing, for = Nothing }, atMs = 0, questions = [], mentions = [], links = [], pinned = Nothing }


tagDetail : Context -> Model -> List (Html Msg)
tagDetail ctx model =
    case model.tagForm of
        Nothing ->
            [ Html.div [ class "av-pane-empty", id "av-tags-pick" ]
                [ Html.div [ class "av-empty-words" ]
                    [ Html.p [ class "av-empty-title" ] [ Html.text "Pick a tag to change it" ]
                    , Html.p [] [ Html.text "Every tag says what it means; agents read that too. A colon makes a scope: a doc carries at most one status: tag." ]
                    ]
                ]
            ]

        Just f ->
            let
                isNew =
                    f.original == Nothing

                count =
                    Maybe.map .count f.original |> Maybe.withDefault 0
            in
            [ Html.header [ class "av-head av-detail-head av-docs-detail-head" ]
                [ Html.button
                    [ A.type_ "button"
                    , class "av-icon-btn av-back av-kn-back"
                    , id "av-tag-close"
                    , E.onClick CloseTag
                    , A.attribute "aria-label" "Tags"
                    , A.attribute "data-tip" "Tags"
                    ]
                    [ Icon.icon "chevron-left" Icon.S20 ]
                , Html.div [ class "av-head-main" ]
                    [ Html.h2 [ class "av-head-title av-rel-title" ]
                        [ Html.text
                            (if isNew then
                                "New tag"

                             else
                                f.slug
                            )
                        ]
                    , Html.div [ class "av-head-status" ]
                        [ Html.span [ class "av-head-quiet" ]
                            [ Html.text
                                (if isNew then
                                    "A name, what it means, a colour"

                                 else
                                    "Tag · " ++ TagFilter.sum count
                                )
                            ]
                        ]
                    ]
                , Html.div [ class "av-docs-head-action" ]
                    [ Html.button [ A.type_ "button", class "av-btn-primary", id "av-tag-save", A.disabled f.busy, E.onClick SaveTag ] [ Html.text "Save" ] ]
                ]
            , Html.div [ class "av-log av-detail-log", id "av-tag-page" ]
                [ Html.div [ class "av-detail av-doc av-tag-form" ]
                    [ Html.label [ class "av-doc-label", A.for "av-tag-slug" ] [ Html.text "Name" ]
                    , Field.view { id = "av-tag-slug", kind = Field.Code, named = Field.ByLabel, look = "av-input av-doc-field", value = f.slug, onInput = TagSlug, attrs = [ A.maxlength 65 ] }
                    , Html.p [ class "av-doc-meta av-doc-hint" ]
                        [ Html.text
                            (if isNew then
                                "Lowercase letters, digits and hyphens. A colon makes a scope: a doc carries at most one status: tag."

                             else
                                "A new name is written on every doc's current version; older versions keep the name they had."
                            )
                        ]
                    , Html.label [ class "av-doc-label", A.for "av-tag-desc" ] [ Html.text "What it means" ]
                    , Field.view { id = "av-tag-desc", kind = Field.Words, named = Field.ByLabel, look = "av-input av-doc-field", value = f.description, onInput = TagDescription, attrs = [ A.maxlength 280 ] }
                    , Html.p [ class "av-doc-meta av-doc-hint" ] [ Html.text "Shown beside the tag everywhere; agents read it too." ]
                    , Html.p [ class "av-doc-label", id "av-tag-color-label" ] [ Html.text "Colour" ]
                    , Html.div [ class "av-tag-colors", A.attribute "role" "radiogroup", A.attribute "aria-labelledby" "av-tag-color-label" ]
                        (List.map
                            (\c ->
                                Html.button
                                    [ A.type_ "button"
                                    , class ("av-tag-color is-" ++ c)
                                    , classList [ ( "is-on", c == f.color ) ]
                                    , A.attribute "role" "radio"
                                    , A.attribute "aria-checked"
                                        (if c == f.color then
                                            "true"

                                         else
                                            "false"
                                        )
                                    , A.attribute "aria-label" c
                                    , A.attribute "data-tip" c
                                    , E.onClick (TagColor c)
                                    ]
                                    []
                            )
                            colors
                        )
                    , Html.label [ class "av-doc-label", A.for "av-tag-position" ] [ Html.text "Place in its scope" ]
                    , Html.input
                        [ id "av-tag-position"
                        , class "av-input av-doc-field av-tag-position"
                        , A.type_ "text"
                        , A.attribute "inputmode" "numeric"
                        , A.attribute "pattern" "[0-9]*"
                        , A.maxlength 3
                        , A.placeholder "By name"
                        , A.value f.position
                        , E.onInput TagPosition
                        ]
                        []
                    , Html.p [ class "av-doc-meta av-doc-hint" ] [ Html.text "0 to 999, lowest first: a board's columns and the tag lists go in this order. Empty: by name, after the numbered ones." ]
                    , Html.p [ class "av-doc-error-line", id "av-tag-error", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" f.error) ]
                    , if isNew then
                        Html.text ""

                      else if f.deleting then
                        Html.p [ class "av-doc-meta av-tag-delete" ]
                            [ Html.text ("Delete " ++ f.slug ++ "? It comes off " ++ TagFilter.sum count ++ "; older versions keep it. ")
                            , Html.button [ A.type_ "button", class "av-link-btn av-danger-link", id "av-tag-delete-go", A.disabled f.busy, E.onClick DeleteTag ] [ Html.text "Delete" ]
                            , Html.button [ A.type_ "button", class "av-link-btn", E.onClick (AskDeleteTag False) ] [ Html.text "Cancel" ]
                            ]

                      else
                        Html.p [ class "av-doc-meta av-tag-delete" ]
                            [ Html.button [ A.type_ "button", class "av-link-btn av-danger-link", id "av-tag-delete", E.onClick (AskDeleteTag True) ] [ Html.text "Delete this tag" ]
                            , Html.text (" · removes it from " ++ TagFilter.sum count)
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
        Saved _ r ->
            Api.lost "a doc was not saved" r

        Acted r ->
            Api.lost "a doc was not changed" r

        TagSaved r ->
            Api.lost "a tag was not saved" r

        TagDeleted r ->
            Api.lost "a tag was not deleted" r

        PinSaid _ _ on r ->
            Api.lost
                (if on then
                    "a pin was not put on"

                 else
                    "a pin was not taken off"
                )
                r

        ViewsMsg m ->
            V.lost m

        QueriesMsg m ->
            Q.lost m

        _ ->
            Nothing
