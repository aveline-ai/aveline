port module Workspace.Bell exposing
    ( Entries(..)
    , Item
    , Mark
    , Model
    , Msg(..)
    , Page
    , close
    , groups
    , heard
    , init
    , isOpen
    , itemDecoder
    , known
    , leave
    , marks
    , pageDecoder
    , receive
    , subscriptions
    , unread
    , update
    , view
    , withConfig
    )

{-| The bell a host puts in its bar, a role-holder's alone: a bare bell
with a red count on its top right while the agent has written where the
reader has not read ("9+" past nine), and, pressed, a panel floating under
it that lists the threads where the agent wrote, newest first: the unread
ones under NEW (tinted, bold, a red dot), the rest under EARLIER, "Older"
for the next twenty, "No new activity" when there is nothing. Each entry
is a plain link into its thread (`<pageBase>/t/<id>`), which the host's
`onUrlRequest` pushes like any other.

What the panel shows is read as it arrives, each thread up to its own
newest moment (`POST <apiBase>/bell/read`), so news landing while it is
open still rings. Opening a thread on the Workspace's page reads it too.

It is live: it listens to the Workspace's lobby on the host's socket
(`workspace.js`, the `workspaceBell` and `workspaceBellIn` ports) and asks the
count again (`GET <apiBase>/bell`) whenever a line there can change it (a
message, a card answered or withdrawn, an archive, a rename) and when the
reader's own marks move in any tab (`read`), after a reconnect, and when
the tab comes back on screen. No polling.

The host keeps a `Model` (`init`, only for a role-holder; `leave` when the
reader no longer is one), draws `view` in its bar, listens to
`subscriptions`, and calls `close` when the address changes. It never
navigates and never draws anything for anyone else: for a reader without
a role the server answers every door 404 and refuses the lobby.

Nothing in the bar moves: the bell keeps one 44px slot, the count is
placed over the icon, and the panel and the layer under it float.

-}

import Browser.Events
import Html exposing (Html)
import Html.Attributes exposing (attribute, class, classList, disabled, href, id, type_)
import Html.Events exposing (onClick)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Task
import Time
import Ui.Count as Count
import Ui.Person as Person
import Workspace.Config exposing (Config)
import Workspace.Http as W
import Workspace.Icon as Icon
import Workspace.Text
import Workspace.Time


{-| Elm to JS: listen to a workspace's lobby for the bell (its topic
prefix, `w:<workspace id>`), or stop (`Nothing`). A new topic leaves the
old workspace's lobby first.
-}
port workspaceBell : Maybe String -> Cmd msg


{-| JS to Elm: `{type, payload}`, the lobby's `activity` and `read`, and
`joined` after each (re)join.
-}
port workspaceBellIn : (D.Value -> msg) -> Sub msg


{-| One entry, as the server words it (`line`, `sub`: "The agent wrote",
the thread's title; "The agent asks to ship" for a card still waiting,
`card`).
-}
type alias Item =
    { kind : String
    , subject : String
    , line : String
    , sub : String
    , path : String
    , latestMs : Int
    , unread : Bool
    , card : Bool
    , note : Bool
    , excerpt : String

    -- Whose note it is
    , by : Maybe { id : String, name : String }
    }


{-| `unreadable`: the entries this page cannot draw (a newer server's
kind). They are in the count, so they are marked read with the rest, or
the badge would stay on with nothing to show for it.
-}
type alias Page =
    { unread : Int
    , items : List Item
    , more : Bool
    , unreadable : List Mark
    }


{-| What marks an entry read: its subject, up to its own newest.
-}
type alias Mark =
    { subject : String
    , atMs : Int
    }


{-| The panel's entries: on their way, read, or not to be had. `first` is
how many the first page held (only its unread ones are drawn under NEW, so
an older page never pulls a row up past the ones already shown); `older`:
the next page is on its way.
-}
type Entries
    = Loading
    | Ready { items : List Item, first : Int, more : Bool, older : Bool }
    | Failed


