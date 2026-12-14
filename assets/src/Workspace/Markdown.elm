module Workspace.Markdown exposing (Block(..), Inline(..), blocks, inlines, view, viewMarked, viewWith)

{-| A small, safe reading of Markdown, for a doc's body and a skill's
`SKILL.md` (docs/client.md, "Docs" and "Skills"): headings, paragraphs, lists, block quotes,
fenced code, tables kept as preformatted text, and inline code and bold.
Everything is drawn as text (`Html.text`): raw HTML stays words, and a
link is shown as its words and its address in brackets, never as an
anchor. Nothing else of Markdown is read; what is not understood is a
paragraph of words.
-}

import Html exposing (Html)
import Html.Attributes exposing (class)


type Block
    = Heading Int String
    | Paragraph String
    | Items Bool (List ( Int, String ))
    | Quote String
    | Code String
    | Chart String
    | Table String


type Inline
    = Words String
    | Mono String
    | Strong String


{-| The blocks of a text, in order.
-}
blocks : String -> List Block
blocks text =
    walk (String.lines (String.replace "\u{000D}" "" text)) [] |> List.reverse


walk : List String -> List Block -> List Block
walk lines acc =
    case lines of
        [] ->
            acc

        line :: rest ->
            let
                trimmed =
                    String.trimLeft line
            in
            if String.trim line == "" then
                walk rest acc

            else if String.startsWith "```" trimmed || String.startsWith "~~~" trimmed then
                let
                    fence =
                        String.left 3 trimmed

                    ( inside, after ) =
                        until (\l -> String.startsWith fence (String.trimLeft l)) rest

                    info =
                        String.trim (String.dropLeft 3 trimmed)
                in
                walk (List.drop 1 after)
                    ((if info == "chart" then
                        Chart (String.join "\n" inside)

                      else
                        Code (String.join "\n" inside)
                     )
                        :: acc
                    )

            else
                case heading trimmed of
                    Just ( level, words ) ->
                        walk rest (Heading level words :: acc)

                    Nothing ->
                        if String.startsWith "|" trimmed then
                            let
                                ( table, after ) =
                                    while (\l -> String.startsWith "|" (String.trimLeft l)) lines
                            in
                            walk after (Table (String.join "\n" (List.map String.trim table)) :: acc)

                        else if String.startsWith ">" trimmed then
                            let
                                ( quoted, after ) =
                                    while (\l -> String.startsWith ">" (String.trimLeft l)) lines
                            in
                            walk after (Quote (quoted |> List.map (String.trimLeft >> String.dropLeft 1 >> String.trim) |> String.join " ") :: acc)

                        else
                            case item line of
                                Just ( numbered, _, _ ) ->
                                    let
                                        ( list, after ) =
                                            items numbered lines []
                                    in
                                    walk after (Items numbered list :: acc)

                                Nothing ->
                                    let
                                        ( para, after ) =
                                            while (\l -> String.trim l /= "" && not (starts l)) rest
                                    in
                                    walk after (Paragraph (String.join " " (List.map String.trim (line :: para))) :: acc)


{-| Whether a line starts a block of its own (and so ends a paragraph).
-}
starts : String -> Bool
starts line =
    let
        t =
            String.trimLeft line
    in
    String.startsWith "```" t
        || String.startsWith "~~~" t
        || String.startsWith "|" t
        || String.startsWith ">" t
        || heading t
        /= Nothing
        || item line
        /= Nothing


heading : String -> Maybe ( Int, String )
heading t =
    let
        level =
            String.toList t |> takeWhile ((==) '#') |> List.length
    in
    if level >= 1 && level <= 6 && String.slice level (level + 1) t == " " then
        Just ( level, String.trim (String.dropLeft level t) )

    else
        Nothing


{-| A list item: numbered or not, its depth (two spaces a level) and its words.
-}
item : String -> Maybe ( Bool, Int, String )
item line =
    let
        t =
            String.trimLeft line

        depth =
            (String.length line - String.length t) // 2
    in
    if String.startsWith "- " t || String.startsWith "* " t || String.startsWith "+ " t then
        Just ( False, depth, String.dropLeft 2 t )

    else
        let
            digits =
                String.toList t |> takeWhile Char.isDigit |> List.length

            mark =
                String.slice digits (digits + 2) t
        in
        if digits >= 1 && digits <= 3 && (mark == ". " || mark == ") ") then
            Just ( True, depth, String.dropLeft (digits + 2) t )

        else
            Nothing


