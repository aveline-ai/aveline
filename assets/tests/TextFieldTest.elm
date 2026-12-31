module TextFieldTest exposing (suite)

{-| The shared text boxes (`Ui.Field`, `Ui.TextArea`; docs/client.md,
"Text fields"): the keyboard each kind of words asks for, the name, the
classes the sheet's phone rules hang on, and how a growing box grows.
-}

import Expect
import Fuzz
import Html.Attributes as A
import Test exposing (Test, describe, fuzz2, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag)
import Ui.Field as Field exposing (Kind(..), Named(..))
import Ui.TextArea as TextArea exposing (Grow(..))


kinds : List Kind
kinds =
    [ Words, Name, Search, Email, Code, Number ]


field : Kind -> Named -> Field.Config String
field kind named =
    { id = "f", kind = kind, named = named, look = "av-old-look", value = "v", onInput = identity, attrs = [] }


area : Grow -> String -> TextArea.Config String
area grow value =
    { id = "a", kind = Code, named = ByLabel, look = "av-old-look", grow = grow, value = value, onInput = identity, attrs = [] }


get : String -> Kind -> Maybe String
get name kind =
    Field.hints kind |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second


suite : Test
suite =
    describe "Text fields"
        [ describe "the keyboard a kind of words asks for"
            [ test "prose is capitalised by sentence and spell-checked; everything else is not spell-checked" <|
                \_ ->
                    List.map (get "spellcheck") kinds
                        |> Expect.equal [ Just "true", Just "false", Just "false", Just "false", Just "false", Just "false" ]
            , test "capitals: sentences for prose, words for a name, none for anything typed exactly" <|
                \_ ->
                    List.map (get "autocapitalize") kinds
                        |> Expect.equal [ Just "sentences", Just "words", Just "none", Just "none", Just "none", Just "none" ]
            , test "the keys: a search key and pad for a search, the @ pad for an email, digits for a number, the plain keys otherwise" <|
                \_ ->
                    ( List.map (get "inputmode") kinds, List.map (get "enterkeyhint") kinds )
                        |> Expect.equal
                            ( [ Nothing, Nothing, Just "search", Just "email", Nothing, Just "numeric" ]
                            , [ Nothing, Nothing, Just "search", Nothing, Nothing, Nothing ]
                            )
            , test "code is never corrected, completed or capitalised" <|
                \_ ->
                    [ get "autocorrect" Code, get "autocomplete" Code, get "autocapitalize" Code, get "spellcheck" Code ]
                        |> Expect.equal [ Just "off", Just "off", Just "none", Just "false" ]
            , test "an email is completed as one" <|
                \_ ->
                    get "autocomplete" Email |> Expect.equal (Just "email")
            , test "no kind says a thing twice" <|
                \_ ->
                    List.all (\k -> (Field.hints k |> List.map Tuple.first |> List.sort) == (Field.hints k |> List.map Tuple.first |> List.sort |> dedupe)) kinds
                        |> Expect.equal True
            ]
        , describe "a one-line field"
            [ test "is an input with its id, the part's class and the look it keeps" <|
                \_ ->
                    Field.view (field Words ByLabel)
                        |> Query.fromHtml
                        |> Query.has [ tag "input", id "f", class "av-field", class "av-old-look", attribute (A.type_ "text"), attribute (A.value "v") ]
            , test "carries its kind's attributes" <|
                \_ ->
                    Field.view (field Search ByLabel)
                        |> Query.fromHtml
                        |> Query.has (List.map (\( n, v ) -> attribute (A.attribute n v)) (Field.hints Search))
            , test "named by aria-label when no label is drawn for it; by its label otherwise" <|
                \_ ->
                    ( Field.named (Aria "Find a tag"), Field.named ByLabel )
                        |> Expect.equal ( [ ( "aria-label", "Find a tag" ) ], [] )
            , test "what the caller adds comes last, so it wins over the kind's" <|
                \_ ->
                    Field.view (field Words ByLabel |> (\c -> { c | attrs = [ A.attribute "enterkeyhint" "next" ] }))
                        |> Query.fromHtml
                        |> Query.has [ attribute (A.attribute "enterkeyhint" "next") ]
            ]
        , describe "a box of many lines"
            [ test "is a textarea with the part's class, the look it keeps and its kind's attributes" <|
                \_ ->
                    TextArea.view (area Fills "select 1")
                        |> Query.fromHtml
                        |> Query.has ([ tag "textarea", id "a", class "av-area", class "is-filling", class "av-old-look" ] ++ List.map (\( n, v ) -> attribute (A.attribute n v)) (Field.hints Code))
            , test "one that fills its place has no lines of its own" <|
                \_ ->
                    TextArea.rows Fills "a\nb\nc" |> Expect.equal Nothing
            , test "one that grows starts at its first lines, grows with its words, and stops at its cap" <|
                \_ ->
                    List.map (\n -> TextArea.rows (Grows { from = 2, cap = 6 }) (String.join "\n" (List.repeat n "words")))
                        [ 0, 1, 2, 3, 6, 7, 40 ]
                        |> Expect.equal (List.map Just [ 2, 2, 2, 3, 6, 6, 6 ])
            , fuzz2 (Fuzz.intRange -3 12) (Fuzz.intRange -3 12) "whatever it is given, it is never drawn with no line, fewer than its first, or more than its cap" <|
                \from cap ->
                    TextArea.rows (Grows { from = from, cap = cap }) (String.repeat 30 "x\n")
                        |> Maybe.map (\n -> n >= 1 && n >= from && n <= max (max 1 from) cap)
                        |> Expect.equal (Just True)
            , test "and is drawn with those lines" <|
                \_ ->
                    TextArea.view (area (Grows { from = 2, cap = 6 }) "a\nb\nc\nd")
                        |> Query.fromHtml
                        |> Query.has [ class "is-growing", attribute (A.rows 4) ]
            ]
        ]


dedupe : List comparable -> List comparable
dedupe sorted =
    case sorted of
        a :: b :: rest ->
            if a == b then
                dedupe (b :: rest)

            else
                a :: dedupe (b :: rest)

        _ ->
            sorted