type alias Model =
    { config : Config
    , open : Bool
    , unread : Int
    , entries : Entries
    , asked : Int

    -- Whether the server has said `unread` yet
    , counted : Bool
    , now : Int

    -- Behind another tab nothing is read: what an answer that came there
    -- shows is marked once somebody sees it.
    , hidden : Bool
    , owed : List Mark
    }


type Msg
    = Toggled
    | Closed
    | GotCount Int (Result W.Error Page)
    | GotPage (Result W.Error Page)
    | PressedOlder
    | GotOlder (Result W.Error Page)
    | Marked (Result W.Error Int)
    | Heard D.Value
    | Ticked Time.Posix
    | Shown Browser.Events.Visibility


{-| A member's bell for one workspace: `unread` as the shell knows it (0
until the server says), asked again at once, and the workspace's lobby
listened to.
-}
init : Config -> Int -> ( Model, Cmd Msg )
init config count =
    let
        model =
            { config = config, open = False, unread = count, entries = Loading, asked = 0, counted = False, now = 0, hidden = False, owed = [] }
    in
    refresh model
        |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, workspaceBell (Just config.topicPrefix) ])


{-| The reader is no longer a role-holder (signed out, a role taken): stop
listening. Drop the `Model` with it.
-}
leave : Cmd msg
leave =
    workspaceBell Nothing


{-| A newer CSRF token.
-}
withConfig : Config -> Model -> Model
withConfig config model =
    { model | config = { config | visit = model.config.visit } }


{-| The panel closed: the host calls it as the address changes (an entry
was followed, or any other link).
-}
close : Model -> Model
close model =
    { model | open = False, owed = [] }


isOpen : Model -> Bool
isOpen model =
    model.open


{-| Threads with news the reader has not read, as last heard: the host's
menu row may show the same.
-}
unread : Model -> Int
unread model =
    model.unread


{-| The same, or Nothing while the server has not said it.
-}
known : Model -> Maybe Int
known model =
    if model.counted then
        Just model.unread

    else
        Nothing


{-| Ask the count again; only the newest ask's answer counts.
-}
refresh : Model -> ( Model, Cmd Msg )
refresh model =
    let
        n =
            model.asked + 1
    in
    ( { model | asked = n }, fetch model.config 0 (GotCount n) )


