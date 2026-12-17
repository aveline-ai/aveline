module BellTest exposing (suite)

{-| The bell in the host's bar (docs/client.md, "The bell"): the server's
entries as they come, NEW and EARLIER, which lobby lines ask the count
again, the count's words, and the time words.
-}

import Browser.Events
import Expect
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, text)
import Workspace.Bell as Bell
import Workspace.Config as Config
import Workspace.Time


item : String -> Bool -> E.Value
item subject unread =
    E.object
        [ ( "kind", E.string "workspace" )
        , ( "subject", E.string subject )
        , ( "line", E.string "The agent wrote" )
        , ( "sub", E.string ("Thread " ++ subject) )
        , ( "path", E.string ("/workspace/t/" ++ subject) )
        , ( "latest_ms", E.int 1000 )
        , ( "unread", E.bool unread )
        , ( "card", E.bool False )
        ]


page : List E.Value -> Result D.Error Bell.Page
page items =
    D.decodeValue Bell.pageDecoder
        (E.object [ ( "ok", E.bool True ), ( "unread", E.int 2 ), ( "items", E.list identity items ), ( "more", E.bool True ) ])


line : String -> String -> E.Value
line type_ kind =
    E.object [ ( "type", E.string type_ ), ( "payload", E.object [ ( "kind", E.string kind ) ] ) ]


subjects : List Bell.Item -> List String
subjects =
    List.map .subject


