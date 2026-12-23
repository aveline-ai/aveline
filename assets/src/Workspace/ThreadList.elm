module Workspace.ThreadList exposing
    ( Context
    , Does(..)
    , Find
    , Shown(..)
    , View(..)
    , buttonId
    , cleared
    , cooled
    , day
    , foundRow
    , gap
    , idle
    , keeps
    , key
    , landed
    , menu
    , more
    , name
    , note
    , pause
    , recordRow
    , rowId
    , searchBox
    , searching
    , settled
    , title
    , typed
    , views
    , when
    )

{-| Finding threads in the Chat list (docs/client.md, "The threads' views
and search"), as Docs has its views and its search: which threads the
list shows (the open ones, the archived, all), an archived thread's row
(its summary, the first question it answers, its releases, when it was
archived) and a search's rows (the matched question first, the words
marked). Pure: data in, data out; the views take their messages as
arguments.
-}

import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Time
import Workspace.Api as W exposing (Finding, FoundThread, Record, Thread)
import Workspace.DocsMenus as Menus
import Workspace.Found as Found
import Workspace.Icon as Icon
import Workspace.TagFilter exposing (Key(..))
import Workspace.Time as WTime



-- THE VIEWS


{-| Which threads the list shows. Every visit starts at the open ones.
-}
type View
    = Open
    | Archived
    | All


views : List View
views =
    [ Open, Archived, All ]


name : View -> String
name view =
    case view of
        Open ->
            "Open threads"

        Archived ->
            "Archived"

        All ->
            "All threads"


{-| Whether the view shows a thread, by whether it is archived.
-}
keeps : View -> Bool -> Bool
keeps view archived =
    case view of
        Open ->
            not archived

        Archived ->
            archived

        All ->
            True


buttonId : String
buttonId =
    "av-threads-view"


rowId : View -> String
rowId view =
    case view of
        Open ->
            "av-threads-view-open"

        Archived ->
            "av-threads-view-archived"

        All ->
            "av-threads-view-all"


{-| What a key does in the open menu, the focus on row `at`.
-}
type Does
    = Focus View
    | Pick View
    | Close
    | Naught


key : Key -> View -> Does
key pressed at =
    let
        step by =
            views
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, v ) -> v == at)
                |> List.head
                |> Maybe.map (\( i, _ ) -> modBy (List.length views) (i + by))
                |> Maybe.andThen (\i -> views |> List.drop i |> List.head)
                |> Maybe.withDefault Open
    in
    case pressed of
        Down ->
            Focus (step 1)

        Up ->
            Focus (step -1)

        Home ->
            Focus Open

        End ->
            Focus All

        Press ->
            Pick at

        Away ->
            Close

        Right ->
            Naught

        Left ->
            Naught

        Letter _ ->
            Naught


{-| The rail's title: the view shown (while a search runs, every thread:
a search is over all of them), and the menu's button.
-}
title : { view : View, finding : Bool, open : Bool, press : msg } -> Html msg
title t =
    let
        shown =
            if t.finding then
                name All

            else
                name t.view
    in
    Html.button
        [ A.type_ "button"
        , class "av-rail-title"
        , classList [ ( "is-open", t.open ) ]
        , id buttonId
        , A.attribute "aria-haspopup" "menu"
        , A.attribute "aria-expanded"
            (if t.open then
                "true"

             else
                "false"
            )
        , A.attribute "aria-label" ("View: " ++ shown)
        , E.onClick t.press
        ]
        [ Html.span [ class "av-rail-title-name" ] [ Html.text shown ], Icon.icon "chevron-down" Icon.S16 ]


{-| The open menu and the layer under it: last in the rail, so opening
it moves nothing.
-}
menu : { view : View, pick : View -> msg, close : msg, key : Key -> msg } -> List (Html msg)
menu m =
    [ Menus.scrim m.close
    , Html.div
        [ class "av-menu av-rail-menu"
        , id "av-threads-menu"
        , A.attribute "role" "menu"
        , A.attribute "aria-label" "Threads shown"
        , Menus.onMenuKey m.key
        ]
        (List.map
            (\v ->
                Html.button
                    [ A.type_ "button"
                    , class "av-menu-row"
                    , classList [ ( "is-current", v == m.view ) ]
                    , id (rowId v)
                    , A.attribute "role" "menuitemradio"
                    , A.attribute "aria-checked"
                        (if v == m.view then
                            "true"

                         else
                            "false"
                        )
                    , A.attribute "tabindex" "-1"
                    , E.onClick (m.pick v)
                    ]
                    [ Html.span [ class "av-rail-tick" ]
                        [ if v == m.view then
                            Icon.icon "check" Icon.S16

                          else
                            Html.text ""
                        ]
                    , Html.span [ class "av-menu-grow av-menu-name" ] [ Html.text (name v) ]
                    ]
            )
            views
        )
    ]



-- THE SEARCH


{-| What the list shows of a search: nothing yet, its answer, or why it
has none.
-}
type Shown
    = Nothing_
    | Got Finding
    | Refused String