{-| What the bell of `from` asked for, come here: another workspace's is
dropped (`Workspace.Page.receive`).
-}
receive : Workspace.Config.From -> Msg -> Model -> ( Model, Cmd Msg )
receive from msg model =
    if from.visit == model.config.visit then
        update msg model

    else
        ( model, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        -- Open: the entries read afresh each time.
        Toggled ->
            if model.open then
                ( { model | open = False, owed = [] }, Cmd.none )

            else
                ( { model | open = True, entries = Loading }
                , Cmd.batch [ fetch model.config 0 GotPage, Task.perform Ticked Time.now ]
                )

        Closed ->
            ( { model | open = False, owed = [] }, Cmd.none )

        GotCount n (Ok page) ->
            if n == model.asked then
                ( { model | unread = page.unread, counted = True }, Cmd.none )

            else
                ( model, Cmd.none )

        GotCount _ (Err _) ->
            ( model, Cmd.none )

        -- What the panel shows is read, each up to its own newest: drawn
        -- as it came (the unread ones under NEW) for as long as it is open.
        GotPage (Ok page) ->
            if model.open then
                seen (marks page.items page)
                    { model
                        | entries = Ready { items = page.items, first = List.length page.items, more = page.more, older = False }
                        , unread = page.unread
                        , counted = True
                    }

            else
                ( model, Cmd.none )

        GotPage (Err _) ->
            ( { model | entries = Failed }, Cmd.none )

        PressedOlder ->
            case model.entries of
                Ready entries ->
                    if entries.more && not entries.older then
                        ( { model | entries = Ready { entries | older = True } }
                        , fetch model.config (List.reverse entries.items |> List.head |> Maybe.map .latestMs |> Maybe.withDefault 0) GotOlder
                        )

                    else
                        ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        -- Only while "Older" is waited for: an answer from before the
        -- panel was closed and opened again would add its rows twice.
        GotOlder (Ok page) ->
            case model.entries of
                Ready entries ->
                    if entries.older then
                        let
                            shown =
                                List.map .subject entries.items

                            fresh =
                                List.filter (\i -> not (List.member i.subject shown)) page.items
                        in
                        seen (marks fresh page) { model | entries = Ready { entries | items = entries.items ++ fresh, more = page.more, older = False } }

                    else
                        ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        GotOlder (Err _) ->
            case model.entries of
                Ready entries ->
                    ( { model | entries = Ready { entries | older = False } }, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        Marked (Ok n) ->
            ( { model | unread = n, counted = True }, Cmd.none )

        Marked (Err _) ->
            ( model, Cmd.none )

        Heard value ->
            if heard value then
                refresh model

            else
                ( model, Cmd.none )

        Ticked posix ->
            ( { model | now = Time.posixToMillis posix }, Cmd.none )

        Shown visibility ->
            if visibility == Browser.Events.Visible then
                -- A mark answers the count too.
                if model.owed == [] then
                    refresh { model | hidden = False }

                else
                    markRead model.owed { model | hidden = False, owed = [] }

            else
                ( { model | hidden = True }, Cmd.none )


{-| Whether a line from the lobby can change the bell: any message, card,
archive or rename (`activity` but the agent's status and a release), the
reader's own marks (`read`), and a (re)join (anything missed while away).
-}
heard : D.Value -> Bool
heard value =
    case D.decodeValue (D.field "type" D.string) value of
        Ok "activity" ->
            case D.decodeValue (D.at [ "payload", "kind" ] D.string) value of
                Ok "status" ->
                    False

                Ok "release" ->
                    False

                -- A doc saved rings nothing (docs/workspace.md, "Docs").
                Ok "doc" ->
                    False

                -- Nor a tag or a view of them.
                Ok "docs" ->
                    False

                -- Nor does the workspace's logo.
                Ok "logo" ->
                    False

                -- Nor do the skills: a sync, or a request for one, writes
                -- no entry (docs/api.md, "Skills": "rings no bell"), so
                -- the bell has nothing new to read.
                Ok "skills" ->
                    False

                -- Nor does who is here, or a photo of theirs.
                Ok "members" ->
                    False

                Ok "photo" ->
                    False

                _ ->
                    True

        Ok "read" ->
            True

        -- The reader's own: someone reacted to their words (or took it back).
        Ok "note" ->
            True

        Ok "joined" ->
            True

        _ ->
            False


{-| What a page marks read: these entries of it, if unread, and the ones
it cannot draw (first: only fifty go in one mark).
-}
marks : List Item -> Page -> List Mark
marks items page =
    page.unreadable ++ (List.filter .unread items |> List.map (\i -> Mark i.subject i.latestMs))


{-| These are shown: read, if anybody is looking.
-}
seen : List Mark -> Model -> ( Model, Cmd Msg )
seen read model =
    if model.hidden then
        ( { model | owed = model.owed ++ read }, Cmd.none )

    else
        markRead read model


{-| Mark these read, if any. The count it answers is the reader's now; any
count asked before it is stale.
-}
markRead : List Mark -> Model -> ( Model, Cmd Msg )
markRead read model =
    case read of
        [] ->
            ( model, Cmd.none )

        news ->
            ( { model | asked = model.asked + 1 }
            , W.post model.config
                (model.config.apiBase ++ "/bell/read")
                (E.object
                    [ ( "items"
                      , E.list
                            (\i -> E.object [ ( "subject", E.string i.subject ), ( "at_ms", E.int i.atMs ) ])
                            (List.take 50 news)
                      )
                    ]
                )
                (D.field "unread" D.int)
                Marked
            )


fetch : Config -> Int -> (Result W.Error Page -> msg) -> Cmd msg
fetch config before toMsg =
    W.get config
        (config.apiBase
            ++ "/bell"
            ++ (if before > 0 then
                    "?before=" ++ String.fromInt before

                else
                    ""
               )
        )
        pageDecoder
        toMsg


pageDecoder : Decoder Page
pageDecoder =
    D.map2
        (\toPage entries -> toPage (List.filterMap Result.toMaybe entries) (List.filterMap leftOut entries))
        (D.map2 (\count more items left -> Page count items more left)
            (D.field "unread" D.int)
            (D.oneOf [ D.field "more" D.bool, D.succeed False ])
        )
        (D.field "items" (D.list (D.oneOf [ D.map Ok itemDecoder, D.map Err markDecoder ])))


leftOut : Result (Maybe Mark) Item -> Maybe Mark
leftOut entry =
    case entry of
        Ok _ ->
            Nothing

        Err mark ->
            mark


{-| The mark of an entry that cannot be drawn, unless it says it is read.
-}
markDecoder : Decoder (Maybe Mark)
markDecoder =
    D.map3
        (\subject atMs new ->
            if new then
                Maybe.map (\s -> Mark s atMs) subject

            else
                Nothing
        )
        (D.maybe (D.field "subject" D.string))
        (D.oneOf [ D.field "latest_ms" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "unread" D.bool, D.succeed True ])


{-| One entry. One that cannot be read is left out rather than failing the
panel (`Page.unreadable`).
-}
itemDecoder : Decoder Item
itemDecoder =
    D.map8 Item
        (D.field "kind" D.string)
        (D.field "subject" D.string)
        (D.field "line" D.string)
        (D.field "sub" D.string)
        (D.field "path" D.string)
        (D.field "latest_ms" D.int)
        (D.field "unread" D.bool)
        (D.oneOf [ D.field "card" D.bool, D.succeed False ])
        |> D.andThen
            (\item ->
                D.map3 item
                    (D.oneOf [ D.field "note" D.bool, D.succeed False ])
                    (D.oneOf [ D.field "excerpt" D.string, D.succeed "" ])
                    (D.oneOf
                        [ D.field "by" (D.map2 (\i n -> Just { id = i, name = n }) (D.field "id" D.string) (D.field "name" D.string))
                        , D.succeed Nothing
                        ]
                    )
            )


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ workspaceBellIn Heard
        , Browser.Events.onVisibilityChange Shown
        , if model.open then
            Sub.batch
                [ Browser.Events.onKeyDown
                    (D.field "key" D.string
                        |> D.andThen
                            (\key ->
                                if key == "Escape" then
                                    D.succeed Closed

                                else
                                    D.fail "not Escape"
                            )
                    )
                , Time.every 30000 Ticked
                ]

          else
            Sub.none
        ]



-- VIEW


{-| The bell, in its slot in the host's bar, and while open the panel and a
layer under it over the page (a tap beside the panel closes it). `faces`:
the people, as the page knows them.
-}
view : Person.Faces -> Model -> Html Msg
view faces model =
    Html.div [ class "av-bell" ]
        [ Html.button
            [ type_ "button"
            , id "av-bell"
            , class "av-bell-btn"
            , attribute "aria-label"
                (Count.words "Notifications" model.unread)
            , attribute "data-tip" "Notifications"
            , attribute "aria-haspopup" "dialog"
            , attribute "aria-expanded"
                (if model.open then
                    "true"

                 else
                    "false"
                )
            , onClick Toggled
            ]
            [ Icon.icon "bell" Icon.S24
            , Count.badge [ class "av-bell-count", id "av-bell-count" ] model.unread
            ]
        , if model.open then
            Html.div [ class "av-bell-scrim", onClick Closed, attribute "aria-hidden" "true" ] []

          else
            Html.text ""
        , if model.open then
            panel faces model

          else
            Html.text ""
        ]


panel : Person.Faces -> Model -> Html Msg
panel faces model =
    Html.div [ id "av-bell-panel", class "av-bell-panel", attribute "role" "dialog", attribute "aria-label" "Notifications" ]
        [ case model.entries of
            Loading ->
                Html.p [ class "av-bell-quiet", id "av-bell-loading" ] [ Html.text "\u{00A0}" ]

            Failed ->
                Html.p [ class "av-bell-quiet", id "av-bell-failed" ] [ Html.text "Couldn't load your notifications." ]

            Ready entries ->
                if List.isEmpty entries.items then
                    Html.p [ class "av-bell-quiet", id "av-bell-empty" ] [ Html.text "No new activity" ]

                else
                    entriesView faces model.now entries
        ]


{-| The entries, unread ones first under NEW, the rest under EARLIER, then
"Older". With nothing new the list is one run with no eyebrows.
-}
entriesView : Person.Faces -> Int -> { items : List Item, first : Int, more : Bool, older : Bool } -> Html Msg
entriesView faces now entries =
    let
        ( fresh, earlier ) =
            groups entries

        group key words items =
            if List.isEmpty items then
                Html.text ""

            else
                Html.div [ class "av-bell-group", id key ]
                    (Html.p [ class "av-bell-eyebrow" ] [ Html.text words ] :: List.map (itemView faces now) items)

        older =
            if entries.more then
                Html.button [ type_ "button", class "av-bell-older", id "av-bell-older", disabled entries.older, onClick PressedOlder ] [ Html.text "Older" ]

            else
                Html.text ""
    in
    Html.div [ class "av-bell-entries", id "av-bell-entries" ]
        (if List.isEmpty fresh then
            List.map (itemView faces now) earlier ++ [ older ]

         else
            [ group "av-bell-new" "NEW" fresh, group "av-bell-earlier" "EARLIER" earlier, older ]
        )


{-| NEW is the first page's unread entries, EARLIER the rest in the order
they came: an older page appends to EARLIER (an unread entry in it drawn
unread where it sits), so "Older" never moves a row already on screen.
-}
groups : { a | items : List Item, first : Int } -> ( List Item, List Item )
groups entries =
    let
        ( fresh, read ) =
            List.partition .unread (List.take entries.first entries.items)
    in
    ( fresh, read ++ List.drop entries.first entries.items )


{-| An entry's disc: speech bubbles for a note of nobody known, a
rocket for a card waiting, else the agent's sparkles.
-}
avatarIcon : Item -> String
avatarIcon item =
    if item.note then
        "chat-bubble-left-right"

    else if item.card then
        "rocket-launch"

    else
        "sparkles"


{-| The entry's line, the name it begins with a person's own: it opens their
card as their picture does.
-}
lineView : Item -> List (Html msg)
lineView item =
    case item.by of
        Just p ->
            if String.startsWith (p.name ++ " ") item.line then
                [ Html.span (Person.hovers { id = p.id, name = p.name }) [ Html.text p.name ]
                , Html.text (String.dropLeft (String.length p.name) item.line)
                ]

            else
                [ Html.text item.line ]

        Nothing ->
            [ Html.text item.line ]


{-| One entry: whose it is (the person who left the reader a note; the
agent's disc, a rocket for a card waiting), the line,
then when and the thread's title; while unread the row is tinted, its line
bold and a red dot at its end. Every row is one height, read or not.
-}
itemView : Person.Faces -> Int -> Item -> Html Msg
itemView faces now item =
    Html.a
        [ class "av-bell-item"
        , classList [ ( "is-unread", item.unread ), ( "is-card", item.card ), ( "is-note", item.note ) ]
        , href item.path
        , attribute "data-kind" item.kind
        , attribute "data-subject" item.subject
        ]
        [ case item.by of
            Just p ->
                Person.view Person.S34 (faces { id = p.id, name = p.name, photo = Nothing })

            Nothing ->
                Html.span [ class "av-bell-av", attribute "aria-hidden" "true" ]
                    [ Icon.icon (avatarIcon item) Icon.S16 ]
        , Html.span [ class "av-bell-words" ]
            [ Html.span [ class "av-bell-line" ] (lineView item)

            -- What rang, in its own words: one line, cut by the CSS.
            , Html.span [ class "av-bell-excerpt" ] [ Html.text (Workspace.Text.oneLine item.excerpt) ]
            , Html.span [ class "av-bell-sub" ]
                [ Html.text
                    (if now > 0 then
                        Workspace.Time.ago now item.latestMs ++ " · " ++ item.sub

                     else
                        item.sub
                    )
                ]
            ]
        , Html.span [ class "av-bell-unread" ]
            [ if item.unread then
                Html.span [ class "av-bell-unread-dot", attribute "aria-label" "New" ] []

              else
                Html.text ""
            ]
        ]
