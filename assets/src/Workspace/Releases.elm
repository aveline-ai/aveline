module Workspace.Releases exposing
    ( Live
    , Page
    , Release
    , ReleaseThread
    , ViewConfig
    , columnView
    , detailView
    , exact
    , fetch
    , liveLine
    , note
    , pageDecoder
    , relative
    , shownVersion
    )

{-| The Workspace's releases (`GET <apiBase>/releases`, the page's
`<pageBase>/releases`): one entry per deploy, written by the agent, newest
first, and what is live as the answering machine sees it.

The pane: the live version under the title, a quiet note when the running
build has no entry, then one entry per deploy: its version, when
(relative; the exact time in the tip), the short commit, the agent's words
(drawn as text, `Workspace.Text`) and the threads that asked. (The newest
version rides in the Releases tab, `Workspace.Page`.)

A release is information about a deploy, never an approval.

-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Html.Keyed as Keyed
import Json.Decode as D exposing (Decoder)
import Time
import Ui.TwoPane as TwoPane
import Workspace.Config exposing (Config)
import Workspace.Http as Api
import Workspace.Icon as Icon
import Workspace.Text as Text
import Workspace.Time exposing (clock, month, monthNumber, weekday)


{-| The newest entry's version, commit and time; the commit the answering
machine runs (`Nothing`: it does not know); whether they are one commit;
and whether the running build is one no entry speaks for.
-}
type alias Live =
    { version : Maybe String
    , sha : Maybe String
    , shippedAt : Maybe Int
    , buildSha : Maybe String
    , matches : Bool
    , unrecorded : Bool
    }


type alias ReleaseThread =
    { id : Int
    , title : String
    }


type alias Release =
    { id : Int
    , version : String
    , sha : String
    , body : String
    , threads : List ReleaseThread
    , shippedAt : Int
    , live : Bool

    -- The docs, views and queries its words reference, as they are now.
    , links : List ( String, String, String )

    -- Who recorded it (`by`: `{kind, name}`, `kind` the agent's,
    -- `deployer` or `builder`, or `user` for a person; the deployer's name
    -- "Agent"); a server that does not say means the deployer.
    , by : Maybe { agent : Bool, name : String }
    }


{-| A page; `more` is the next page's cursor (the last entry's number).
-}
type alias Page =
    { live : Live
    , releases : List Release
    , more : Maybe Int
    }


liveDecoder : Decoder Live
liveDecoder =
    D.map6 Live
        (D.field "version" (D.nullable D.string))
        (D.field "sha" (D.nullable D.string))
        (D.field "shipped_at_ms" (D.nullable D.int))
        (D.field "build_sha" (D.nullable D.string))
        (D.oneOf [ D.field "matches" D.bool, D.succeed False ])
        (D.oneOf [ D.field "unrecorded" D.bool, D.succeed False ])


releaseDecoder : Decoder Release
releaseDecoder =
    D.map8 Release
        (D.field "id" D.int)
        (D.field "version" D.string)
        (D.field "sha" D.string)
        (D.field "body" D.string)
        (D.oneOf
            [ D.field "threads" (D.list (D.map2 ReleaseThread (D.field "id" D.int) (D.field "title" D.string)))
            , D.succeed []
            ]
        )
        (D.field "shipped_at_ms" D.int)
        (D.oneOf [ D.field "live" D.bool, D.succeed False ])
        (D.oneOf
            [ D.field "links" (D.list (D.map3 (\k key t -> ( k, key, t )) (D.field "kind" D.string) (D.field "key" D.string) (D.field "title" D.string)))
            , D.succeed []
            ]
        )
        |> D.andThen
            (\r ->
                D.map r
                    (D.oneOf
                        [ D.field "by"
                            (D.nullable
                                (D.map2 (\kind name -> { agent = kind /= "user", name = name })
                                    (D.field "kind" D.string)
                                    (D.field "name" D.string)
                                )
                            )
                        , D.succeed Nothing
                        ]
                    )
            )


pageDecoder : Decoder Page
pageDecoder =
    D.map3 Page
        (D.field "live" liveDecoder)
        (D.field "releases" (D.list releaseDecoder))
        (D.oneOf [ D.field "more" (D.nullable D.int), D.succeed Nothing ])


