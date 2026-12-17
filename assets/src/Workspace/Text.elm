module Workspace.Text exposing (Marks, Run(..), chip, linkPath, mentionQuery, oneLine, pickQuery, refQuery, tagged, tokens, tokensMarked, tokensWith, view, viewLinked, viewLinks, viewMarked, viewWith)

{-| A Workspace message's words, drawn as text and never as markup
(docs/client.md): `backticked` spans in the mono face, `**bold**` spans
in bold (the one piece of Markdown's emphasis a message keeps: agents
write it), and http(s)
addresses as links that open apart (`rel="noopener noreferrer"`).
Everything is tokenised here and drawn with `Html.text`, so nothing a
message says can become HTML; line breaks are kept by the style. A tag
(`@name`, as the server recorded it) is drawn as a small chip with the
person's name now, and a thread reference (`#12`, one the server
resolved) as a small chip with the thread's title now, a link to it; a
doc, view or saved query reference (`#doc:<slug>`, `#view:<slug>`,
`#query:<name>`) the same way, with its title now.
-}

import Html exposing (Html)
import Html.Attributes exposing (attribute, class, href, rel, target)
import Ui.Person as Person


type Run
    = Plain String
    | Code String
    | Strong String
    | Link String
    | Tag String
    | Ref Int String
    | Named String String String


{-| What the server resolved in a message's words: its tags (`( written,
name now )`), the threads it references (`( id, title now )`) and the
docs, views and saved queries (`( kind, key, title now )`).
-}
type alias Marks =
    { tags : List ( String, String )
    , refs : List ( Int, String )
    , links : List ( String, String, String )
    }


{-| The runs, with each tag the server recorded (`( written, name now )`)
as a `Tag` run wherever its written words stand outside code and links.
-}
tokensWith : List ( String, String ) -> String -> List Run
tokensWith tags text =
    tokensMarked { tags = tags, refs = [], links = [] } text


{-| The runs, with each thread reference the server resolved as a `Ref`
run (`#` and the id, by `Workspace.Rules.refs/1`'s rule: the `#` at the
start or after a character that is not a letter, digit or `_`, digits
without a leading zero, not running on into a word) and each tag as a
`Tag` run, wherever they stand outside code and links. A `#` and digits
the server did not resolve (no such thread) stay words.
-}
tokensMarked : Marks -> String -> List Run
tokensMarked marks text =
    tokens text
        |> List.concatMap
            (\run ->
                case run of
                    Plain words ->
                        splitLinks marks.links words
                            |> List.concatMap
                                (\l ->
                                    case l of
                                        Plain w ->
                                            splitRefs marks.refs True w

                                        _ ->
                                            [ l ]
                                )
                            |> List.concatMap
                                (\r ->
                                    case r of
                                        Plain w ->
                                            List.foldl splitTag [ Plain w ] marks.tags

                                        _ ->
                                            [ r ]
                                )

                    _ ->
                        [ run ]
            )
        |> List.filter ((/=) (Plain ""))


{-| Each resolved `#<kind>:<key>` where it stands clear (the `#` at the
start or after a character that is not a word's; the key not running on
into a word or a hyphen), as a `Named` run.
-}
splitLinks : List ( String, String, String ) -> String -> List Run
splitLinks named words =
    let
        found =
            named
                |> List.concatMap
                    (\( kind, key, title ) ->
                        let
                            token =
                                "#" ++ kind ++ ":" ++ key

                            n =
                                String.length token
                        in
                        String.indexes token words
                            |> List.filter
                                (\i ->
                                    (i == 0 || not (endsWord (String.slice (i - 1) i words)))
                                        && (let
                                                next =
                                                    String.slice (i + n) (i + n + 1) words
                                            in
                                            not (endsWord next) && next /= "-"
                                           )
                                )
                            |> List.map (\i -> ( i, n, ( kind, key, title ) ))
                    )
                |> List.sortBy (\( i, _, _ ) -> i)
                |> List.head
    in
    case found of
        Just ( i, n, ( kind, key, title ) ) ->
            Plain (String.left i words) :: Named kind key title :: splitLinks named (String.dropLeft (i + n) words)

        Nothing ->
            [ Plain words ]