{-| The items of one list, each with the indented lines that continue it.
-}
items : Bool -> List String -> List ( Int, String ) -> ( List ( Int, String ), List String )
items numbered lines acc =
    case lines of
        line :: rest ->
            case item line of
                Just ( n, depth, words ) ->
                    if n == numbered || depth > 0 then
                        let
                            ( more, after ) =
                                while (\l -> String.trim l /= "" && String.startsWith " " l && item l == Nothing) rest
                        in
                        items numbered after (( depth, String.join " " (words :: List.map String.trim more) ) :: acc)

                    else
                        ( List.reverse acc, lines )

                Nothing ->
                    ( List.reverse acc, lines )

        [] ->
            ( List.reverse acc, [] )


while : (String -> Bool) -> List String -> ( List String, List String )
while ok lines =
    case lines of
        l :: rest ->
            if ok l then
                let
                    ( taken, after ) =
                        while ok rest
                in
                ( l :: taken, after )

            else
                ( [], lines )

        [] ->
            ( [], [] )


until : (String -> Bool) -> List String -> ( List String, List String )
until stop lines =
    while (not << stop) lines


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


{-| A line's inline pieces: code between matching runs of backticks, bold
between `**`, a link as its words and its address in brackets; the rest
words.
-}
inlines : String -> List Inline
inlines text =
    scan (String.toList text) [] [] |> merge


scan : List Char -> List Char -> List Inline -> List Inline
scan chars words acc =
    let
        flush =
            if words == [] then
                acc

            else
                Words (String.fromList (List.reverse words)) :: acc
    in
    case chars of
        [] ->
            List.reverse flush

        '`' :: _ ->
            let
                ticks =
                    takeWhile ((==) '`') chars |> List.length

                after =
                    List.drop ticks chars
            in
            case closing ticks after [] of
                Just ( code, rest ) ->
                    scan rest [] (Mono (String.trim (String.fromList code)) :: flush)

                Nothing ->
                    scan after (List.repeat ticks '`' ++ words) acc

        '*' :: '*' :: rest ->
            case closingStrong rest [] of
                Just ( bold, after ) ->
                    scan after [] (Strong (String.fromList bold) :: flush)

                Nothing ->
                    scan rest ('*' :: '*' :: words) acc

        '[' :: rest ->
            case link rest of
                Just ( label, address, after ) ->
                    scan after (List.reverse (String.toList (label ++ " (" ++ address ++ ")")) ++ words) acc

                Nothing ->
                    scan rest ('[' :: words) acc

        c :: rest ->
            scan rest (c :: words) acc


{-| The code up to a run of exactly `n` backticks, and what follows it.
-}
closing : Int -> List Char -> List Char -> Maybe ( List Char, List Char )
closing n chars code =
    case chars of
        [] ->
            Nothing

        '`' :: _ ->
            let
                run =
                    takeWhile ((==) '`') chars |> List.length
            in
            if run == n then
                Just ( List.reverse code, List.drop n chars )

            else
                closing n (List.drop run chars) (List.repeat run '`' ++ code)

        c :: rest ->
            closing n rest (c :: code)


closingStrong : List Char -> List Char -> Maybe ( List Char, List Char )
closingStrong chars bold =
    case chars of
        '*' :: '*' :: rest ->
            if bold == [] then
                Nothing

            else
                Just ( List.reverse bold, rest )

        '\n' :: _ ->
            Nothing

        c :: rest ->
            closingStrong rest (c :: bold)

        [] ->
            Nothing


{-| `label](address)` after a `[`: the label, the address and what follows.
-}
link : List Char -> Maybe ( String, String, List Char )
link chars =
    let
        label =
            takeWhile (\c -> c /= ']' && c /= '[') chars

        rest =
            List.drop (List.length label) chars
    in
    case rest of
        ']' :: '(' :: more ->
            let
                address =
                    takeWhile (\c -> c /= ')' && c /= ' ') more
            in
            case List.drop (List.length address) more of
                ')' :: after ->
                    Just ( String.fromList label, String.fromList address, after )

                _ ->
                    Nothing

        _ ->
            Nothing