{-| The newest page, or the page of entries numbered below `before`.
-}
fetch : Config -> Maybe Int -> (Result Api.Error Page -> msg) -> Cmd msg
fetch config before toMsg =
    Api.get config
        (config.apiBase
            ++ "/releases"
            ++ (case before of
                    Just n ->
                        "?before=" ++ String.fromInt n

                    Nothing ->
                        ""
               )
        )
        pageDecoder
        toMsg


{-| What the pane draws: the newest page and the older entries after it,
the next cursor, and where a thread chip leads (`threadHref`).
-}
type alias ViewConfig msg =
    { page : Maybe Page
    , older : List Release
    , more : Maybe Int
    , loadingOlder : Bool
    , failed : Bool
    , now : Int
    , zone : Time.Zone
    , threadHref : Int -> String
    , onOlder : msg
    , onRetry : msg

    -- The release picked (its version), else the newest is shown; how a
    -- row picks one, and the back arrow on a phone
    , picked : Maybe String
    , onPick : String -> msg
    , onBack : msg
    , href : String -> String
    , listHref : String

    -- What the workspace calls its deployer ("the deployer")
    , deployerName : String
    }


short : String -> String
short sha =
    String.left 7 sha


{-| "Live: v553 · a1b2c3d · shipped 12:40 pm", or what is known of it.
-}
liveLine : Time.Zone -> Int -> Live -> String
liveLine zone now live =
    case ( live.version, live.sha ) of
        ( Just version, Just sha ) ->
            "Live: "
                ++ version
                ++ " · "
                ++ short sha
                ++ (case live.shippedAt of
                        Just at ->
                            " · shipped " ++ when zone now at

                        Nothing ->
                            ""
                   )

        _ ->
            case live.buildSha of
                Just build ->
                    "Running " ++ short build

                Nothing ->
                    "Nothing written up yet"


{-| The quiet note: the running build is one no entry speaks for (a deploy
not written up yet, or a rollback). Per machine: mid-roll, two may differ.
-}
note : Live -> Maybe String
note live =
    case ( live.unrecorded, live.buildSha ) of
        ( True, Just build ) ->
            Just ("Running build " ++ short build ++ " has no entry yet.")

        _ ->
            Nothing


{-| Every entry the page has, newest first.
-}
entriesOf : ViewConfig msg -> List Release
entriesOf config =
    (config.page |> Maybe.map .releases |> Maybe.withDefault []) ++ config.older


{-| The version the detail shows: the one picked, else the newest.
-}
shownVersion : ViewConfig msg -> Maybe String
shownVersion config =
    let
        entries =
            entriesOf config
    in
    case config.picked |> Maybe.andThen (\v -> List.filter (\r -> r.version == v) entries |> List.head) of
        Just r ->
            Just r.version

        Nothing ->
            List.head entries |> Maybe.map .version


{-| The list column: what is live in its head, then a row a release
(its version, LIVE, when, its first line), the shown one selected, and
Older.
-}
columnView : ViewConfig msg -> List (Html msg)
columnView config =
    let
        live =
            Maybe.map .live config.page

        entries =
            entriesOf config

        shown =
            shownVersion config
    in
    [ Html.div [ class "av-col-head av-rel-colhead" ]
        [ Html.span [ class "av-col-meta av-rel-live", id "av-rel-live" ]
            [ Html.text (live |> Maybe.map (liveLine config.zone config.now) |> Maybe.withDefault "") ]
        ]
    , Html.div [ class "av-col-body av-rel-log", id "av-releases" ]
        ((case live |> Maybe.andThen note of
            Just words ->
                [ Html.p [ class "av-rel-note", id "av-rel-note" ] [ Html.text words ] ]

            Nothing ->
                []
         )
            ++ (case ( config.page, entries ) of
                    ( Nothing, _ ) ->
                        if config.failed then
                            -- A 404 included: mid-roll, an older machine
                            -- has no releases yet. Never the unknown page.
                            [ Html.div [ class "av-empty av-list-empty", id "av-rel-failed" ]
                                [ Html.p [] [ Html.text "Couldn't load the releases." ]
                                , Html.button [ A.type_ "button", class "av-older", id "av-rel-retry", E.onClick config.onRetry ]
                                    [ Html.text "Retry" ]
                                ]
                            ]

                        else
                            List.repeat 4 (Html.div [ class "av-skel av-rel-skel" ] [])

                    ( Just _, [] ) ->
                        [ Html.p [ class "av-empty av-rel-empty", id "av-rel-empty" ] [ Html.text "No releases written up yet." ] ]

                    ( Just _, _ ) ->
                        [ Keyed.node "ol"
                            [ class "av-rel-entries" ]
                            (List.map (\r -> ( String.fromInt r.id, row config (shown == Just r.version) r )) entries)
                        ]
               )
            ++ (case config.more of
                    Just _ ->
                        [ Html.div [ class "av-list-more" ]
                            [ Html.button
                                [ A.type_ "button"
                                , class "av-older"
                                , id "av-rel-older"
                                , classList [ ( "is-busy", config.loadingOlder ) ]
                                , E.onClick config.onOlder
                                ]
                                [ Html.text "Older" ]
                            ]
                        ]

                    Nothing ->
                        []
               )
        )
    ]