{-| `startsClear`: whatever stands before the words is not a word's
character (the start of a run; not right after a reference's digits).
-}
splitRefs : List ( Int, String ) -> Bool -> String -> List Run
splitRefs refs startsClear words =
    if refs == [] then
        [ Plain words ]

    else
        case nextRef refs startsClear words (String.indexes "#" words) of
            Just ( before, ( id, title ), after ) ->
                Plain before :: Ref id title :: splitRefs refs False after

            Nothing ->
                [ Plain words ]


nextRef : List ( Int, String ) -> Bool -> String -> List Int -> Maybe ( String, ( Int, String ), String )
nextRef refs startsClear words at =
    case at of
        [] ->
            Nothing

        i :: more ->
            let
                clear =
                    if i == 0 then
                        startsClear

                    else
                        not (endsWord (String.slice (i - 1) i words))

                digits =
                    String.dropLeft (i + 1) words
                        |> String.toList
                        |> takeWhile Char.isDigit
                        |> String.fromList

                n =
                    String.length digits

                found =
                    if clear && n > 0 && n <= 19 && not (String.startsWith "0" digits) && not (endsWord (String.slice (i + 1 + n) (i + 2 + n) words)) then
                        String.toInt digits
                            |> Maybe.andThen (\id -> List.filter (\( r, _ ) -> r == id) refs |> List.head)

                    else
                        Nothing
            in
            case found of
                Just ref ->
                    Just ( String.left i words, ref, String.dropLeft (i + 1 + n) words )

                Nothing ->
                    nextRef refs startsClear words more


takeWhile : (a -> Bool) -> List a -> List a
takeWhile ok list =
    case list of
        x :: rest ->
            if ok x then
                x :: takeWhile ok rest

            else
                []

        [] ->
            []


splitTag : ( String, String ) -> List Run -> List Run
splitTag ( written, name ) runs =
    if written == "" then
        runs

    else
        List.concatMap
            (\run ->
                case run of
                    Plain words ->
                        String.split written words
                            |> List.map Plain
                            |> List.intersperse (Tag name)

                    _ ->
                        [ run ]
            )
            runs


{-| Whom the words would tag, as the server will decide it
(`Workspace.Rules.tags/2`; the server's word is the one that counts): `@`
and the name of one of `people`, any case, the longest name first, the
`@` at the start or after a character that is not a letter, digit or `_`,
the name not running on into one. The ids, each once.
-}
tagged : List { a | id : String, name : String } -> String -> List String
tagged people text =
    let
        names =
            people
                |> List.filter (\p -> p.name /= "")
                |> List.sortBy (\p -> negate (String.length p.name))

        at i =
            let
                before =
                    String.slice (i - 1) i text
            in
            if i > 0 && endsWord before then
                Nothing

            else
                names
                    |> List.filter
                        (\p ->
                            let
                                n =
                                    String.length p.name
                            in
                            String.toLower (String.slice (i + 1) (i + 1 + n) text)
                                == String.toLower p.name
                                && not (endsWord (String.slice (i + 1 + n) (i + 2 + n) text))
                        )
                    |> List.head
                    |> Maybe.map .id
    in
    String.indexes "@" text
        |> List.filterMap at
        |> List.foldl
            (\id acc ->
                if List.member id acc then
                    acc

                else
                    acc ++ [ id ]
            )
            []


{-| A letter, digit or `_` (beyond ASCII, any character with a case).
-}
endsWord : String -> Bool
endsWord s =
    case String.uncons s of
        Just ( c, _ ) ->
            Char.isAlphaNum c || c == '_' || (Char.toCode c > 127 && Char.toUpper c /= Char.toLower c)

        Nothing ->
            False


{-| Words as one line, as a list shows them (the threads' previews, the
bell's excerpts): every run of spaces and line breaks one space; the CSS
cuts the rest with an ellipsis.
-}
oneLine : String -> String
oneLine words =
    words |> String.words |> String.join " "


{-| A tag being typed at the end of the words: what follows its `@`
(`pickQuery`). The composer's `@` picker filters by it.
-}
mentionQuery : String -> Maybe String
mentionQuery text =
    case pickQuery text of
        Just ( '@', query ) ->
            Just query

        _ ->
            Nothing


{-| A thread reference being typed at the end of the words: what follows
its `#` (`pickQuery`). The composer's `#` picker filters by it.
-}
refQuery : String -> Maybe String
refQuery text =
    case pickQuery text of
        Just ( '#', query ) ->
            Just query

        _ ->
            Nothing


{-| What the composer's picker offers for, at the end of the words: the
last `@` or `#` that starts the words or follows a character that is not
a letter, digit or `_` (the server's rule for tags and references), and
what follows it (on one line, at most 40 characters). The later of the
two, when both would do.
-}
pickQuery : String -> Maybe ( Char, String )
pickQuery text =
    let
        last mark =
            String.indexes (String.fromChar mark) text
                |> List.reverse
                |> List.filter (\i -> i == 0 || not (endsWord (String.slice (i - 1) i text)))
                |> List.head
                |> Maybe.andThen
                    (\i ->
                        let
                            query =
                                String.dropLeft (i + 1) text
                        in
                        if not (String.contains "\n" query) && String.length query <= 40 then
                            Just ( i, ( mark, query ) )

                        else
                            Nothing
                    )
    in
    case ( last '@', last '#' ) of
        ( Just ( a, at ), Just ( h, hash ) ) ->
            if a > h then
                Just at

            else
                Just hash

        ( Just ( _, at ), Nothing ) ->
            Just at

        ( Nothing, Just ( _, hash ) ) ->
            Just hash

        ( Nothing, Nothing ) ->
            Nothing


{-| The runs, in order. A backtick with no partner is plain; `**` with no
partner on its line is plain; an address ends at whitespace, and trailing
punctuation (`.,;:!?)`) stays outside it. A bold span is words only (no
link or chip inside it), and code wins over bold.
-}
tokens : String -> List Run
tokens text =
    splitCode text
        |> List.concatMap
            (\run ->
                case run of
                    Plain words ->
                        splitStrong words
                            |> List.concatMap
                                (\r ->
                                    case r of
                                        Plain w ->
                                            links w

                                        _ ->
                                            [ r ]
                                )

                    _ ->
                        [ run ]
            )
        |> List.filter ((/=) (Plain ""))


{-| `**words**` as a `Strong` run: the words between are on one line, not
empty, and neither start nor end with a space (as Markdown's emphasis
asks); any other `**` stays as it is written.
-}
splitStrong : String -> List Run
splitStrong words =
    case String.indexes "**" words of
        [] ->
            [ Plain words ]

        i :: _ ->
            let
                after =
                    String.dropLeft (i + 2) words

                inner =
                    String.indexes "**" after |> List.head |> Maybe.map (\j -> String.left j after)
            in
            case inner of
                Just w ->
                    if w /= "" && String.trim w == w && not (String.contains "\n" w) then
                        Plain (String.left i words) :: Strong w :: splitStrong (String.dropLeft (String.length w + 2) after)

                    else
                        Plain (String.left (i + 2) words) :: splitStrong after |> merge

                Nothing ->
                    [ Plain words ]


splitCode : String -> List Run
splitCode text =
    let
        parts =
            String.split "`" text

        count =
            List.length parts
    in
    parts
        |> List.indexedMap
            (\i part ->
                if modBy 2 i == 1 && i < count - 1 then
                    Code part

                else if modBy 2 i == 1 then
                    -- An unpaired backtick: put it back.
                    Plain ("`" ++ part)

                else
                    Plain part
            )
        |> merge


merge : List Run -> List Run
merge runs =
    case runs of
        (Plain a) :: (Plain b) :: rest ->
            merge (Plain (a ++ b) :: rest)

        x :: rest ->
            x :: merge rest

        [] ->
            []


links : String -> List Run
links words =
    case nextLink words of
        Nothing ->
            [ Plain words ]

        Just ( before, url, after ) ->
            Plain before :: Link url :: links after


nextLink : String -> Maybe ( String, String, String )
nextLink words =
    let
        at =
            [ String.indexes "https://" words, String.indexes "http://" words ]
                |> List.concat
                |> List.minimum
    in
    case at of
        Nothing ->
            Nothing

        Just i ->
            let
                rest =
                    String.dropLeft i words

                raw =
                    rest |> String.words |> List.head |> Maybe.withDefault ""

                rawEnd =
                    String.indexes raw rest |> List.head |> Maybe.withDefault 0

                url =
                    trimTail raw
            in
            if String.length url <= String.length "https://" then
                Nothing

            else
                Just
                    ( String.left i words
                    , url
                    , String.dropLeft (i + rawEnd + String.length url) words
                    )


trimTail : String -> String
trimTail url =
    if List.any (\c -> String.endsWith c url) [ ".", ",", ";", ":", "!", "?", ")", "'", "\"" ] then
        trimTail (String.dropRight 1 url)

    else
        url


view : String -> List (Html msg)
view text =
    viewWith [] text


{-| The words with their tags as chips (`( written, name now )` each).
-}
viewWith : List ( String, String ) -> String -> List (Html msg)
viewWith tags text =
    viewMarked (\_ -> "") { tags = tags, refs = [], links = [] } text


{-| The words with their tags and thread references as chips; `path`
gives a thread's address (a plain link, which the host's `onUrlRequest`
pushes: no reload). A reference's chip is `#` and the title, cut with an
ellipsis, the whole title its tooltip.
-}
viewMarked : (Int -> String) -> Marks -> String -> List (Html msg)
viewMarked path marks text =
    viewLinked { thread = path, base = "", who = always Nothing } marks text


{-| A doc's, a view's or a saved query's address under the Workspace's
page base: the doc, `docs?view=<slug>`, the query's page.
-}
linkPath : String -> String -> String -> String
linkPath base kind key =
    case kind of
        "view" ->
            base ++ "/docs?view=" ++ key

        "query" ->
            base ++ "/docs/queries/" ++ key

        _ ->
            base ++ "/docs/" ++ key


{-| Plain words with only their resolved doc, view and query references
as chips (a doc's Markdown words: nothing else is tokenised here).
-}
viewLinks : String -> List ( String, String, String ) -> String -> List (Html msg)
viewLinks base named words =
    splitLinks named words
        |> List.filter ((/=) (Plain ""))
        |> List.map
            (\run ->
                case run of
                    Named kind key title ->
                        chip base kind key title

                    Plain w ->
                        Html.text w

                    _ ->
                        Html.text ""
            )


{-| A doc's, view's or query's chip: its kind's icon and its title now,
the tip "Doc <slug>: <title>": unmistakably a link to a thing.
-}
chip : String -> String -> String -> String -> Html msg
chip base kind key title =
    Html.a
        [ href (linkPath base kind key)
        , class ("av-ref av-ref-" ++ kind)
        , attribute "data-tip"
            ((case kind of
                "view" ->
                    "View "

                "query" ->
                    "Query "

                _ ->
                    "Doc "
             )
                ++ key
                ++ ": "
                ++ title
            )
        , attribute ("data-" ++ kind) key
        ]
        [ Html.span
            [ class
                ("av-ico av-ref-ico is-12 av-ico-"
                    ++ (case kind of
                            "view" ->
                                "view-columns"

                            "query" ->
                                "chart-bar"

                            _ ->
                                "document-text"
                       )
                )
            , attribute "aria-hidden" "true"
            ]
            []
        , Html.text title
        ]


{-| `viewMarked`, with the docs, views and queries it references as chips
linking under `base` (the Workspace's page base): a quiet inline chip,
the title now, its kind its tooltip.
-}
viewLinked : { thread : Int -> String, base : String, who : String -> Maybe String } -> Marks -> String -> List (Html msg)
viewLinked paths marks text =
    let
        path =
            paths.thread
    in
    tokensMarked marks text
        |> List.map
            (\run ->
                case run of
                    Plain words ->
                        Html.text words

                    Code words ->
                        Html.code [ class "av-code" ] (breakable words)

                    Strong words ->
                        Html.strong [ class "av-strong" ] [ Html.text words ]

                    Link url ->
                        Html.a [ href url, target "_blank", rel "noopener noreferrer", class "av-link" ] (breakable url)

                    Tag name ->
                        Html.span
                            (class "av-tag"
                                :: (case paths.who name of
                                        Just person ->
                                            Person.hovers { id = person, name = name }

                                        Nothing ->
                                            [ attribute "data-tip" ("Tagged: " ++ name) ]
                                   )
                            )
                            [ Html.text ("@" ++ name) ]

                    Ref id title ->
                        Html.a [ href (path id), class "av-ref", attribute "data-tip" title, attribute "data-thread" (String.fromInt id) ]
                            [ Html.text ("#" ++ title) ]

                    Named kind key title ->
                        chip paths.base kind key title
            )


{-| A path or an address, with a place to wrap after each `/`, `.`, `_`
and `-` (a `<wbr>`: nothing when copied), so a long one wraps where it
reads, never mid-word.
-}
breakable : String -> List (Html msg)
breakable words =
    let
        flush acc chunk =
            if chunk == "" then
                acc

            else
                Html.text chunk :: acc

        step c ( acc, chunk ) =
            if c == '/' || c == '.' || c == '_' || c == '-' then
                ( Html.node "wbr" [] [] :: flush acc (chunk ++ String.fromChar c), "" )

            else
                ( acc, chunk ++ String.fromChar c )

        ( done, rest ) =
            String.foldl step ( [], "" ) words
    in
    List.reverse (flush done rest)
