module Workspace.ThreadList exposing
    ( Context
    , Does(..)
    , View(..)
    , buttonId
    , day
    , keeps
    , key
    , menu
    , name
    , recordRow
    , rowId
    , title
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
import Workspace.Api as W exposing (Record, Thread)
import Workspace.DocsMenus as Menus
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


{-| The rail's title: the view shown, and the menu's button.
-}
title : { view : View, open : Bool, press : msg, key : Key -> msg } -> Html msg
title t =
    let
        shown =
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
        , Menus.onButtonKey t.open t.key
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
