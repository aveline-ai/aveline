module Workspace.DocsMenus exposing
    ( Choice
    , Menu(..)
    , Picker
    , choices
    , filterButton
    , filterPanel
    , known
    , picked
    , scrim
    , viewsButton
    , viewsMenu
    )

{-| The Docs rail's two menus (docs/client.md, "Docs"): the views, under
the rail's title, and the tags, under Filter. Drawn here; what they do is
the pane's (`Workspace.DocsPane`). One is open at a time; a press outside,
Escape or leaving it closes it.
-}

import Dict
import Html exposing (Html)
import Html.Attributes as A exposing (class, classList, id)
import Html.Events as E
import Json.Decode as D
import Workspace.Icon as Icon
import Workspace.Route exposing (DocsAt(..))
import Workspace.TagFilter as TagFilter exposing (Key(..), Tally)
import Workspace.Views as V


{-| What is open: nothing, the views (the row the focus is on), or the
tags.
-}
type Menu
    = Closed
    | ViewsOpen Int
    | FilterOpen Picker


{-| The Filter list while it is open: its box's words, the row the arrow
keys are on, and the tags that were on when it opened (they stay first;
one picked since keeps its place, so nothing moves under a finger).
-}
type alias Picker =
    { find : String, at : Maybe Int, pinned : List String }


{-| A row of the views menu.
-}
type alias Choice =
    { key : String, label : String, at : DocsAt, icon : Maybe String, board : Bool, count : Maybe Int, current : Bool, act : Bool }


{-| The views menu's rows: All docs, each saved view, then New view, and
Edit view on one.
-}
choices : V.Model -> Maybe String -> List Choice
choices views on =
    let
        listed =
            V.all views

        view v =
            { key = "av-views-view-" ++ v.slug
            , label = v.name
            , at = DocView v.slug Nothing
            , icon = Nothing
            , board = v.groupBy /= Nothing && v.layout == "board"
            , count = v.count
            , current = on == Just v.slug
            , act = False
            }

        act key label at icon =
            { key = key, label = label, at = at, icon = Just icon, board = False, count = Nothing, current = False, act = True }
    in
    { key = "av-views-all", label = "All docs", at = DocList, icon = Nothing, board = False, count = views.total, current = on == Nothing, act = False }
        :: List.map view listed
        ++ act "av-view-new" "New view" ViewNew "plus"
        :: (case on |> Maybe.andThen (V.current views) of
                Just v ->
                    [ act "av-view-edit" "Edit view" (ViewEdit v.slug) "pencil" ]

                Nothing ->
                    []
           )