suite : Test
suite =
    describe "Workspace.Bell"
        [ test "an answer that comes with nobody looking marks nothing until somebody does; a panel put away owes nothing" <|
            \_ ->
                let
                    run =
                        List.foldl (\msg -> Bell.update msg >> Tuple.first) (Bell.init Config.defaults 2 |> Tuple.first)

                    answer =
                        Bell.GotPage (page [ item "1" True, item "2" False ] |> Result.withDefault { unread = 0, items = [], more = False, unreadable = [] } |> Ok)

                    away =
                        [ Bell.Toggled, Bell.Shown Browser.Events.Hidden, answer ]
                in
                Expect.all
                    [ \_ -> (run [ Bell.Toggled, answer ]).owed |> Expect.equal []
                    , \_ -> (run away).owed |> List.map .subject |> Expect.equal [ "1" ]
                    , \_ -> (run (away ++ [ Bell.Shown Browser.Events.Visible ])).owed |> Expect.equal []
                    , \_ -> (run (away ++ [ Bell.Closed ])).owed |> Expect.equal []
                    ]
                    ()
        , test "a note someone left the reader is read as one (an older server's entry is not)" <|
            \_ ->
                let
                    note =
                        E.object
                            [ ( "kind", E.string "workspace" )
                            , ( "subject", E.string "5" )
                            , ( "note", E.bool True )
                            , ( "line", E.string "Alex left you a note" )
                            , ( "sub", E.string "Prompts" )
                            , ( "path", E.string "/workspace/t/5" )
                            , ( "latest_ms", E.int 1000 )
                            , ( "unread", E.bool True )
                            , ( "card", E.bool False )
                            ]
                in
                case page [ note, item "2" False ] of
                    Ok p ->
                        Expect.equal (List.map (\i -> ( i.line, i.note )) p.items)
                            [ ( "Alex left you a note", True ), ( "The agent wrote", False ) ]

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "a page reads the server's shape; an entry it cannot read is left out" <|
            \_ ->
                case page [ item "1" True, E.object [ ( "kind", E.string "x" ) ], item "2" False ] of
                    Ok p ->
                        Expect.equal ( p.unread, subjects p.items, p.more ) ( 2, [ "1", "2" ], True )

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "an unread entry it cannot draw is marked read with the rest, first; a read one, or one of no subject, is not" <|
            \_ ->
                let
                    newer fields =
                        E.object (( "kind", E.string "x" ) :: ( "line", E.null ) :: fields)

                    at subject unread =
                        [ ( "subject", E.string subject ), ( "latest_ms", E.int 7 ), ( "unread", E.bool unread ) ]
                in
                case page [ item "1" True, newer (at "agent:9" True), newer (at "agent:8" False), newer [], item "2" False ] of
                    Ok p ->
                        Expect.equal ( subjects p.items, Bell.marks p.items p )
                            ( [ "1", "2" ], [ { subject = "agent:9", atMs = 7 }, { subject = "1", atMs = 1000 } ] )

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "an entry without `card` is not a card" <|
            \_ ->
                D.decodeValue Bell.itemDecoder
                    (E.object
                        [ ( "kind", E.string "workspace" )
                        , ( "subject", E.string "3" )
                        , ( "line", E.string "The agent asks to ship" )
                        , ( "sub", E.string "T" )
                        , ( "path", E.string "/workspace/t/3" )
                        , ( "latest_ms", E.int 5 )
                        , ( "unread", E.bool True )
                        ]
                    )
                    |> Result.map .card
                    |> Expect.equal (Ok False)
        , test "an entry carries what rang in its own words (an older server's: none)" <|
            \_ ->
                let
                    said =
                        E.object
                            [ ( "kind", E.string "workspace" )
                            , ( "subject", E.string "6" )
                            , ( "line", E.string "The agent wrote" )
                            , ( "excerpt", E.string "The rows now count releases." )
                            , ( "sub", E.string "list-row-facts" )
                            , ( "path", E.string "/workspace/t/6" )
                            , ( "latest_ms", E.int 1000 )
                            , ( "unread", E.bool True )
                            , ( "card", E.bool False )
                            ]
                in
                case page [ said, item "2" False ] of
                    Ok p ->
                        Expect.equal (List.map .excerpt p.items) [ "The rows now count releases.", "" ]

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "someone reacting to the reader's words asks the count again" <|
            \_ -> Expect.equal (Bell.heard (line "note" "")) True
        , test "NEW is the first page's unread entries; an older page only adds to EARLIER" <|
            \_ ->
                case page [ item "1" True, item "2" False, item "3" True, item "4" True ] of
                    Ok p ->
                        Bell.groups { items = p.items, first = 3 }
                            |> Tuple.mapBoth subjects subjects
                            |> Expect.equal ( [ "1", "3" ], [ "2", "4" ] )

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "the count is asked again for a message, a card, an archive, a rename, agents' entries, a read and a rejoin; not for a status, a release, a doc, a tag, a view, who is here, a photo or the skills (a sync or an ask rings no bell)" <|
            \_ ->
                [ line "activity" "text"
                , line "activity" "approval"
                , line "activity" "answer"
                , line "activity" "withdrawn"
                , line "activity" "archived"
                , line "activity" "thread"
                , line "activity" "status"
                , line "activity" "release"
                , line "activity" "doc"
                , line "activity" "skills"
                , line "activity" "docs"
                , line "activity" "agents"
                , line "activity" "members"
                , line "activity" "photo"
                , line "read" ""
                , line "joined" ""
                , line "connection" ""
                ]
                    |> List.map Bell.heard
                    |> Expect.equal [ True, True, True, True, True, True, False, False, False, False, False, True, False, False, True, True, False ]
        , test "the bell says its count, 9+ past nine, and draws none at zero" <|
            \_ ->
                let
                    bell n =
                        Bell.init Config.defaults n |> Tuple.first |> Bell.view (\p -> { id = p.id, name = p.name, src = Nothing, online = False }) |> Query.fromHtml
                in
                Expect.all
                    [ \_ -> bell 12 |> Query.find [ id "av-bell-count" ] |> Query.has [ text "9+" ]
                    , \_ -> bell 3 |> Query.find [ id "av-bell" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-label" "Notifications, 3 new") ]
                    , \_ -> bell 0 |> Query.findAll [ id "av-bell-count" ] |> Query.count (Expect.equal 0)
                    , \_ -> bell 0 |> Query.find [ id "av-bell" ] |> Query.has [ attribute (Html.Attributes.attribute "data-tip" "Notifications") ]
                    , \_ -> bell 3 |> Query.findAll [ class "av-bell-panel" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "a note wears the picture of whoever left it, photo or initial; the agent's entries its mark, a note of nobody known the bubbles" <|
            \_ ->
                let
                    note subject whose =
                        E.object
                            ([ ( "kind", E.string "workshop" )
                             , ( "subject", E.string subject )
                             , ( "note", E.bool True )
                             , ( "line", E.string "Left you a note" )
                             , ( "sub", E.string "Prompts" )
                             , ( "path", E.string "/w/acme/t/5" )
                             , ( "latest_ms", E.int 1000 )
                             , ( "unread", E.bool True )
                             ]
                                ++ whose
                            )

                    by id_ name =
                        [ ( "by", E.object [ ( "id", E.string id_ ), ( "name", E.string name ) ] ) ]

                    photo p =
                        if p.id == "kim" then
                            Just "/photo/9"

                        else
                            Nothing

                    entry subject =
                        Bell.init Config.defaults 0
                            |> Tuple.first
                            |> Bell.update Bell.Toggled
                            |> Tuple.first
                            |> Bell.update (Bell.GotPage (page [ note "1" (by "kim" "kim"), note "2" (by "gone" "gone"), note "3" [ ( "by", E.null ) ], item "4" True ] |> Result.withDefault { unread = 0, items = [], more = False, unreadable = [] } |> Ok))
                            |> Tuple.first
                            |> Bell.view (\p -> { id = p.id, name = p.name, src = photo p, online = False })
                            |> Query.fromHtml
                            |> Query.find [ attribute (Html.Attributes.attribute "data-subject" subject) ]
                in
                Expect.all
                    [ \_ -> entry "1" |> Query.has [ class "is-34", attribute (Html.Attributes.src "/photo/9") ]
                    , \_ -> entry "2" |> Expect.all [ Query.has [ class "is-person", text "G" ], Query.hasNot [ class "has-photo" ] ]
                    , \_ -> entry "3" |> Expect.all [ Query.has [ class "av-ico-chat-bubble-left-right" ], Query.hasNot [ class "is-person" ] ]
                    , \_ -> entry "4" |> Expect.all [ Query.has [ class "av-ico-sparkles" ], Query.hasNot [ class "is-person" ] ]
                    ]
                    ()
        , test "time words" <|
            \_ ->
                let
                    min =
                        60000
                in
                [ 0, 30000, 5 * min, 59 * min, 60 * min, 23 * 60 * min, 24 * 60 * min, 3 * 24 * 60 * min, 20 * 24 * 60 * min, -5000 ]
                    |> List.map (\d -> Workspace.Time.ago (1000000000000 + d) 1000000000000)
                    |> Expect.equal [ "just now", "just now", "5 min ago", "59 min ago", "1 h ago", "23 h ago", "yesterday", "3 d ago", "2 wk ago", "just now" ]
        ]
