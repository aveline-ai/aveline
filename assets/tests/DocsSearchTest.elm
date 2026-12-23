module DocsSearchTest exposing (suite)

{-| Searching the docs (docs/client.md, "Docs"; docs/workspace.md,
"Searching the docs"): a row's matched question first, snippets under
its title with their headings, the matched words in `<mark>` and every
part as text; a row from a server before 0.14.2 still decodes; the
older answers block only for such a server.
-}

import Expect
import Html
import Json.Decode as D
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (class, id, tag, text)
import Time
import Workspace.Config as Config
import Workspace.DocsPane as Docs
import Workspace.Found as Found
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route exposing (DocsAt(..))


suite : Test
suite =
    describe "Searching the docs"
        [ marks
        , decoding
        , rows
        , pause
        ]


now : Int
now =
    1795000000000


step : Page.Msg -> Page.Model -> Page.Model
step msg model =
    let
        ( next, _, _ ) =
            Page.update msg model
    in
    next


searched : List Docs.Item -> List { slug : String, title : String, question : String } -> Query.Single Page.Msg
searched items answers =
    Page.init Config.defaults (Route.Docs DocList)
        |> Tuple.first
        |> step (Tick (Time.millisToPosix now))
        |> step (GotListing 0 (Ok { role = "member", me = "u-bo", shortcuts = [], records = [], threads = [], more = Nothing, people = [] }))
        |> step (DocsMsg (Docs.Typed "approves deploy"))
        |> step (DocsMsg (Docs.GotList 1 False (Ok { docs = items, more = Nothing, answers = answers, pins = Nothing, tally = Nothing, view = Nothing })))
        |> Page.view
        |> Query.fromHtml


row : Docs.Item
row =
    { slug = "shipping"
    , title = "Shipping"
    , tags = []
    , version = 2
    , orientation = False
    , by = { kind = "user", id = Nothing, name = "Ann", role = Nothing, for = Nothing }
    , atMs = now - 60000
    , matchedQuestions = [ [ "Who can ", "approve", " a ", "deploy", "?" ] ]
    , snippets =
        [ { heading = Just "Approving", parts = [ "An owner ", "approves", " a <b>deploy</b> <script>x</script>" ] }
        , { heading = Nothing, parts = [ "Then the agent ", "ships", "" ] }
        ]
    }