{-| The search box: its words, how many times they have changed (an
answer to older words is dropped), whether an answer is on its way, and
what is shown (the last answer stays while the next one comes, so the
rows do not blink as a word is typed).
-}
type alias Find =
    { words : String
    , asked : Int
    , waiting : Bool
    , shown : Shown
    , cooling : Bool
    , held : Bool
    }


idle : Find
idle =
    { words = "", asked = 0, waiting = False, shown = Nothing_, cooling = False, held = False }


{-| The box emptied by the page (a view picked): no search, but a search
sent a moment ago still counts against the next (`gap`).
-}
cleared : Find -> Find
cleared find =
    { idle | asked = find.asked + 1, cooling = find.cooling }


{-| Whether the list is a search's: there are words in the box.
-}
searching : Find -> Bool
searching find =
    String.trim find.words /= ""


{-| How long after the last key the search is asked, in ms: Docs' pause
(`DocsPane.searchPause`), so a phrase typed is one search, not one a key.
-}
pause : Int
pause =
    500


{-| The least time between two searches sent, in ms. Someone typing a key
every 501 ms would otherwise send two a second; with this the box sends
at most 54 a minute, under the server's 60, however it is typed in.
-}
gap : Int
gap =
    1100


{-| The box as typed. Emptied, the list is the view's again.
-}
typed : String -> Find -> Find
typed words find =
    if String.trim words == "" then
        { find | words = words, asked = find.asked + 1, waiting = False, shown = Nothing_, held = False }

    else
        { find | words = words, asked = find.asked + 1, waiting = True }


{-| A pause that began at `asked` has ended. When it is still the newest
(nothing was typed since) the search is sent, and the box cools for
`gap`; while it cools the search is held, and `cooled` sends it. The
Bool: whether to send now (and start the cooling).
-}
settled : Int -> Find -> ( Find, Bool )
settled asked find =
    if asked /= find.asked || not (searching find) then
        ( find, False )

    else if find.cooling then
        ( { find | held = True }, False )

    else
        ( { find | cooling = True, held = False }, True )


{-| The gap after a search has passed: one held meanwhile is sent now (the
words as they are), and the box cools again.
-}
cooled : Find -> ( Find, Bool )
cooled find =
    if find.held && searching find then
        ( { find | held = False, cooling = True }, True )

    else
        ( { find | held = False, cooling = False }, False )


{-| An answer to the words as they were at `asked`.
-}
landed : Int -> Result String Finding -> Find -> Find
landed asked answer find =
    if asked /= find.asked || not (searching find) then
        find

    else
        { find
            | waiting = False
            , shown =
                case answer of
                    Ok finding ->
                        Got finding

                    Err why ->
                        Refused why
        }


{-| The search box, as Docs' is.
-}
searchBox : { find : Find, typed : String -> msg } -> Html msg
searchBox s =
    Html.div [ class "av-docs-top av-threads-top" ]
        [ Html.div [ class "av-docs-bar" ]
            [ Html.div [ class "av-kn-search", A.attribute "role" "search" ]
                [ Html.label [ class "av-sr-only", A.for "av-threads-q" ] [ Html.text "Search threads" ]
                , Icon.icon "magnifying-glass" Icon.S16
                , Html.input
                    [ id "av-threads-q"
                    , class "av-kn-input"
                    , A.type_ "search"
                    , A.placeholder "Search threads"
                    , A.value s.find.words
                    , A.maxlength 200
                    , A.attribute "autocomplete" "off"
                    , E.onInput s.typed
                    ]
                    []
                ]
            ]
        , Html.p [ class "av-sr-only", A.attribute "role" "status" ] [ Html.text (note s.find) ]
        ]


{-| What a search found, in words (for a screen reader, and under the
rows when there are more than shown).
-}
note : Find -> String
note find =
    case ( searching find, find.shown ) of
        ( False, _ ) ->
            ""

        ( True, Got finding ) ->
            if finding.count == 0 then
                "No threads match."

            else if finding.count == 1 then
                "1 thread matches."

            else if finding.count > List.length finding.threads then
                "The best " ++ String.fromInt (List.length finding.threads) ++ " of " ++ String.fromInt finding.count ++ " threads that match."

            else
                String.fromInt finding.count ++ " threads match."

        ( True, Refused why ) ->
            why

        ( True, Nothing_ ) ->
            ""


{-| How many more threads match than are shown: said under the rows.
-}
more : Finding -> Maybe String
more finding =
    if finding.count > List.length finding.threads then
        Just ("The best " ++ String.fromInt (List.length finding.threads) ++ " of " ++ String.fromInt finding.count ++ ". More words narrow it.")

    else
        Nothing



-- THE ROWS


type alias Context =
    { zone : Time.Zone
    , now : Int
    , href : Int -> String
    , selected : Maybe Int
    }


{-| A day as a row says it: "today", "yesterday", "Dec 18", and the year
when it is not this one.
-}
day : Time.Zone -> Int -> Int -> String
day zone now at =
    let
        parts ms =
            let
                p =
                    Time.millisToPosix ms
            in
            ( Time.toYear zone p, Time.toMonth zone p, Time.toDay zone p )

        ( year, mon, d ) =
            parts at

        ( thisYear, _, _ ) =
            parts now
    in
    if parts at == parts now then
        "today"

    else if parts at == parts (now - 86400000) then
        "yesterday"

    else if year == thisYear then
        WTime.month mon ++ " " ++ String.fromInt d

    else
        WTime.month mon ++ " " ++ String.fromInt d ++ ", " ++ String.fromInt year


