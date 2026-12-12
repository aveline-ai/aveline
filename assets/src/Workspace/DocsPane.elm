module Workspace.DocsPane exposing
    ( By
    , Context
    , Doc
    , Draft
    , History
    , Item
    , Model
    , Msg(..)
    , Tag
    , boardShown
    , columnView
    , detailOpen
    , detailView
    , docChanged
    , editing
    , init
    , itemDecoder
    , searchPause
    , show
    , title
    , unsaved
    , update
    )

{-| Docs (`<pageBase>/docs`; docs/client.md, "Docs"): this app's own
notes, written by people and agents alike, every save a version with the
reason for it.

The column: Docs | Tags, and the one New button; on Docs a search, the
tags as filters and the list (the orientation pinned first, "Agents read
this first"); on Tags the tags by scope. The detail: a doc read like a
README (the title, its tags, the version, who and when, a link to its
history and the latest version's why under it); an old version, read
only, with Restore; the history, each version's why its main line; the
editor (the title, the tags, a textarea beside a preview drawn by the
same renderer, side by side from 1024px and as Write | Preview tabs
under it, the why required beside Save); a tag's form.

Every text is drawn as text (`Workspace.Markdown`), never as HTML. A
draft is kept while the page is up (leaving the editor and coming back
finds it), and while one has unsaved words the page asks the browser to
warn before the tab closes (`Context.guard`). A write elsewhere is said
on the lobby: an open doc then says a newer version exists, and nothing
moves under the reader.

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Json.Decode as D
import Json.Encode as Enc
import Process
import Task
import Workspace.Actor as Actor
import Workspace.Config exposing (Config)
import Workspace.Found as Found
import Workspace.Http as Api
import Workspace.Icon as Icon
import Workspace.Markdown as Markdown
import Workspace.QueriesPane as Q
import Workspace.Route as Route exposing (DocsAt(..))
import Workspace.Text as Text
import Workspace.Time as WTime
import Workspace.Views as V



-- TYPES


{-| What the page tells the pane: where things are, the time, and two
of its ports (the focus; the unsaved-words guard).
-}
type alias Context =
    { config : Config
    , now : Int
    , focus : String -> Cmd Msg
    , guard : Bool -> Cmd Msg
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

    -- A search's: the questions that matched, then the snippets of the
    -- body (none on a plain list, and from a server before 0.14.2).
    , matchedQuestions : List (List String)
    , snippets : List Found.Snippet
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
    }


{-| Where a doc is mentioned: a thread (its id and title) or a release
(its version).
-}
type alias Mention =
    { kind : String, id : Int, label : String }


{-| A doc whose questions matched a search, with the question.
-}
type alias Answer =
    { slug : String, title : String, question : String }


type alias Version =
    { version : Int, deleted : Bool, why : String, by : By, atMs : Int }


type alias History =
    { slug : String
    , title : String
    , latest : Int
    , versions : List Version
    , more : Maybe Int
    }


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
    , query : String
    , filter : List String
    , asked : Int
    , list : Load (List Item)

    -- The docs whose questions match the search, shown above the list.
    , answers : List Answer
    , more : Maybe String
    , loadingMore : Bool
    , tags : Load (List Tag)
    , doc : Load Doc
    , docKey : Maybe ( String, Maybe Int )
    , history : Load History
    , newer : Maybe ( String, Int )
    , drafts : Dict String Draft
    , deleting : Maybe Prompt
    , acting : Bool
    , actError : Maybe String
    , tagForm : Maybe TagForm
    , queries : Q.Model
    , views : V.Model
    , viewSlug : Maybe String
    }


type Msg
    = GotList Int Bool (Result Api.Error ( List Item, Maybe String, List Answer ))
    | GotTags (Result Api.Error (List Tag))
    | GotDoc ( String, Maybe Int ) (Result Api.Error Doc)
    | GotHistory String (Result Api.Error History)
    | Typed String
    | Settled Int
    | Filter String
    | More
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
    | DeleteTag
    | TagDeleted (Result Api.Error ())


colors : List String
colors =
    [ "grey", "blue", "green", "amber", "red", "pink", "violet", "ink" ]



-- INIT AND ADDRESSES


init : Context -> DocsAt -> ( Model, Cmd Msg )
init ctx at =
    let
        model =
            { at = DocList
            , query = ""
            , filter = []
            , asked = 0
            , list = Waiting
            , answers = []
            , more = Nothing
            , loadingMore = False
            , tags = Waiting
            , doc = Waiting
            , docKey = Nothing
            , history = Waiting
            , newer = Nothing
            , drafts = Dict.empty
            , deleting = Nothing
            , acting = False
            , actError = Nothing
            , tagForm = Nothing
            , queries = Q.init
            , views = Tuple.first (V.init (vctx ctx))
            , viewSlug = Nothing
            }

        ( shown, cmd ) =
            show ctx at model
    in
    ( shown, Cmd.batch [ fetchList ctx shown False, fetchTags ctx, cmd, Cmd.map ViewsMsg (Tuple.second (V.init (vctx ctx))) ] )


{-| Another docs address while the pane is up: the list and the drafts
stay.
-}
show : Context -> DocsAt -> Model -> ( Model, Cmd Msg )
show ctx at model00 =
    let
        -- The list follows the view the address names (All docs: none).
        wanted =
            case at of
                DocView slug _ ->
                    Just slug

                DocList ->
                    Nothing

                _ ->
                    model00.viewSlug

        ( viewed, viewCmd ) =
            V.show (vctx ctx) at model00.views

        model0 =
            { model00
                | viewSlug = wanted
                , views = viewed
                , asked =
                    model00.asked
                        + (if wanted /= model00.viewSlug then
                            1

                           else
                            0
                          )
            }

        listCmd =
            if wanted /= model00.viewSlug then
                fetchList ctx model0 False

            else
                Cmd.none

        ( done, cmd ) =
            showRoute ctx at model0
    in
    ( done, Cmd.batch [ cmd, listCmd, Cmd.map ViewsMsg viewCmd ] )


vctx : Context -> V.Context
vctx ctx =
    { config = ctx.config, now = ctx.now }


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
            { model0 | at = at, deleting = Nothing, actError = Nothing }

        doc key =
            if model.docKey == Just key then
                ( model, Cmd.none )

            else
                ( { model | doc = Waiting, docKey = Just key, newer = Nothing }, fetchDoc ctx key )
    in
    case at of
        DocNew ->
            ( { model
                | drafts =
                    if Dict.member "" model.drafts then
                        model.drafts

                    else
                        Dict.insert "" (blank Nothing 0 "" "" []) model.drafts
              }
            , ctx.focus "av-doc-title-input"
            )

        DocPage slug ->
            doc ( slug, Nothing )

        DocVersion slug n ->
            doc ( slug, Just n )

        DocEdit slug ->
            -- The latest is read again, so a draft begun now starts from it.
            ( { model | doc = Waiting, docKey = Just ( slug, Nothing ), newer = Nothing }, fetchDoc ctx ( slug, Nothing ) )

        DocHistory slug ->
            ( { model | history = Waiting }, fetchHistory ctx slug )

        DocTags ->
            ( model, Cmd.none )

        DocList ->
            ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


blank : Maybe String -> Int -> String -> String -> List String -> Draft
blank slug base t body tags =
    { slug = slug, base = base, title = t, body = body, tags = tags, questions = "", why = "", preview = False, busy = False, error = Nothing, changed = False }


draftKey : DocsAt -> Maybe String
draftKey at =
    case at of
        DocNew ->
            Just ""

        DocEdit slug ->
            Just slug

        _ ->
            Nothing


{-| Whether any draft has words not saved (the page's guard).
-}
unsaved : Model -> Bool
unsaved model =
    Dict.values model.drafts |> List.any .changed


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


title : Model -> String
title model =
    case ( model.at, model.doc ) of
        ( DocTags, _ ) ->
            "Tags"

        ( other, _ ) ->
            if Q.onQueries other then
                Q.title model.queries

            else
                pageTitle model


pageTitle : Model -> String
pageTitle model =
    case ( model.at, model.doc ) of
        ( DocNew, _ ) ->
            "New doc"

        ( DocList, _ ) ->
            "Docs"

        ( _, Got d ) ->
            d.title

        _ ->
            "Docs"



-- HTTP


fetchList : Context -> Model -> Bool -> Cmd Msg
fetchList ctx model more =
    let
        q =
            [ if String.trim model.query == "" then
                Nothing

              else
                Just ("q=" ++ percent (String.trim model.query) ++ prefix model.query)
            , if model.filter == [] then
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
                Nothing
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
        (D.map3 (\a b c -> ( a, b, c ))
            (D.field "docs" (D.list itemDecoder))
            (D.field "more" (D.nullable D.string))
            (D.oneOf
                [ D.field "answers" (D.list (D.map3 Answer (D.field "slug" D.string) (D.field "title" D.string) (D.field "question" D.string)))
                , D.succeed []
                ]
            )
        )
        (GotList model.asked more)


{-| How long the search box waits after the last key before it asks, in
ms: a search is asked once a pause in the typing, well inside the
server's 60 searches a minute (docs/workspace.md, "Searching the docs").
-}
searchPause : Int
searchPause =
    500


{-| The box is searched as it is typed: its last word, while no space
follows it, is matched as a prefix too.
-}
prefix : String -> String
prefix query =
    if String.endsWith " " query then
        ""

    else
        "&prefix=1"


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


fetchDoc : Context -> ( String, Maybe Int ) -> Cmd Msg
fetchDoc ctx ( slug, v ) =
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
        (D.field "doc" docDecoder)
        (GotDoc ( slug, v ))


fetchHistory : Context -> String -> Cmd Msg
fetchHistory ctx slug =
    Api.get ctx.config (ctx.config.apiBase ++ "/docs/" ++ slug ++ "/history") historyDecoder (GotHistory slug)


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
        |> D.andThen (\f -> D.map2 f Found.matchedQuestionsDecoder Found.snippetsDecoder)


docDecoder : D.Decoder Doc
docDecoder =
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
                            D.map withMentions
                                (D.oneOf
                                    [ D.field "links" (D.list (D.map3 (\k key t -> ( k, key, t )) (D.field "kind" D.string) (D.field "key" D.string) (D.field "title" D.string)))
                                    , D.succeed []
                                    ]
                                )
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


historyDecoder : D.Decoder History
historyDecoder =
    D.map5 History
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

                                guardCmd =
                                    if next.changed && not (unsaved model) then
                                        ctx.guard True

                                    else
                                        Cmd.none
                            in
                            ( { model | drafts = drafts }, guardCmd, Nothing )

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
                    Ok ( items, next, answers ) ->
                        ( { model
                            | answers =
                                if more then
                                    model.answers

                                else
                                    answers
                            , list =
                                case ( more, model.list ) of
                                    ( True, Got old ) ->
                                        Got (old ++ items)

                                    _ ->
                                        Got items
                            , more = next
                            , loadingMore = False
                          }
                        , Cmd.none
                        , Nothing
                        )

                    Err e ->
                        ( { model | list = Failed (Api.errorMessage e), loadingMore = False }, Cmd.none, Nothing )

        GotTags result ->
            ( { model
                | tags =
                    case result of
                        Ok t ->
                            Got t

                        Err e ->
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
                                        if slug == d.slug && not (Dict.member slug model.drafts) then
                                            Dict.insert slug (blank (Just slug) d.version d.title d.body d.tags |> (\b -> { b | questions = String.join "\n" d.questions })) model.drafts

                                        else
                                            model.drafts

                                    _ ->
                                        model.drafts
                        in
                        ( { model | doc = Got d, drafts = drafts }, Cmd.none, Nothing )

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
                        ( { model | history = Got h }, Cmd.none, Nothing )

                    Err e ->
                        ( { model | history = Failed (Api.errorMessage e) }, Cmd.none, Nothing )

        Typed words ->
            let
                next =
                    { model | query = words, asked = model.asked + 1 }
            in
            if String.trim words == "" then
                ( next, fetchList ctx next False, Nothing )

            else
                ( next, Task.perform (\_ -> Settled next.asked) (Process.sleep (toFloat searchPause)), Nothing )

        Settled asked ->
            if asked == model.asked then
                ( model, fetchList ctx model False, Nothing )

            else
                ( model, Cmd.none, Nothing )

        Filter tag ->
            let
                next =
                    { model
                        | filter =
                            if List.member tag model.filter then
                                List.filter ((/=) tag) model.filter

                            else
                                model.filter ++ [ tag ]
                        , asked = model.asked + 1
                    }
            in
            ( next, fetchList ctx next False, Nothing )

        More ->
            if model.more == Nothing || model.loadingMore then
                ( model, Cmd.none, Nothing )

            else
                ( { model | loadingMore = True }, fetchList ctx model True, Nothing )

        ReadNewer ->
            case model.docKey of
                Just ( slug, _ ) ->
                    ( { model | doc = Waiting, docKey = Just ( slug, Nothing ), newer = Nothing }
                    , fetchDoc ctx ( slug, Nothing )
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
                            | tags =
                                if List.member tag d.tags then
                                    List.filter ((/=) tag) d.tags

                                else
                                    -- One a scope: a tag of the same scope gives way.
                                    List.filter (\t -> scope t == Nothing || scope t /= scope tag) d.tags ++ [ tag ]
                        }
                )

        DraftPreview on ->
            withDraft (\d -> { d | preview = on })

        Save ->
            case draftKey model.at |> Maybe.andThen (\k -> Dict.get k model.drafts |> Maybe.map (Tuple.pair k)) of
                Just ( key, d ) ->
                    if d.busy then
                        ( model, Cmd.none, Nothing )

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
                        ( { model | drafts = Dict.insert key { d | busy = True, error = Nothing } model.drafts }
                        , Api.post ctx.config (ctx.config.apiBase ++ url) (Enc.object body) (D.field "doc" docDecoder) (Saved key)
                        , Nothing
                        )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Saved key result ->
            case result of
                Ok d ->
                    let
                        drafts =
                            Dict.remove key model.drafts

                        next =
                            { model | drafts = drafts, doc = Got d, docKey = Just ( d.slug, Nothing ), newer = Nothing, asked = model.asked + 1 }
                    in
                    ( next
                    , Cmd.batch
                        [ fetchList ctx next False
                        , fetchTags ctx
                        , if unsaved next then
                            Cmd.none

                          else
                            ctx.guard False
                        ]
                    , go (DocPage d.slug)
                    )

                Err e ->
                    ( { model
                        | drafts =
                            Dict.update key (Maybe.map (\d -> { d | busy = False, error = Just (Api.errorMessage e) })) model.drafts
                      }
                    , Cmd.none
                    , Nothing
                    )

        Discard ->
            case draftKey model.at of
                Just key ->
                    let
                        next =
                            { model | drafts = Dict.remove key model.drafts }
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
                            go DocList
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
                        , Api.post ctx.config (ctx.config.apiBase ++ "/docs/" ++ d.slug ++ "/delete") (Enc.object [ ( "why", Enc.string p.why ) ]) (D.field "doc" docDecoder) Acted
                        , Nothing
                        )

                _ ->
                    ( model, Cmd.none, Nothing )

        Undelete ->
            case model.doc of
                Got d ->
                    ( { model | acting = True, actError = Nothing }
                    , Api.post ctx.config (ctx.config.apiBase ++ "/docs/" ++ d.slug ++ "/undelete") (Enc.object [ ( "why", Enc.string "Brought back from deleted." ) ]) (D.field "doc" docDecoder) Acted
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
                            (D.field "doc" docDecoder)
                            Acted
                        , Nothing
                        )

                _ ->
                    ( model, Cmd.none, Nothing )

        Acted result ->
            case result of
                Ok d ->
                    let
                        next =
                            { model | doc = Got d, docKey = Just ( d.slug, Nothing ), deleting = Nothing, acting = False, newer = Nothing, asked = model.asked + 1 }
                    in
                    ( next
                    , fetchList ctx next False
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
                        next =
                            { model | tagForm = Just { original = Just tag, slug = tag.slug, description = tag.description, color = tag.color, position = Maybe.withDefault "" (Maybe.map String.fromInt tag.position), busy = False, error = Nothing, deleting = False }, asked = model.asked + 1 }
                    in
                    ( next, Cmd.batch [ fetchTags ctx, fetchList ctx next False ], Nothing )

                Err e ->
                    ( { model | tagForm = Maybe.map (\f -> { f | busy = False, error = Just (Api.errorMessage e) }) model.tagForm }, Cmd.none, Nothing )

        ViewsMsg m ->
            let
                ( views, cmd, to ) =
                    V.update (vctx ctx) model.at m model.views

                -- The views came: an address that names one shows it now.
                refetch =
                    case ( m, model.at ) of
                        ( V.Saved (Ok _), _ ) ->
                            fetchList ctx model False

                        _ ->
                            Cmd.none
            in
            ( { model | views = views }, Cmd.batch [ Cmd.map ViewsMsg cmd, refetch ], to )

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
                        next =
                            { model | tagForm = Nothing, filter = [], asked = model.asked + 1 }
                    in
                    ( next, Cmd.batch [ fetchTags ctx, fetchList ctx next False ], Nothing )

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


scope : String -> Maybe String
scope tag =
    case String.split ":" tag of
        [ s, _ ] ->
            Just s

        _ ->
            Nothing



-- VIEW: THE COLUMN


{-| The Docs column's head: Docs | Queries | Tags, the board's List |
Board when asked, and the one New button.
-}
columnHead : Context -> Model -> Bool -> List (Html Msg)
columnHead ctx model withLayout =
    let
        onTags =
            model.at == DocTags

        onQueries =
            Q.onQueries model.at

        seg key label at on =
            Html.a
                [ class "av-seg-btn"
                , classList [ ( "is-on", on ) ]
                , id ("av-docs-" ++ key)
                , A.href (Route.toPath ctx.config.pageBase (Route.Docs at))
                , A.attribute "aria-current"
                    (if on then
                        "page"

                     else
                        "false"
                    )
                ]
                [ Html.text label ]
    in
    [ -- Queries is a section of its own (the top bar's): its rail's head
      -- holds New query alone; Docs' holds Docs | Tags.
      if onQueries then
        Html.span [ class "av-col-meta" ] [ Html.text "Saved queries" ]

      else
        Html.nav [ class "av-seg", A.attribute "aria-label" "Docs" ]
            [ seg "docs" "Docs" DocList (not onTags)
            , seg "tags" "Tags" DocTags onTags
            ]
    , if withLayout then
        layoutSwitch ctx model

      else
        Html.text ""
    , if onQueries then
        Html.a [ class "av-btn-primary av-new", id "av-query-new", A.attribute "aria-label" "New query", A.href (Route.toPath ctx.config.pageBase (Route.Docs QueryNew)) ]
            [ Icon.icon "plus" Icon.S16, Html.span [ class "av-new-label" ] [ Html.text "New query" ] ]

      else if onTags then
        Html.button [ A.type_ "button", class "av-btn-primary av-new", id "av-tag-new", A.attribute "aria-label" "New tag", E.onClick NewTag ]
            [ Icon.icon "plus" Icon.S16, Html.span [ class "av-new-label" ] [ Html.text "New tag" ] ]

      else
        Html.a [ class "av-btn-primary av-new", id "av-doc-new", A.attribute "aria-label" "New doc", A.href (Route.toPath ctx.config.pageBase (Route.Docs DocNew)) ]
            [ Icon.icon "plus" Icon.S16, Html.span [ class "av-new-label" ] [ Html.text "New doc" ] ]
    ]


{-| The column: its head, then the docs, the queries or the tags.
-}
columnView : Context -> Model -> List (Html Msg)
columnView ctx model =
    let
        onTags =
            model.at == DocTags

        onQueries =
            Q.onQueries model.at
    in
    [ Html.div [ class "av-col-head av-docs-head" ] (columnHead ctx model False)
    , Html.div [ class "av-col-body av-kn-log", id "av-docs" ]
        [ Html.div [ class "av-kn" ]
            (if onTags then
                tagsColumn model

             else if onQueries then
                Q.columnView (qctx ctx) model.queries |> List.map (Html.map QueriesMsg)

             else
                docsColumn ctx model
            )
        ]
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


viewForm : Model -> List (Html Msg)
viewForm model =
    let
        tags =
            case model.tags of
                Got ts ->
                    List.map (\t -> ( t.slug, t.color )) ts

                _ ->
                    []

        scopes =
            tags
                |> List.filterMap (Tuple.first >> scope)
                |> List.foldl
                    (\sc acc ->
                        if List.member sc acc then
                            acc

                        else
                            acc ++ [ sc ]
                    )
                    []
    in
    V.formView tags scopes model.views ViewsMsg


{-| The board, the whole width: its own bar (Docs | Queries | Tags, List |
Board, New doc), the views row, what it groups by and Edit view, then
the columns (stacked sections on a phone).
-}
boardPage : Context -> Model -> String -> List (Html Msg)
boardPage ctx model slug =
    let
        path at =
            Route.toPath ctx.config.pageBase (Route.Docs at)

        group =
            V.current model.views slug |> Maybe.andThen .groupBy |> Maybe.withDefault ""
    in
    [ Html.div [ class "av-board-bar" ]
        (columnHead ctx model True)
    , Html.div [ class "av-log av-detail-log av-board-page", id "av-board-page" ]
        [ V.viewsRow (vctx ctx) model.views model.at
        , Html.p [ class "av-board-line" ]
            [ Html.span [] [ Html.text ("Grouped by " ++ group) ]
            , Html.span [ class "av-board-line-switch" ] [ layoutSwitchWith False ctx model ]
            , Html.a [ class "av-link-btn", id "av-view-edit", A.href (path (ViewEdit slug)) ] [ Html.text "Edit view" ]
            ]
        , Html.div [] (V.boardView (vctx ctx) model.views (tagChip model) ViewsMsg)
        ]
    ]


layoutSwitch : Context -> Model -> Html Msg
layoutSwitch =
    layoutSwitchWith True


{-| List | Board. The bar's copy has `#av-layout-list` and
`#av-layout-board` (shown from 1024px); the board's line repeats it
under 1024px as `#av-board-layout-list` and `#av-board-layout-board`.
-}
layoutSwitchWith : Bool -> Context -> Model -> Html Msg
layoutSwitchWith ids ctx model =
    case model.at of
        DocView slug layout ->
            case V.current model.views slug |> Maybe.andThen .groupBy of
                Just _ ->
                    let
                        board =
                            V.isBoard model.views slug layout

                        seg label value on =
                            Html.a
                                [ class "av-seg-btn"
                                , classList [ ( "is-on", on ) ]
                                , if ids then
                                    id ("av-layout-" ++ String.toLower label)

                                  else
                                    id ("av-board-layout-" ++ String.toLower label)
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

        _ ->
            Html.text ""


docsColumn : Context -> Model -> List (Html Msg)
docsColumn ctx model =
    let
        shownSlug =
            Route.docSlug model.at
    in
    [ Html.div [ class "av-kn-search", A.attribute "role" "search" ]
        [ Html.label [ class "av-sr-only", A.for "av-docs-q" ] [ Html.text "Search docs" ]
        , Icon.icon "magnifying-glass" Icon.S16
        , Html.input
            [ id "av-docs-q"
            , class "av-kn-input"
            , A.type_ "search"
            , A.placeholder "Search docs"
            , A.value model.query
            , A.maxlength 200
            , E.onInput Typed
            ]
            []
        ]
    , V.viewsRow (vctx ctx) model.views model.at
    , case model.at of
        DocView slug _ ->
            Html.div [ class "av-board-line av-view-line" ]
                [ layoutSwitch ctx model
                , Html.a [ class "av-link-btn", id "av-view-edit", A.href (Route.toPath ctx.config.pageBase (Route.Docs (ViewEdit slug))) ] [ Html.text "Edit view" ]
                ]

        _ ->
            Html.text ""
    , case model.tags of
        Got (t :: ts) ->
            Html.div [ class "av-docs-filters", A.attribute "aria-label" "Filter by tag" ]
                (List.map
                    (\tag ->
                        let
                            on =
                                List.member tag.slug model.filter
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
                            , A.attribute "data-tip" tag.description
                            , E.onClick (Filter tag.slug)
                            ]
                            [ dot tag.color, Html.text tag.slug ]
                    )
                    (t :: ts)
                )

        _ ->
            Html.text ""
    , case model.list of
        Waiting ->
            Html.div [ class "av-sk-rows" ] (List.repeat 4 (Html.div [ class "av-skel av-kn-skel" ] []))

        Failed e ->
            Html.p [ class "av-kn-refused", id "av-docs-error" ] [ Html.text e ]

        Got items ->
            Html.div [ class "av-sk-rows", id "av-docs-rows" ]
                ((if List.filter (not << .orientation) items == [] then
                    [ Html.p [ class "av-sk-none", id "av-docs-none" ]
                        [ Html.text
                            (if model.query /= "" || model.filter /= [] then
                                "No doc matches."

                             else
                                "No docs yet but the orientation. New doc starts one."
                            )
                        ]
                    ]

                  else
                    []
                 )
                    |> (\none -> answersRows ctx model ++ List.map (row ctx model shownSlug) items ++ none)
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


row : Context -> Model -> Maybe String -> Item -> Html Msg
row ctx model shown item =
    Html.a
        [ class "av-doc-row"
        , classList [ ( "is-selected", shown == Just item.slug ), ( "is-orientation", item.orientation ) ]
        , id ("av-doc-row-" ++ item.slug)
        , A.href (Route.toPath ctx.config.pageBase (Route.Docs (DocPage item.slug)))
        ]
        (List.map questionView (List.take 1 item.matchedQuestions)
            ++ [ Html.span [ class "av-doc-row-title" ] [ Html.text item.title ] ]
            ++ List.map snippetView item.snippets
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


{-| A search's matched question, first in its row, the words marked
(docs/client.md, "Docs").
-}
questionView : List String -> Html msg
questionView parts =
    Html.span [ class "av-doc-row-q" ] (Found.parts parts)


{-| A snippet of the body under the title: its heading, quiet, then the
words around the match, marked.
-}
snippetView : Found.Snippet -> Html msg
snippetView snippet =
    Html.span [ class "av-doc-row-snip" ]
        (case snippet.heading of
            Just heading ->
                Html.span [ class "av-doc-row-head" ] [ Html.text heading ] :: Found.parts snippet.parts

            Nothing ->
                Found.parts snippet.parts
        )


{-| A tag where it is worn: its colour's dot and its name. A tag no
longer known (renamed or deleted since an old version) is muted.
-}
tagChip : Model -> String -> Html msg
tagChip model slug =
    case knownTag model slug of
        Just tag ->
            Html.span [ class "av-doc-tag", A.attribute "data-tip" tag.description ] [ dot tag.color, Html.text slug ]

        Nothing ->
            Html.span [ class "av-doc-tag is-gone", A.attribute "data-tip" "No tag has this name now" ] [ dot "grey", Html.text slug ]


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
                scopes =
                    tags
                        |> List.filterMap (.slug >> scope)
                        |> List.foldl
                            (\s acc ->
                                if List.member s acc then
                                    acc

                                else
                                    acc ++ [ s ]
                            )
                            []

                group label members =
                    if members == [] then
                        []

                    else
                        Html.p [ class "av-group-head av-tags-group" ] [ Html.text label ]
                            :: List.map (tagRow model) members
            in
            [ Html.p [ class "av-kn-note av-tags-note" ] [ Html.text "A scoped tag (scope:value) allows one a doc." ]
            , Html.div [ class "av-sk-rows", id "av-tags-rows" ]
                (List.concatMap (\s -> group (s ++ ", one a doc") (List.filter (\t -> scope t.slug == Just s) tags)) scopes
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
            , Html.span [ class "av-doc-row-by" ] [ Html.text (docs tag.count) ]
            ]
        ]


docs : Int -> String
docs n =
    if n == 1 then
        "1 doc"

    else
        String.fromInt n ++ " docs"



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
            viewForm model

        ViewEdit _ ->
            viewForm model

        _ ->
            Q.detailView (qctx ctx) model.queries |> List.map (Html.map QueriesMsg)


head : Context -> { back : DocsAt, title : String, sub : String, action : Html Msg } -> Html Msg
head ctx h =
    Html.header [ class "av-head av-detail-head av-docs-detail-head" ]
        [ Html.a
            [ class "av-icon-btn av-back av-kn-back"
            , id "av-doc-back"
            , A.href (Route.toPath ctx.config.pageBase (Route.Docs h.back))
            , A.attribute "aria-label" "Back"
            , A.attribute "data-tip" "Back"
            ]
            [ Icon.icon "chevron-left" Icon.S20 ]
        , Html.div [ class "av-head-main" ]
            [ Html.h2 [ class "av-head-title av-rel-title" ] [ Html.text h.title ]
            , Html.div [ class "av-head-status" ] [ Html.span [ class "av-head-quiet", id "av-doc-head-sub" ] [ Html.text h.sub ] ]
            ]
        , Html.div [ class "av-docs-head-action" ] [ h.action ]
        ]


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
                { back = DocList
                , title = "Doc"
                , sub =
                    if old then
                        "Reading v" ++ String.fromInt d.version ++ " of " ++ String.fromInt d.latest

                    else
                        "v" ++ String.fromInt d.version ++ " · " ++ byLine ctx d.by d.atMs
                , action =
                    if old || d.deleted then
                        Html.text ""

                    else
                        Html.a [ class "av-btn-primary", id "av-doc-edit", A.href (path (DocEdit slug)) ] [ Html.text "Edit" ]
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
            [ head ctx { back = DocList, title = "Doc", sub = "", action = Html.text "" }
            , Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.p [ class "av-kn-refused", id "av-doc-error" ] [ Html.text e ] ] ]
            ]

        Waiting ->
            skeleton ctx slug version


skeleton : Context -> String -> Maybe Int -> List (Html Msg)
skeleton ctx _ _ =
    [ head ctx { back = DocList, title = "Doc", sub = "", action = Html.text "" }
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
                , action = Html.text ""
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
                                        (byView ctx v.by v.atMs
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
                    [ head ctx { back = DocList, title = "Editing", sub = "", action = Html.text "" }
                    , Html.div [ class "av-log av-detail-log" ] [ Html.div [ class "av-detail" ] [ Html.p [ class "av-kn-refused" ] [ Html.text e ] ] ]
                    ]

                _ ->
                    skeleton ctx key Nothing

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
                    , A.attribute "aria-label" "Close, dropping the changes"
                    , A.attribute "data-tip" "Close, dropping the changes"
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
                    [ newerBanner ctx model { emptyDoc | slug = Maybe.withDefault "" d.slug }
                    , Html.label [ class "av-sr-only", A.for "av-doc-title-input" ] [ Html.text "Title" ]
                    , Html.input
                        [ id "av-doc-title-input"
                        , class "av-input av-doc-title-input"
                        , A.placeholder "Title"
                        , A.value d.title
                        , A.maxlength 200
                        , E.onInput DraftTitle
                        ]
                        []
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
                    , Html.textarea
                        [ id "av-doc-questions"
                        , class "av-input av-doc-questions"
                        , A.rows 2
                        , A.placeholder "How many users signed up last week?"
                        , A.value d.questions
                        , E.onInput DraftQuestions
                        ]
                        []
                    , Html.div [ class "av-seg av-doc-tabs" ] [ tab (not d.preview) "Write" False, tab d.preview "Preview" True ]
                    ]
                , Html.div [ class "av-doc-split" ]
                    [ Html.label [ class "av-sr-only", A.for "av-doc-body-input" ] [ Html.text "Text, in Markdown" ]
                    , Html.textarea
                        [ id "av-doc-body-input"
                        , class "av-doc-text"
                        , A.value d.body
                        , A.spellcheck True
                        , E.onInput DraftBody
                        ]
                        []
                    , Html.div [ class "av-doc-preview av-doc", id "av-doc-preview" ]
                        [ Html.div [ class "av-md" ] (Markdown.viewWith (chartOf ctx model) d.body) ]
                    ]
                , Html.div [ class "av-doc-save" ]
                    [ Html.label [ class "av-sr-only", A.for "av-doc-why" ] [ Html.text "Why this change (kept in the history)" ]
                    , Html.input
                        [ id "av-doc-why"
                        , class "av-input av-doc-why-input"
                        , A.placeholder "Why this change, in a line (kept in the history)"
                        , A.value d.why
                        , A.maxlength 500
                        , E.onInput DraftWhy
                        ]
                        []
                    , Html.button [ A.type_ "button", class "av-btn-primary", id "av-doc-save", A.disabled d.busy, E.onClick Save ] [ Html.text saveLabel ]
                    ]
                , Html.p [ class "av-doc-error-line", id "av-doc-save-error", A.attribute "role" "alert" ] [ Html.text (Maybe.withDefault "" d.error) ]
                ]
            ]


{-| A search's question matches, first: the doc and the question it
answers (docs/client.md, "Docs in the chat").
-}
answersRows : Context -> Model -> List (Html Msg)
answersRows ctx model =
    if model.answers == [] || String.trim model.query == "" || searchMarked model then
        []

    else
        [ Html.div [ class "av-docs-answers", id "av-docs-answers" ]
            (Html.p [ class "av-doc-aside-title" ] [ Html.text "Answers" ]
                :: List.map
                    (\a ->
                        Html.a [ class "av-docs-answer", A.href (Route.toPath ctx.config.pageBase (Route.Docs (DocPage a.slug))), A.attribute "data-slug" a.slug ]
                            [ Html.span [ class "av-docs-answer-q" ] [ Html.text a.question ]
                            , Html.span [ class "av-docs-answer-doc" ] [ Html.text a.title ]
                            ]
                    )
                    model.answers
            )
        ]


{-| Whether the list's rows carry their own matches (a server from
0.14.2): then the rows say the matched questions, and the older block
above them would say them twice.
-}
searchMarked : Model -> Bool
searchMarked model =
    case model.list of
        Got items ->
            List.any (\i -> i.matchedQuestions /= [] || i.snippets /= []) items

        _ ->
            False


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
    { slug = "", title = "", body = "", tags = [], version = 0, latest = 0, orientation = False, deleted = False, why = "", by = { kind = "", name = "", role = Nothing, for = Nothing }, atMs = 0, questions = [], mentions = [], links = [] }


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
                                    "Tag · " ++ docs count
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
                    , Html.input [ id "av-tag-slug", class "av-input av-doc-field", A.value f.slug, A.maxlength 65, E.onInput TagSlug ] []
                    , Html.p [ class "av-doc-meta av-doc-hint" ]
                        [ Html.text
                            (if isNew then
                                "Lowercase letters, digits and hyphens. A colon makes a scope: a doc carries at most one status: tag."

                             else
                                "A new name is written on every doc's current version; older versions keep the name they had."
                            )
                        ]
                    , Html.label [ class "av-doc-label", A.for "av-tag-desc" ] [ Html.text "What it means" ]
                    , Html.input [ id "av-tag-desc", class "av-input av-doc-field", A.value f.description, A.maxlength 280, E.onInput TagDescription ] []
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
                            [ Html.text ("Delete " ++ f.slug ++ "? It comes off " ++ docs count ++ "; older versions keep it. ")
                            , Html.button [ A.type_ "button", class "av-link-btn av-danger-link", id "av-tag-delete-go", A.disabled f.busy, E.onClick DeleteTag ] [ Html.text "Delete" ]
                            , Html.button [ A.type_ "button", class "av-link-btn", E.onClick (AskDeleteTag False) ] [ Html.text "Cancel" ]
                            ]

                      else
                        Html.p [ class "av-doc-meta av-tag-delete" ]
                            [ Html.button [ A.type_ "button", class "av-link-btn av-danger-link", id "av-tag-delete", E.onClick (AskDeleteTag True) ] [ Html.text "Delete this tag" ]
                            , Html.text (" · removes it from " ++ docs count)
                            ]
                    ]
                ]
            ]