marks : Test
marks =
    describe "marks"
        [ test "odd parts are marked, even parts plain, all of it text" <|
            \_ ->
                let
                    h =
                        Html.div [] (Found.parts [ "a ", "<b>x</b>", " c" ]) |> Query.fromHtml
                in
                Expect.all
                    [ \_ -> h |> Query.findAll [ tag "mark" ] |> Query.count (Expect.equal 1)
                    , \_ -> h |> Query.find [ tag "mark" ] |> Query.has [ class "av-found-mark", text "<b>x</b>" ]
                    , \_ -> h |> Query.findAll [ tag "b" ] |> Query.count (Expect.equal 0)
                    , \_ -> h |> Query.has [ text "a ", text " c" ]
                    ]
                    ()
        , test "no parts, nothing; one part, plain" <|
            \_ ->
                Expect.all
                    [ \_ -> Html.div [] (Found.parts []) |> Query.fromHtml |> Query.children [] |> Query.count (Expect.equal 0)
                    , \_ -> Html.div [] (Found.parts [ "plain" ]) |> Query.fromHtml |> Query.findAll [ tag "mark" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        ]


oldRow : String
oldRow =
    """{"slug":"shipping","title":"Shipping","summary":null,"tags":[],"version":2,"orientation":false,"why":"w","by":{"kind":"user","id":"u","name":"Ann","role_at_write":"owner"},"at_ms":1}"""


newRow : String
newRow =
    """{"slug":"shipping","title":"Shipping","summary":null,"tags":[],"version":2,"orientation":false,"why":"w","by":{"kind":"user","id":"u","name":"Ann","role_at_write":"owner"},"at_ms":1,"matched_in":["question","body"],"matched_questions":[{"text":"Who can approve?","parts":["Who can ","approve","?"]}],"snippets":[{"heading":"Approving","text":"An owner approves","parts":["An owner ","approves",""]},{"heading":null,"text":"x","parts":["x"]}],"later":"ignored"}"""


decoding : Test
decoding =
    describe "the wire, old and new"
        [ test "a row from a server before 0.14.2 decodes, with no matches" <|
            \_ ->
                case D.decodeString Docs.itemDecoder oldRow of
                    Ok i ->
                        Expect.equal ( i.slug, i.matchedQuestions, i.snippets ) ( "shipping", [], [] )

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "a row from 0.14.2 decodes its questions and snippets; unknown fields are ignored" <|
            \_ ->
                case D.decodeString Docs.itemDecoder newRow of
                    Ok i ->
                        Expect.equal ( i.matchedQuestions, i.snippets )
                            ( [ [ "Who can ", "approve", "?" ] ]
                            , [ { heading = Just "Approving", parts = [ "An owner ", "approves", "" ] }, { heading = Nothing, parts = [ "x" ] } ]
                            )

                    Err e ->
                        Expect.fail (D.errorToString e)
        ]


rows : Test
rows =
    describe "a search's rows"
        [ test "the matched question first, then the title, then the snippets with their headings" <|
            \_ ->
                let
                    r =
                        searched [ row ] [ { slug = "shipping", title = "Shipping", question = "Who can approve a deploy?" } ]
                            |> Query.find [ id "av-doc-row-shipping" ]
                in
                Expect.all
                    [ \_ -> r |> Query.children [] |> Query.first |> Query.has [ class "av-doc-row-q" ]
                    , \_ -> r |> Query.find [ class "av-doc-row-q" ] |> Query.findAll [ tag "mark" ] |> Query.count (Expect.equal 2)
                    , \_ -> r |> Query.children [] |> Query.index 1 |> Query.has [ class "av-doc-row-title", text "Shipping" ]
                    , \_ -> r |> Query.findAll [ class "av-doc-row-snip" ] |> Query.count (Expect.equal 2)
                    , \_ -> r |> Query.findAll [ class "av-doc-row-snip" ] |> Query.first |> Query.find [ class "av-doc-row-head" ] |> Query.has [ text "Approving" ]
                    , \_ -> r |> Query.findAll [ class "av-doc-row-snip" ] |> Query.index 1 |> Query.findAll [ class "av-doc-row-head" ] |> Query.count (Expect.equal 0)
                    , \_ -> r |> Query.findAll [ tag "script" ] |> Query.count (Expect.equal 0)
                    , \_ -> r |> Query.findAll [ tag "b" ] |> Query.count (Expect.equal 0)
                    , \_ -> r |> Query.has [ text " a <b>deploy</b> <script>x</script>" ]
                    ]
                    ()
        , test "rows that carry their matches: no answers block above them" <|
            \_ ->
                searched [ row ] [ { slug = "shipping", title = "Shipping", question = "Who can approve a deploy?" } ]
                    |> Query.findAll [ id "av-docs-answers" ]
                    |> Query.count (Expect.equal 0)
        , test "an older server's answer: plain rows, and the answers block as before" <|
            \_ ->
                let
                    h =
                        searched [ { row | matchedQuestions = [], snippets = [] } ] [ { slug = "shipping", title = "Shipping", question = "Who can approve a deploy?" } ]
                in
                Expect.all
                    [ \_ -> h |> Query.find [ id "av-docs-answers" ] |> Query.has [ text "Who can approve a deploy?" ]
                    , \_ -> h |> Query.findAll [ class "av-doc-row-snip" ] |> Query.count (Expect.equal 0)
                    , \_ -> h |> Query.findAll [ class "av-doc-row-q" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        ]


pause : Test
pause =
    describe "the box asks once a pause in the typing"
        [ test "it waits at least half a second after the last key (the server allows 60 searches a minute)" <|
            \_ -> Expect.atLeast 500 Docs.searchPause
        , test "a burst of keys: only the last key's pause is current, and only its answer is drawn" <|
            \_ ->
                let
                    typed =
                        Page.init Config.defaults (Route.Docs DocList)
                            |> Tuple.first
                            |> step (Tick (Time.millisToPosix now))
                            |> step (GotListing 0 (Ok { role = "member", me = "u-bo", shortcuts = [], records = [], threads = [], more = Nothing, people = [] }))
                            |> step (DocsMsg (Docs.Typed "a"))
                            |> step (DocsMsg (Docs.Typed "ap"))
                            |> step (DocsMsg (Docs.Typed "app"))
                            |> step (DocsMsg (Docs.Settled 1))
                            |> step (DocsMsg (Docs.Settled 2))
                in
                Expect.all
                    [ \_ ->
                        typed
                            |> step (DocsMsg (Docs.GotList 2 False (Ok { docs = [ row ], more = Nothing, answers = [], pins = Nothing, tally = Nothing, view = Nothing })))
                            |> Page.view
                            |> Query.fromHtml
                            |> Query.findAll [ id "av-doc-row-shipping" ]
                            |> Query.count (Expect.equal 0)
                    , \_ ->
                        typed
                            |> step (DocsMsg (Docs.Settled 3))
                            |> step (DocsMsg (Docs.GotList 3 False (Ok { docs = [ row ], more = Nothing, answers = [], pins = Nothing, tally = Nothing, view = Nothing })))
                            |> Page.view
                            |> Query.fromHtml
                            |> Query.findAll [ id "av-doc-row-shipping" ]
                            |> Query.count (Expect.equal 1)
                    ]
                    ()
        ]