{-| When a row's thread was archived (its record says), else when it was
last written in.
-}
when : Context -> Thread -> Maybe Record -> String
when ctx thread record =
    day ctx.zone ctx.now (record |> Maybe.andThen .archivedMs |> Maybe.withDefault thread.lastMessageMs)


{-| The releases recorded from a thread, three at most and how many more.
-}
releases : Maybe Record -> List String
releases record =
    let
        all =
            record |> Maybe.map .releases |> Maybe.withDefault []
    in
    List.take 3 all
        ++ (if List.length all > 3 then
                [ "+" ++ String.fromInt (List.length all - 3) ]

            else
                []
           )


unread : Thread -> Html msg
unread thread =
    Html.span [ class "av-badge", classList [ ( "is-on", thread.unread > 0 ) ] ]
        [ Html.text
            (if thread.unread > 9 then
                "9+"

             else if thread.unread > 0 then
                String.fromInt thread.unread

             else
                ""
            )
        ]


link : Context -> Thread -> List ( String, Bool ) -> List (Html msg) -> Html msg
link ctx thread classes =
    Html.a
        [ A.href (ctx.href thread.id)
        , class "av-item av-trow"
        , A.attribute "data-rail-row" ""
        , classList
            ([ ( "is-active", ctx.selected == Just thread.id )
             , ( "is-unread", thread.unread > 0 )
             , ( "is-pin", thread.pinned )
             ]
                ++ classes
            )
        ]


{-| An archived thread's row, as a doc's: its title, its summary, the
first question it answers and how many more, then its releases and when
it was archived. One with no record (archived with the bar's button)
shows its title and the day.
-}
recordRow : Context -> Thread -> Maybe Record -> Html msg
recordRow ctx thread record =
    let
        questions =
            record |> Maybe.map .questions |> Maybe.withDefault []
    in
    link ctx
        thread
        [ ( "is-record", True ) ]
        ([ Html.span [ class "av-item-top" ]
            [ Html.span [ class "av-doc-row-title av-trow-title" ] [ Html.text thread.title ]
            , unread thread
            , Html.span [ class "av-pin-room", A.attribute "aria-hidden" "true" ] []
            ]
         ]
            ++ (case record |> Maybe.andThen .summary of
                    Just summary ->
                        [ Html.span [ class "av-doc-row-snip" ] [ Html.text summary ] ]

                    Nothing ->
                        []
               )
            ++ (case questions of
                    first :: rest ->
                        [ Html.span [ class "av-trow-chips" ]
                            (Html.span [ class "av-acard-chip av-trow-q" ] [ Html.text first ]
                                :: (if rest == [] then
                                        []

                                    else
                                        [ Html.span
                                            [ class "av-acard-chip av-trow-n"
                                            , A.attribute "aria-label" (String.fromInt (List.length rest) ++ " more questions")
                                            ]
                                            [ Html.text ("+" ++ String.fromInt (List.length rest)) ]
                                        ]
                                   )
                            )
                        ]

                    [] ->
                        []
               )
            ++ [ Html.span [ class "av-doc-row-meta" ]
                    [ Html.text (String.join " · " (releases record ++ [ "archived " ++ when ctx thread record ])) ]
               ]
        )


{-| A search's row: the matched question first, the title, the summary
(unless only a question matched), then whether the thread is open or
archived, its releases and its day; the matched words marked.
`active` says an open thread's last activity ("active 8:56 pm").
-}
foundRow : Context -> (Int -> String) -> FoundThread -> Html msg
foundRow ctx active found =
    let
        thread =
            found.thread

        inQuestion =
            List.member "question" found.matchedIn

        inSummary =
            List.member "summary" found.matchedIn
    in
    link ctx
        thread
        [ ( "is-found", True ) ]
        (List.map (\q -> Html.span [ class "av-doc-row-q" ] (Found.parts q)) (List.take 1 found.questions)
            ++ [ Html.span [ class "av-item-top" ]
                    [ Html.span [ class "av-doc-row-title av-trow-title" ] (Found.parts found.title)
                    , unread thread
                    ]
               ]
            ++ (case ( found.summary, inSummary || not inQuestion ) of
                    ( Just parts, True ) ->
                        [ Html.span [ class "av-doc-row-snip" ] (Found.parts parts) ]

                    _ ->
                        []
               )
            ++ [ Html.span [ class "av-doc-row-meta" ]
                    (if thread.archived then
                        [ Html.span [ class "av-archived-tag" ] [ Html.text "Archived" ]
                        , Html.text (String.join " · " (releases found.record ++ [ when ctx thread found.record ]))
                        ]

                     else
                        [ Html.span [ class "av-archived-tag is-open" ] [ Html.text "Open" ]
                        , Html.text ("active " ++ active thread.lastMessageMs)
                        ]
                    )
               ]
        )