{-| The tags the Filter list shows now, in its order (the arrow keys').
-}
picked : Picker -> List { a | slug : String } -> List { a | slug : String }
picked picker tags =
    TagFilter.groups { pinned = picker.pinned, find = picker.find } tags |> List.concatMap .tags


bool : Bool -> String
bool on =
    if on then
        "true"

    else
        "false"


{-| The clear layer under an open menu, over everything else: a press on
it closes.
-}
scrim : msg -> Html msg
scrim close =
    Html.div [ class "av-rail-scrim", id "av-rail-scrim", A.attribute "aria-hidden" "true", E.onClick close ] []


{-| The rail's title, which is the views menu's button.
-}
viewsButton : { title : String, open : Bool, press : msg } -> Html msg
viewsButton b =
    Html.button
        [ A.type_ "button"
        , class "av-rail-title"
        , classList [ ( "is-open", b.open ) ]
        , id "av-views-button"
        , A.attribute "aria-haspopup" "menu"
        , A.attribute "aria-expanded" (bool b.open)
        , A.attribute "aria-label" ("View: " ++ b.title)
        , E.onClick b.press
        ]
        [ Html.span [ class "av-rail-title-name" ] [ Html.text b.title ], Icon.icon "chevron-down" Icon.S16 ]


viewsMenu : { href : DocsAt -> String, pick : Choice -> msg, key : Key -> msg, failed : Maybe String } -> List Choice -> Html msg
viewsMenu c rows =
    let
        ( acts, views ) =
            List.partition .act rows
    in
    Html.div
        [ class "av-menu av-rail-menu"
        , id "av-views-menu"
        , A.attribute "role" "menu"
        , A.attribute "aria-label" "Views"
        , onMenuKey c.key
        ]
        (List.map (choiceRow c) views
            ++ (case c.failed of
                    Just e ->
                        [ Html.p [ class "av-kn-refused av-rail-menu-note", A.attribute "role" "none" ] [ Html.text e ] ]

                    Nothing ->
                        []
               )
            ++ Html.div [ class "av-menu-rule", A.attribute "role" "separator" ] []
            :: List.map (choiceRow c) acts
        )


choiceRow : { c | href : DocsAt -> String, pick : Choice -> msg } -> Choice -> Html msg
choiceRow c row =
    Html.a
        ([ class "av-menu-row"
         , classList [ ( "is-current", row.current ) ]
         , id row.key
         , A.href (c.href row.at)
         , A.attribute "role" "menuitem"
         , A.attribute "tabindex" "-1"
         , E.on "click" (plainClick (c.pick row))
         ]
            ++ (if row.current then
                    [ A.attribute "aria-current" "page" ]

                else
                    []
               )
        )
        [ Html.span [ class "av-rail-tick" ]
            [ case ( row.current, row.icon ) of
                ( True, _ ) ->
                    Icon.icon "check" Icon.S16

                ( False, Just name ) ->
                    Icon.icon name Icon.S16

                ( False, Nothing ) ->
                    Html.text ""
            ]
        , Html.span [ class "av-menu-grow av-menu-name" ] [ Html.text row.label ]
        , if row.board then
            Html.span [ class "av-rail-board" ] [ Icon.icon "view-columns" Icon.S16, Html.span [ class "av-sr-only" ] [ Html.text " Board" ] ]

          else
            Html.text ""
        , countView row.count
        ]


countView : Maybe Int -> Html msg
countView count =
    case count of
        Just n ->
            Html.span [ class "av-rail-count" ] [ Html.text (String.fromInt n) ]

        Nothing ->
            Html.text ""


{-| A click that stays in this tab: one that opens another (a modifier
key) leaves this page's rail alone.
-}
plainClick : msg -> D.Decoder msg
plainClick msg =
    D.map3 (\a b c -> a || b || c) (D.field "metaKey" D.bool) (D.field "ctrlKey" D.bool) (D.field "shiftKey" D.bool)
        |> D.andThen
            (\elsewhere ->
                if elsewhere then
                    D.fail "another tab's"

                else
                    D.succeed msg
            )


{-| The keys an open menu takes for itself.
-}
onMenuKey : (Key -> msg) -> Html.Attribute msg
onMenuKey toMsg =
    E.preventDefaultOn "keydown"
        (D.map4 (\k meta ctrl alt -> ( k, meta || ctrl || alt ))
            (D.field "key" D.string)
            (D.field "metaKey" D.bool)
            (D.field "ctrlKey" D.bool)
            (D.field "altKey" D.bool)
            |> D.andThen
                (\( k, held ) ->
                    if held then
                        D.fail "a shortcut"

                    else
                        case k of
                            "ArrowDown" ->
                                D.succeed Down

                            "ArrowUp" ->
                                D.succeed Up

                            "Home" ->
                                D.succeed Home

                            "End" ->
                                D.succeed End

                            "Escape" ->
                                D.succeed Away

                            "Tab" ->
                                D.succeed Away

                            " " ->
                                D.succeed Press

                            _ ->
                                -- Enter is the link's own.
                                if String.length k == 1 then
                                    D.succeed (Letter k)

                                else
                                    D.fail "not the menu's"
                )
            |> D.map (\key -> ( toMsg key, True ))
        )


{-| The Filter list's keys: the arrows, Enter on the row they are on (not
on the list's foot, whose links are Enter's own), and Escape; every other
key is the box's.
-}
onFindKey : Bool -> (Key -> msg) -> Html.Attribute msg
onFindKey onRow toMsg =
    E.preventDefaultOn "keydown"
        (D.map3 (\k composing on -> ( k, composing, List.member on [ "av-tag-find", "av-tagpick", "av-tagpick-list" ] ))
            (D.field "key" D.string)
            (D.oneOf [ D.field "isComposing" D.bool, D.succeed False ])
            (D.at [ "target", "id" ] D.string)
            |> D.andThen
                (\( k, composing, onList ) ->
                    if composing then
                        D.fail "a word being composed"

                    else
                        case k of
                            "ArrowDown" ->
                                D.succeed Down

                            "ArrowUp" ->
                                D.succeed Up

                            "Escape" ->
                                D.succeed Away

                            "Enter" ->
                                if onRow && onList then
                                    D.succeed Press

                                else
                                    D.fail "on no row"

                            _ ->
                                D.fail "the box's"
                )
            |> D.map (\key -> ( toMsg key, True ))
        )


