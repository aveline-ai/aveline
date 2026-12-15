module Workspace.TagFilter exposing
    ( Group
    , Key(..)
    , Tally
    , groups
    , line
    , move
    , optional
    , pickable
    , scope
    , scopes
    , startingWith
    , sum
    , tallyDecoder
    , toggle
    )

{-| What filters the docs (docs/client.md, "Docs"), as plain functions:
picking a tag, the Filter list's groups, the line that says how many, and
where the arrow keys go in a menu. Nothing here draws or asks.
-}

import Dict exposing (Dict)
import Json.Decode as D


{-| A list's counts (docs/api.md, "Counts"): every doc before anything
narrows it, how many there are now, and how many there would be with each
tag on too (a tag left out: none). A search has none by tag: one more tag
can change whether every word or any word is asked for.
-}
type alias Tally =
    { count : Int, total : Int, tags : Maybe (Dict String Int) }


{-| The counts in a list's answer; none when it has none (an older
server, or they could not be had). A view's answer has always had a
`count`, so `total` says they are there.
-}
tallyDecoder : D.Decoder (Maybe Tally)
tallyDecoder =
    optional "total" D.int
        |> D.andThen
            (\present ->
                case present of
                    Just total ->
                        D.map Just (D.map2 (\count each -> { count = count, total = total, tags = each }) (D.field "count" D.int) (optional "tag_counts" (D.dict D.int)))

                    Nothing ->
                        D.succeed Nothing
            )


{-| A field a newer server adds: none when absent, refused when wrong.
-}
optional : String -> D.Decoder a -> D.Decoder (Maybe a)
optional name decoder =
    D.maybe (D.field name D.value)
        |> D.andThen
            (\present ->
                case present of
                    Just _ ->
                        D.map Just (D.field name decoder)

                    Nothing ->
                        D.succeed Nothing
            )


{-| A tag's scope: `status` of `status:open`; none without a colon.
-}
scope : String -> Maybe String
scope tag =
    case String.split ":" tag of
        [ s, _ ] ->
            Just s

        _ ->
            Nothing


{-| The scopes of these tags, each once, in the order they come.
-}
scopes : List String -> List String
scopes =
    List.filterMap scope >> unique


unique : List String -> List String
unique =
    List.foldl
        (\s kept ->
            if List.member s kept then
                kept

            else
                kept ++ [ s ]
        )
        []


{-| A tag picked: one that was on goes; another of its scope gives it its
place (a doc carries one tag a scope, so both would find nothing); any
other joins the end.
-}
toggle : String -> List String -> List String
toggle tag on =
    let
        gives other =
            scope other /= Nothing && scope other == scope tag
    in
    if List.member tag on then
        List.filter ((/=) tag) on

    else if List.any gives on then
        on
            |> List.map
                (\other ->
                    if gives other then
                        tag

                    else
                        other
                )
            |> unique

    else
        on ++ [ tag ]


type alias Group a =
    { label : String, tags : List a }


{-| The Filter list: what was on when it opened (`pinned`) first, then a
group a scope, then the tags without one ("Other"). Words in its box keep
the tags that hold them, with no group for what is on.
-}
groups : { pinned : List String, find : String } -> List { a | slug : String } -> List (Group { a | slug : String })
groups { pinned, find } tags =
    let
        words =
            String.toLower (String.trim find)

        ( first, rest ) =
            if words == "" then
                List.partition (\t -> List.member t.slug pinned) tags

            else
                ( [], List.filter (\t -> String.contains words (String.toLower t.slug)) tags )
    in
    { label = "On", tags = first }
        :: List.map (\s -> { label = s, tags = List.filter (\t -> scope t.slug == Just s) rest }) (scopes (List.map .slug rest))
        ++ [ { label = "Other", tags = List.filter (\t -> scope t.slug == Nothing) rest } ]
        |> List.filter (\g -> g.tags /= [])


{-| Whether a tag can be picked in the Filter list: one that is on can
(off); a view's own cannot, nor one that would leave no doc by a count of
what is on now (`tally`: none when that is not known).
-}
pickable : { on : List String, fixed : List String, tally : Maybe Tally } -> String -> Bool
pickable { on, fixed, tally } tag =
    if List.member tag fixed then
        False

    else
        List.member tag on || Maybe.map (Dict.member tag) (Maybe.andThen .tags tally) /= Just False


{-| How many, said once: "5 of 30 docs" when something narrows the list,
"6 docs" when nothing does. A search shows its best rows only: `best`,
when it found more than it shows.
-}
line : { narrowed : Bool, best : Maybe Int } -> Tally -> String
line { narrowed, best } tally =
    case best of
        Just n ->
            "Best " ++ String.fromInt n ++ " of " ++ sum tally.count

        Nothing ->
            if narrowed then
                String.fromInt tally.count ++ " of " ++ sum tally.total

            else
                sum tally.count


sum : Int -> String
sum n =
    if n == 1 then
        "1 doc"

    else
        String.fromInt n ++ " docs"


{-| What a key asks of an open menu or list.
-}
type Key
    = Down
    | Up
    | Home
    | End
    | Press
    | Letter String
    | Away


{-| Where a moving key goes among `n` rows, round the ends; from nowhere,
Down is the first and Up the last.
-}
move : Key -> Int -> Maybe Int -> Maybe Int
move key n at =
    if n == 0 then
        Nothing

    else
        case key of
            Down ->
                Just (Maybe.withDefault 0 (Maybe.map (\i -> modBy n (i + 1)) at))

            Up ->
                Just (Maybe.withDefault (n - 1) (Maybe.map (\i -> modBy n (i - 1)) at))

            Home ->
                Just 0

            End ->
                Just (n - 1)

            Press ->
                at

            Letter _ ->
                at

            Away ->
                at


{-| The next row whose name starts with this letter, from after `at`,
round the end; `at` when none does.
-}
startingWith : String -> List String -> Int -> Int
startingWith letter names at =
    let
        hits =
            List.indexedMap Tuple.pair names
                |> List.filter (\( _, name ) -> String.startsWith (String.toLower letter) (String.toLower name))
                |> List.map Tuple.first
    in
    case ( List.filter (\i -> i > at) hits, hits ) of
        ( next :: _, _ ) ->
            next

        ( [], first :: _ ) ->
            first

        ( [], [] ) ->
            at