merge : List Inline -> List Inline
merge pieces =
    case pieces of
        (Words a) :: (Words b) :: rest ->
            merge (Words (a ++ b) :: rest)

        x :: rest ->
            x :: merge rest

        [] ->
            []


{-| A text drawn: every piece as text, never as HTML or a link.
-}
view : String -> List (Html msg)
view =
    viewWith (\code -> block (Code code))


{-| A text drawn, its `chart` fences drawn by the function given (a doc's
charts, `Workspace.Chart`); `view` draws them as code.
-}
viewWith : (String -> Html msg) -> String -> List (Html msg)
viewWith chart text =
    viewMarked { chart = chart, words = \w -> [ Html.text w ] } text


{-| `viewWith`, its plain words drawn by the function given (a doc's
references as chips, `Workspace.Text.viewLinks`); still never HTML.
-}
viewMarked : { chart : String -> Html msg, words : String -> List (Html msg) } -> String -> List (Html msg)
viewMarked fns text =
    List.map
        (\b ->
            case b of
                Chart body ->
                    fns.chart body

                _ ->
                    blockWith fns.words b
        )
        (blocks text)


block : Block -> Html msg
block =
    blockWith (\w -> [ Html.text w ])


blockWith : (String -> List (Html msg)) -> Block -> Html msg
blockWith plain b =
    let
        draw =
            drawnWith plain
    in
    case b of
        Heading level words ->
            -- Under the page's own title: a document's # is the page's h2.
            (case level of
                1 ->
                    Html.h2

                2 ->
                    Html.h3

                _ ->
                    Html.h4
            )
                [ class ("av-md-h is-h" ++ String.fromInt (min level 3)) ]
                (draw words)

        Paragraph words ->
            Html.p [ class "av-md-p" ] (draw words)

        Items numbered list ->
            (if numbered then
                Html.ol

             else
                Html.ul
            )
                [ class "av-md-list" ]
                (List.map
                    (\( depth, words ) ->
                        Html.li [ class ("av-md-li is-depth-" ++ String.fromInt (min depth 3)) ] (draw words)
                    )
                    list
                )

        Quote words ->
            Html.blockquote [ class "av-md-quote" ] [ Html.p [] (draw words) ]

        Code code ->
            Html.pre [ class "av-md-pre" ] [ Html.code [] [ Html.text code ] ]

        Chart code ->
            Html.pre [ class "av-md-pre" ] [ Html.code [] [ Html.text code ] ]

        Table rows ->
            tableView rows


drawn : String -> List (Html msg)
drawn =
    drawnWith (\w -> [ Html.text w ])


drawnWith : (String -> List (Html msg)) -> String -> List (Html msg)
drawnWith plain words =
    List.concatMap
        (\piece ->
            case piece of
                Words w ->
                    plain w

                Mono m ->
                    [ Html.code [ class "av-md-code" ] [ Html.text m ] ]

                Strong s ->
                    [ Html.strong [] [ Html.text s ] ]
        )
        (inlines words)


{-| A table's rows as ruled rows of text cells (the `---` line left out;
the first row a header). A row whose cells do not split cleanly is still
words in a cell: nothing is ever HTML.
-}
tableView : String -> Html msg
tableView rows =
    let
        cells line =
            line
                |> String.trim
                |> (\l ->
                        if String.startsWith "|" l then
                            String.dropLeft 1 l

                        else
                            l
                   )
                |> (\l ->
                        if String.endsWith "|" l then
                            String.dropRight 1 l

                        else
                            l
                   )
                |> String.split "|"
                |> List.map String.trim

        rule line =
            String.all (\c -> c == '|' || c == '-' || c == ':' || c == ' ') line

        kept =
            String.lines rows |> List.filter (not << rule)
    in
    case kept of
        top :: body ->
            Html.div [ class "av-md-table-wrap" ]
                [ Html.table [ class "av-md-table" ]
                    [ Html.thead [] [ Html.tr [] (List.map (\c -> Html.th [] (drawn c)) (cells top)) ]
                    , Html.tbody [] (List.map (\l -> Html.tr [] (List.map (\c -> Html.td [] (drawn c)) (cells l))) body)
                    ]
                ]

        [] ->
            Html.text ""