{-| Filter, beside the search: how many tags are on, or a chevron. The
press says whether a finger made it (the list then leaves its box, and the
keyboard, alone).
-}
filterButton : { on : Int, open : Bool, press : Bool -> msg } -> Html msg
filterButton b =
    Html.button
        [ A.type_ "button"
        , class "av-filter"
        , classList [ ( "is-on", b.on > 0 ), ( "is-open", b.open ) ]
        , id "av-filter"
        , A.attribute "aria-haspopup" "dialog"
        , A.attribute "aria-expanded" (bool b.open)
        , A.attribute "aria-label"
            (case b.on of
                0 ->
                    "Filter by tag"

                1 ->
                    "Filter by tag, 1 on"

                n ->
                    "Filter by tag, " ++ String.fromInt n ++ " on"
            )
        , E.on "click" (D.map b.press (D.oneOf [ D.map ((==) "touch") (D.field "pointerType" D.string), D.succeed False ]))
        ]
        [ Html.text "Filter"
        , if b.on > 0 then
            Html.span [ class "av-filter-n" ] [ Html.text (String.fromInt b.on) ]

          else
            Icon.icon "chevron-down" Icon.S12
        ]


{-| The tags to filter by: a box to find one, the tags in their groups
with how many docs each would leave, Manage tags and Clear. A view's own
tags (`fixed`) are on and stay on. `counted`: `tally` is of what is on now.
-}
filterPanel :
    { on : List String
    , fixed : List String
    , tally : Maybe Tally
    , counted : Bool
    , pick : String -> msg
    , find : String -> msg
    , key : Key -> msg
    , close : Bool -> msg
    , clear : msg
    , newTag : msg
    , tagsHref : String
    , idle : msg
    , failed : Maybe String
    }
    -> Picker
    -> Maybe (List { a | slug : String, color : String, description : String })
    -> Html msg
filterPanel c picker tags =
    let
        rows =
            picked picker (Maybe.withDefault [] tags)

        atSlug =
            picker.at |> Maybe.andThen (\i -> List.head (List.drop i rows)) |> Maybe.map .slug

        note words =
            [ Html.p [ class "av-tagpick-note", id "av-tagpick-note" ] [ Html.text words ] ]
    in
    Html.div
        [ class "av-tagpick"
        , id "av-tagpick"
        , A.attribute "role" "dialog"
        , A.attribute "aria-label" "Filter by tag"
        , A.attribute "tabindex" "-1"
        , onFindKey (atSlug /= Nothing) c.key
        , E.on "focusout" (leaving "av-tagpick" (c.close False))
        ]
        [ Html.label [ class "av-tagpick-find" ]
            [ Icon.icon "magnifying-glass" Icon.S16
            , Html.span [ class "av-sr-only" ] [ Html.text "Find a tag" ]
            , Html.input
                ([ id "av-tag-find"
                 , class "av-kn-input"
                 , A.type_ "text"
                 , A.placeholder "Find a tag"
                 , A.value picker.find
                 , A.maxlength 65
                 , A.autocomplete False
                 , A.attribute "autocapitalize" "none"
                 , A.spellcheck False
                 , A.attribute "role" "combobox"
                 , A.attribute "aria-expanded" "true"
                 , A.attribute "aria-controls" "av-tagpick-list"
                 , A.attribute "aria-autocomplete" "list"
                 , E.onInput c.find
                 ]
                    ++ (case atSlug of
                            Just slug ->
                                [ A.attribute "aria-activedescendant" ("av-tag-opt-" ++ slug) ]

                            Nothing ->
                                []
                       )
                )
                []
            ]
        , Html.div [ class "av-tagpick-body", id "av-tagpick-list", A.attribute "tabindex" "-1", A.attribute "role" "listbox", A.attribute "aria-multiselectable" "true", A.attribute "aria-label" "Tags" ]
            (case ( c.failed, tags ) of
                ( Just e, _ ) ->
                    [ Html.p [ class "av-kn-refused av-tagpick-note" ] [ Html.text e ] ]

                ( Nothing, Nothing ) ->
                    List.repeat 4 (Html.div [ class "av-skel av-tagpick-skel" ] [])

                ( Nothing, Just [] ) ->
                    note "No tags yet."

                ( Nothing, Just all ) ->
                    if rows == [] then
                        note "No tag matches."

                    else
                        TagFilter.groups { pinned = picker.pinned, find = picker.find } all
                            |> List.map (groupView c atSlug)
            )
        , Html.div [ class "av-tagpick-foot" ]
            [ if tags == Just [] then
                Html.button [ A.type_ "button", class "av-link-btn", id "av-tagpick-new", E.onClick c.newTag ] [ Html.text "New tag" ]

              else
                Html.a [ class "av-link-btn", id "av-tags-manage", A.href c.tagsHref ] [ Html.text "Manage tags" ]
            , if c.on == [] then
                Html.text ""

              else
                Html.button [ A.type_ "button", class "av-link-btn", id "av-tagpick-clear", E.onClick c.clear ] [ Html.text "Clear" ]
            ]

        -- Tab past the last of it: closed, the focus back on Filter.
        , Html.span [ class "av-trap", A.attribute "tabindex" "0", A.attribute "aria-hidden" "true", E.onFocus (c.close True) ] []
        ]