row : ViewConfig msg -> Bool -> Release -> Html msg
row config selected release =
    Html.li [ class "av-rel-entry", classList [ ( "is-live", release.live ), ( "is-selected", selected ) ], A.attribute "data-version" release.version ]
        [ Html.a
            [ A.href (config.href release.version)
            , class "av-rel-row"
            , A.attribute "data-rail-row" ""
            , id ("av-rel-row-" ++ release.version)
            , A.attribute "aria-current"
                (if selected then
                    "true"

                 else
                    "false"
                )
            ]
            [ Html.span [ class "av-rel-top" ]
                [ Html.strong [ class "av-rel-version" ] [ Html.text release.version ]
                , if release.live then
                    Html.span [ class "av-rel-live-chip" ] [ Html.text "LIVE" ]

                  else
                    Html.text ""
                , Html.span [ class "av-rel-time", A.attribute "data-tip" (exact config.zone release.shippedAt) ]
                    [ Html.text (relative config.zone config.now release.shippedAt) ]
                ]
            , Html.span [ class "av-rel-summary" ] [ Html.text (firstLine release.body) ]
            ]
        ]


firstLine : String -> String
firstLine body =
    String.lines body |> List.map String.trim |> List.filter ((/=) "") |> List.head |> Maybe.withDefault ""


{-| The detail: the shown release in full (its version, LIVE, when, its
commit, its words, the threads that asked), on the reading measure; a
back arrow to the list on a phone.
-}
detailView : ViewConfig msg -> List (Html msg)
detailView config =
    let
        shown =
            shownVersion config

        release =
            entriesOf config |> List.filter (\r -> Just r.version == shown) |> List.head
    in
    case release of
        Nothing ->
            [ TwoPane.empty
                { id = "av-rel-detail-empty"
                , title = "No release yet."
                , words = "Each release is written up here as it ships: what changed, and which threads asked for it."
                , action = Nothing
                }
            ]

        Just r ->
            [ Html.header [ class "av-head av-detail-head" ]
                [ Html.a [ A.href config.listHref, class "av-icon-btn av-back", id "av-rel-back", A.attribute "aria-label" "Releases" ]
                    [ Icon.icon "chevron-left" Icon.S20 ]
                , Html.div [ class "av-head-main" ]
                    [ Html.h2 [ class "av-head-title av-rel-title" ] [ Html.text ("Release " ++ r.version) ]
                    , Html.div [ class "av-head-status" ]
                        [ Html.span [ class "av-head-quiet" ]
                            [ Html.text
                                ((if r.live then
                                    "Live · "

                                  else
                                    ""
                                 )
                                    ++ "shipped "
                                    ++ exact config.zone r.shippedAt
                                )
                            ]
                        ]
                    ]
                ]
            , Html.div [ class "av-log av-detail-log", id "av-rel-detail" ]
                [ Html.article [ class "av-detail av-rel-detail", classList [ ( "is-live", r.live ) ], A.attribute "data-version" r.version ]
                    [ if r.live then
                        Html.span [ class "av-rel-live-chip" ] [ Html.text "LIVE" ]

                      else
                        Html.text ""
                    , Html.p [ class "av-rel-body" ] (Text.viewLinked { thread = config.threadHref, base = String.dropRight (String.length "/releases") config.listHref, who = always Nothing } { tags = [], refs = [], links = r.links } r.body)
                    , if List.isEmpty r.threads then
                        Html.text ""

                      else
                        Html.div [ class "av-rel-threads" ]
                            (Html.span [ class "av-rel-asked" ] [ Html.text "Asked in" ]
                                :: List.map
                                    (\t ->
                                        Html.a [ A.href (config.threadHref t.id), class "av-rel-thread" ]
                                            [ Icon.icon "chat-bubble-left-right" Icon.S16
                                            , Html.span [ class "av-rel-thread-title" ] [ Html.text t.title ]
                                            ]
                                    )
                                    r.threads
                            )
                    , Html.p [ class "av-rel-full-sha" ] [ Html.text "Commit ", Html.code [] [ Html.text r.sha ] ]
                    , recordedBy config r
                    ]
                ]
            ]


