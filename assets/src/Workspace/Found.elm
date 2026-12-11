module Workspace.Found exposing (Snippet, matchedQuestionsDecoder, parts, snippetsDecoder)

{-| What a docs search matched (docs/workspace.md, "Searching the docs"):
a doc's matched questions and its snippets, each as parts whose odd
places are the matched words. Every part is drawn with `Html.text`, a
matched one inside a `<mark>`: nothing from a doc is ever HTML.

Both fields are new in 0.14.2: an answer from an older server has
neither, and decodes as none.

-}

import Html exposing (Html)
import Html.Attributes exposing (class)
import Json.Decode as D


{-| A snippet of a doc's body: the heading it sits under (none before
the first heading, or in a body with none) and its parts.
-}
type alias Snippet =
    { heading : Maybe String, parts : List String }


{-| Parts as text: plain, marked, plain, ...
-}
parts : List String -> List (Html msg)
parts =
    List.indexedMap
        (\i p ->
            if modBy 2 i == 1 then
                Html.mark [ class "av-found-mark" ] [ Html.text p ]

            else
                Html.text p
        )


{-| A row's `matched_questions`, each its parts; none when absent.
-}
matchedQuestionsDecoder : D.Decoder (List (List String))
matchedQuestionsDecoder =
    D.oneOf
        [ D.field "matched_questions" (D.list (D.field "parts" (D.list D.string)))
        , D.succeed []
        ]


{-| A row's `snippets`; none when absent.
-}
snippetsDecoder : D.Decoder (List Snippet)
snippetsDecoder =
    D.oneOf
        [ D.field "snippets"
            (D.list
                (D.map2 Snippet
                    (D.field "heading" (D.nullable D.string))
                    (D.field "parts" (D.list D.string))
                )
            )
        , D.succeed []
        ]