groupView :
    { c | on : List String, fixed : List String, tally : Maybe Tally, counted : Bool, pick : String -> msg, idle : msg }
    -> Maybe String
    -> TagFilter.Group { a | slug : String, color : String, description : String }
    -> Html msg
groupView c atSlug group =
    let
        labelId =
            "av-tagpick-group-" ++ String.toLower group.label
    in
    Html.div [ A.attribute "role" "group", A.attribute "aria-labelledby" labelId ]
        (Html.p [ class "av-tagpick-group", id labelId ] [ Html.text group.label ]
            :: List.map (optionView c atSlug) group.tags
        )


{-| The counts a tag may be refused by: none while they are asked again.
-}
known : { c | tally : Maybe Tally, counted : Bool } -> Maybe Tally
known c =
    if c.counted then
        c.tally

    else
        Nothing


optionView :
    { c | on : List String, fixed : List String, tally : Maybe Tally, counted : Bool, pick : String -> msg, idle : msg }
    -> Maybe String
    -> { a | slug : String, color : String, description : String }
    -> Html msg
optionView c atSlug tag =
    let
        fixed =
            List.member tag.slug c.fixed

        on =
            fixed || List.member tag.slug c.on

        count =
            c.tally |> Maybe.andThen .tags |> Maybe.map (Dict.get tag.slug >> Maybe.withDefault 0)

        -- What it looks like is the last count's; what it refuses, only a
        -- count of what is on now: nothing flickers while that is asked.
        open =
            TagFilter.pickable { on = c.on, fixed = c.fixed, tally = known c } tag.slug

        none =
            not on && count == Just 0
    in
    Html.button
        [ A.type_ "button"
        , class "av-tagpick-opt"
        , classList [ ( "is-on", on ), ( "is-none", none ), ( "is-at", atSlug == Just tag.slug ) ]
        , id ("av-tag-opt-" ++ tag.slug)
        , A.attribute "role" "option"
        , A.attribute "tabindex" "-1"
        , A.attribute "aria-selected" (bool on)
        , A.attribute "aria-disabled" (bool (not open))
        , A.attribute "data-tip" tag.description

        -- The box keeps the focus.
        , E.preventDefaultOn "mousedown" (D.succeed ( c.idle, True ))
        , E.onClick
            (if open then
                c.pick tag.slug

             else
                c.idle
            )
        ]
        [ Html.span [ class ("av-doc-dot is-" ++ tag.color), A.attribute "aria-hidden" "true" ] []
        , Html.span [ class "av-tagpick-name" ] [ Html.text tag.slug ]
        , if on then
            Icon.icon "check" Icon.S16

          else
            Html.text ""
        , countView count
        ]


{-| The focus went to something outside `boxId` (to nothing at all: the
window lost it, or a press on plain ground; the box stays).
-}
leaving : String -> msg -> D.Decoder msg
leaving boxId msg =
    D.field "relatedTarget" (within boxId)
        |> D.andThen
            (\inside ->
                if inside then
                    D.fail "still inside"

                else
                    D.succeed msg
            )


within : String -> D.Decoder Bool
within boxId =
    D.field "id" D.string
        |> D.andThen
            (\here ->
                if here == boxId then
                    D.succeed True

                else
                    D.field "parentElement"
                        (D.oneOf [ D.null False, D.lazy (\_ -> within boxId) ])
            )