{-| Who recorded the release, said plainly: a person or an agent, and
which (Aveline's decision 12). Only the deployer records one today.
-}
recordedBy : ViewConfig msg -> Release -> Html msg
recordedBy config r =
    let
        ( name, agent ) =
            case r.by of
                Just by ->
                    ( if by.agent && by.name == "Agent" then
                        config.deployerName

                      else
                        by.name
                    , by.agent
                    )

                Nothing ->
                    ( config.deployerName, True )
    in
    Html.p [ class "av-rel-by", id "av-rel-by" ]
        [ Html.text ("Recorded by " ++ name ++ " ")
        , if agent then
            Html.span [ class "av-chip-agent" ] [ Html.text "AGENT" ]

          else
            Html.span [ class "av-chip-person" ] [ Html.text "PERSON" ]
        ]



-- TIME WORDS


{-| "just now", "5 min ago", "3 h ago", "yesterday", "4 days ago", else
"29 Nov" (and the year when it is not this one).
-}
relative : Time.Zone -> Int -> Int -> String
relative zone now at =
    let
        minutes =
            (now - at) // 60000
    in
    if now == 0 then
        day zone now at

    else if minutes < 1 then
        "just now"

    else if minutes < 60 then
        String.fromInt minutes ++ " min ago"

    else if dayOf zone at == dayOf zone now then
        String.fromInt (minutes // 60) ++ " h ago"

    else if dayOf zone at == dayOf zone (now - 86400000) then
        "yesterday"

    else if minutes < 7 * 24 * 60 then
        String.fromInt (max 2 (minutes // (24 * 60))) ++ " days ago"

    else
        day zone now at


{-| "Sun 29 Nov 2026, 12:40 pm".
-}
exact : Time.Zone -> Int -> String
exact zone at =
    let
        p =
            Time.millisToPosix at
    in
    weekday (Time.toWeekday zone p)
        ++ " "
        ++ String.fromInt (Time.toDay zone p)
        ++ " "
        ++ month (Time.toMonth zone p)
        ++ " "
        ++ String.fromInt (Time.toYear zone p)
        ++ ", "
        ++ clock zone at


when : Time.Zone -> Int -> Int -> String
when zone now at =
    if dayOf zone at == dayOf zone now then
        clock zone at

    else
        day zone now at ++ ", " ++ clock zone at


day : Time.Zone -> Int -> Int -> String
day zone now at =
    let
        p =
            Time.millisToPosix at

        year =
            Time.toYear zone p
    in
    String.fromInt (Time.toDay zone p)
        ++ " "
        ++ month (Time.toMonth zone p)
        ++ (if year == Time.toYear zone (Time.millisToPosix now) then
                ""

            else
                " " ++ String.fromInt year
           )


dayOf : Time.Zone -> Int -> ( Int, Int, Int )
dayOf zone ms =
    let
        p =
            Time.millisToPosix ms
    in
    ( Time.toYear zone p, monthNumber (Time.toMonth zone p), Time.toDay zone p )
