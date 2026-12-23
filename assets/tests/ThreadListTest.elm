module ThreadListTest exposing (suite)

{-| Finding threads (docs/client.md, "The threads' views and search"): the
list's three views and their menu, an archived thread's row drawn from
its record, the search box (a pause, an answer to older words dropped,
the last answer kept while the next comes), a search's rows with the
words marked, and what a server before any of it still shows.
-}

import Expect
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Time
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Http as Api
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route
import Workspace.TagFilter exposing (Key(..))
import Workspace.ThreadList as TL exposing (Does(..), Shown(..))


thread : W.Thread
thread =
    { id = 7, title = "profile-pictures", lastMessageMs = 9000, lastMessageId = 9, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = True, agent = Nothing, startedBy = Just "mia", starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


open : W.Thread
open =
    { thread | id = 8, title = "hover-card-on-phones", archived = False }


day : Int
day =
    86400000


{-| Noon, 20 December 2026 (UTC).
-}
now : Int
now =
    1797768000000


record : W.Record
record =
    { archivedMs = Just (now - 2 * day)
    , archivedBy = Just { name = "mara", role = Just "owner" }
    , summary = Just "Profile pictures, a person's card and the online dot."
    , questions = [ "How do I change my profile picture?", "What does a person's card show?", "Who sees the dot?", "Can I crop it?" ]
    , written = Just { by = "agent", name = "The deployer", atMs = Just 1 }
    , releases = [ "v25", "v26", "v27" ]
    , messages = 12
    }


ctx : TL.Context
ctx =
    { zone = Time.utc, now = now, href = \n -> "/w/harbor/threads/" ++ String.fromInt n, selected = Nothing }


found : W.FoundThread
found =
    { thread = thread
    , record = Just record
    , matchedIn = [ "question" ]
    , title = [ "profile-pictures" ]
    , summary = Just [ "Profile pictures, a person's card and the online dot." ]
    , questions = [ [ "What does a person's ", "card", " show?" ] ]
    }


finding : List W.FoundThread -> W.Finding
finding threads =
    { threads = threads, matched = "all", count = List.length threads }


step : Msg -> Page.Model -> Page.Model
step msg model =
    let
        ( next, _, _ ) =
            Page.update msg model
    in
    next


listing : List ( Int, W.Record ) -> List W.Thread -> W.Listing
listing records threads =
    { role = "owner", me = "sam", shortcuts = [], records = records, threads = threads, more = Nothing, people = [] }


page : Page.Model
page =
    Page.init Config.defaults Route.Inbox
        |> Tuple.first
        |> step (GotListing 0 (Ok (listing [] [ open ])))
        |> (\m -> { m | now = now })


html : Page.Model -> Query.Single Msg
html model =
    model |> Page.view |> Query.fromHtml


incoming : String -> E.Value -> Msg
incoming kind payload =
    Incoming (E.object [ ( "type", E.string kind ), ( "payload", payload ) ])


activity : String -> Int -> Msg
activity kind threadId =
    incoming "activity" (E.object [ ( "thread_id", E.int threadId ), ( "kind", E.string kind ) ])


suite : Test
suite =
    describe "Finding threads"
        [ describe "the views"
            [ test "three, in the menu's order, each with its words" <|
                \_ -> List.map TL.name TL.views |> Expect.equal [ "Open threads", "Archived", "All threads" ]
            , test "each keeps a thread by whether it is archived" <|
                \_ ->
                    List.map (\v -> ( TL.keeps v False, TL.keeps v True )) TL.views
                        |> Expect.equal [ ( True, False ), ( False, True ), ( True, True ) ]
            , test "the menu's keys: the arrows go round, Home and End to the ends, Space picks, Escape and Tab close" <|
                \_ ->
                    Expect.all
                        [ \_ -> TL.key Down TL.Open |> Expect.equal (Focus TL.Archived)
                        , \_ -> TL.key Down TL.All |> Expect.equal (Focus TL.Open)
                        , \_ -> TL.key Up TL.Open |> Expect.equal (Focus TL.All)
                        , \_ -> TL.key Up TL.Archived |> Expect.equal (Focus TL.Open)
                        , \_ -> TL.key Home TL.All |> Expect.equal (Focus TL.Open)
                        , \_ -> TL.key End TL.Open |> Expect.equal (Focus TL.All)
                        , \_ -> TL.key Press TL.Archived |> Expect.equal (TL.Pick TL.Archived)
                        , \_ -> TL.key Away TL.Archived |> Expect.equal Close
                        , \_ -> TL.key (Letter "a") TL.Open |> Expect.equal Naught
                        , \_ -> TL.key Right TL.Open |> Expect.equal Naught
                        ]
                        ()
            ]
        , describe "the search box"
            [ test "a phrase typed is one search; typed slowly, at most one a gap, and never the server's sixty a minute" <|
                \_ ->
                    let
                        -- What the page does with the box, in ms: a key at each time,
                        -- its pause's end, a gap's end. The searches sent, by time.
                        run keys =
                            let
                                events =
                                    List.concatMap (\at -> [ ( at, 0, Key at ) ]) keys

                                go queue find n sent =
                                    case List.sortBy (\( at, order, _ ) -> ( at, order )) queue of
                                        [] ->
                                            List.reverse sent

                                        ( at, _, event ) :: rest ->
                                            case event of
                                                Key _ ->
                                                    let
                                                        next =
                                                            TL.typed (String.repeat (n + 1) "a") find
                                                    in
                                                    go (( at + TL.pause, 1, Settled next.asked ) :: rest) next (n + 1) sent

                                                Settled asked ->
                                                    thenSend at rest n sent (TL.settled asked find)

                                                Cooled ->
                                                    thenSend at rest n sent (TL.cooled find)

                                thenSend at rest n sent ( find, send ) =
                                    if send then
                                        go (( at + TL.gap, 2, Cooled ) :: rest) find n (( at, find.words ) :: sent)

                                    else
                                        go rest find n sent
                            in
                            go events TL.idle 0 []

                        every ms count =
                            List.map (\i -> i * ms) (List.range 1 count)
                    in
                    Expect.all
                        [ -- Twenty-two keys, 120 ms apart: one search, of all of it.
                          \_ -> run (every 120 22) |> Expect.equal [ ( 22 * 120 + TL.pause, String.repeat 22 "a" ) ]

                        -- A key every 501 ms for over three minutes: each pause ends, but the gap holds any one minute to 55.
                        , \_ -> run (every 501 400) |> List.map Tuple.first |> busiestMinute |> Expect.atMost 55
                        , \_ -> run (every 501 120) |> List.map Tuple.first |> gaps |> List.minimum |> Maybe.withDefault 0 |> Expect.atLeast TL.gap

                        -- And the last search sent is of the last words typed.
                        , \_ -> run (every 501 120) |> List.reverse |> List.head |> Maybe.map Tuple.second |> Expect.equal (Just (String.repeat 120 "a"))
                        , \_ -> run (every 700 5) |> List.reverse |> List.head |> Maybe.map Tuple.second |> Expect.equal (Just (String.repeat 5 "a"))
                        , \_ -> (60000 // TL.gap) |> Expect.lessThan 60
                        ]
                        ()
            , test "a view picked while the box cools: the next search still waits its gap" <|
                \_ ->
                    let
                        ( sent, first ) =
                            TL.settled 1 (TL.typed "card" TL.idle)

                        again =
                            TL.typed "pin" (TL.cleared sent)
                    in
                    Expect.all
                        [ \_ -> first |> Expect.equal True
                        , \_ -> TL.searching (TL.cleared sent) |> Expect.equal False
                        , \_ -> TL.settled again.asked again |> Tuple.second |> Expect.equal False
                        , \_ -> TL.settled again.asked again |> Tuple.first |> TL.cooled |> Tuple.second |> Expect.equal True
                        , \_ -> TL.cooled (TL.cleared sent) |> Expect.equal ( { idle_ | asked = 2 }, False )
                        ]
                        ()
            , test "typed: a pause is asked for the newest words alone" <|
                \_ ->
                    let
                        one =
                            TL.typed "ca" TL.idle

                        two =
                            TL.typed "card" one
                    in
                    Expect.all
                        [ \_ -> TL.searching TL.idle |> Expect.equal False
                        , \_ -> TL.searching one |> Expect.equal True
                        , \_ -> one.waiting |> Expect.equal True
                        , \_ -> TL.settled one.asked two |> Expect.equal ( two, False )
                        , \_ -> TL.settled two.asked two |> Tuple.second |> Expect.equal True
                        , \_ -> TL.searching (TL.typed "   " TL.idle) |> Expect.equal False
                        , \_ -> TL.settled 1 (TL.typed "   " TL.idle) |> Tuple.second |> Expect.equal False
                        , \_ -> TL.pause |> Expect.equal 500
                        ]
                        ()
            , test "an answer to older words is dropped; the newest lands; the last one stays while the next comes" <|
                \_ ->
                    let
                        one =
                            TL.typed "ca" TL.idle

                        two =
                            TL.typed "card" one

                        landed =
                            TL.landed two.asked (Ok (finding [ found ])) two

                        three =
                            TL.typed "cards" landed
                    in
                    Expect.all
                        [ \_ -> TL.landed one.asked (Ok (finding [ found ])) two |> Expect.equal two
                        , \_ -> landed.shown |> Expect.equal (Got (finding [ found ]))
                        , \_ -> landed.waiting |> Expect.equal False
                        , \_ -> three.shown |> Expect.equal (Got (finding [ found ]))
                        , \_ -> three.waiting |> Expect.equal True
                        , \_ -> TL.landed three.asked (Err "60 searches a minute: wait a moment and search again.") three |> .shown |> Expect.equal (Refused "60 searches a minute: wait a moment and search again.")
                        ]
                        ()
            , test "emptied, the box is as it began but for its count: an answer on its way is dropped" <|
                \_ ->
                    let
                        asked =
                            TL.typed "card" TL.idle

                        emptied =
                            TL.typed "" (TL.landed asked.asked (Ok (finding [ found ])) asked)
                    in
                    Expect.all
                        [ \_ -> emptied.shown |> Expect.equal Nothing_
                        , \_ -> emptied.waiting |> Expect.equal False
                        , \_ -> TL.landed asked.asked (Ok (finding [ found ])) emptied |> Expect.equal emptied
                        , \_ -> TL.landed emptied.asked (Ok (finding [ found ])) emptied |> Expect.equal emptied
                        ]
                        ()
            , test "what it found, in words" <|
                \_ ->
                    let
                        said f =
                            TL.note { words = "card", asked = 1, waiting = False, shown = f, cooling = False, held = False }
                    in
                    Expect.all
                        [ \_ -> said (Got (finding [])) |> Expect.equal "No threads match."
                        , \_ -> said (Got (finding [ found ])) |> Expect.equal "1 thread matches."
                        , \_ -> said (Got (finding [ found, found ])) |> Expect.equal "2 threads match."
                        , \_ -> said (Got { threads = [ found, found ], matched = "all", count = 31 }) |> Expect.equal "The best 2 of 31 threads that match."
                        , \_ -> said (Refused "That search took too long: try fewer or plainer words.") |> Expect.equal "That search took too long: try fewer or plainer words."
                        , \_ -> TL.note TL.idle |> Expect.equal ""
                        , \_ -> TL.more (finding [ found ]) |> Expect.equal Nothing
                        , \_ -> TL.more { threads = [ found ], matched = "all", count = 31 } |> Expect.equal (Just "The best 1 of 31. More words narrow it.")
                        ]
                        ()
            ]
        , describe "a day, as a row says it"
            [ test "today, yesterday, the month and the day, and the year when it is another" <|
                \_ ->
                    Expect.all
                        [ \_ -> TL.day Time.utc now (now - 3600000) |> Expect.equal "today"
                        , \_ -> TL.day Time.utc now (now - day) |> Expect.equal "yesterday"
                        , \_ -> TL.day Time.utc now (now - 2 * day) |> Expect.equal "Dec 18"
                        , \_ -> TL.day Time.utc now (now - 400 * day) |> Expect.equal "Nov 15, 2025"
                        ]
                        ()
            ]
        , describe "an archived thread's row"
            [ test "its title, its summary, the first question and how many more, its releases and when it was archived" <|
                \_ ->
                    let
                        row =
                            TL.recordRow ctx thread (Just record) |> Query.fromHtml
                    in
                    Expect.all
                        [ Query.has [ tag "a", class "av-item", class "is-record", attribute (Html.Attributes.href "/w/harbor/threads/7") ]
                        , Query.find [ class "av-doc-row-title" ] >> Query.has [ text "profile-pictures" ]
                        , Query.find [ class "av-doc-row-snip" ] >> Query.has [ text "Profile pictures, a person's card and the online dot." ]
                        , Query.find [ class "av-trow-q" ] >> Query.has [ text "How do I change my profile picture?" ]
                        , Query.find [ class "av-trow-n" ] >> Query.has [ text "+3", attribute (Html.Attributes.attribute "aria-label" "3 more questions") ]
                        , Query.findAll [ class "av-acard-chip" ] >> Query.count (Expect.equal 2)
                        , Query.find [ class "av-doc-row-meta" ] >> Query.has [ text "v25 · v26 · v27 · archived Dec 18" ]
                        ]
                        row
            , test "one question has no count; more than three releases are counted" <|
                \_ ->
                    let
                        row =
                            TL.recordRow ctx thread (Just { record | questions = [ "Only one?" ], releases = [ "v1", "v2", "v3", "v4", "v5" ] }) |> Query.fromHtml
                    in
                    Expect.all
                        [ Query.findAll [ class "av-trow-n" ] >> Query.count (Expect.equal 0)
                        , Query.find [ class "av-doc-row-meta" ] >> Query.has [ text "v1 · v2 · v3 · +2 · archived Dec 18" ]
                        ]
                        row
            , test "archived with the bar's button (no summary, no questions): its title and the day" <|
                \_ ->
                    let
                        row =
                            TL.recordRow ctx thread (Just { record | summary = Nothing, questions = [], releases = [], archivedBy = Nothing, written = Nothing }) |> Query.fromHtml
                    in
                    Expect.all
                        [ Query.has [ text "profile-pictures" ]
                        , Query.findAll [ class "av-doc-row-snip" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ class "av-trow-chips" ] >> Query.count (Expect.equal 0)
                        , Query.find [ class "av-doc-row-meta" ] >> Query.has [ text "archived Dec 18" ]
                        ]
                        row
            , test "with no record read (a server before this): its title, and the day it was last written in" <|
                \_ ->
                    TL.recordRow ctx { thread | lastMessageMs = now - day } Nothing
                        |> Query.fromHtml
                        |> Query.find [ class "av-doc-row-meta" ]
                        |> Query.has [ text "archived yesterday" ]
            , test "it wears what any row does: the one open, unread, its count" <|
                \_ ->
                    TL.recordRow { ctx | selected = Just 7 } { thread | unread = 3 } (Just record)
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ class "is-active", class "is-unread" ]
                            , Query.find [ class "av-badge" ] >> Query.has [ class "is-on", text "3" ]
                            ]
            ]
        , describe "a search's row"
            [ test "the matched question first, its words marked; the summary left out when only a question matched" <|
                \_ ->
                    let
                        row =
                            TL.foundRow ctx (\_ -> "8:56 pm") found |> Query.fromHtml
                    in
                    Expect.all
                        [ Query.children [] >> Query.first >> Query.has [ class "av-doc-row-q", text "What does a person's " ]
                        , Query.find [ class "av-doc-row-q" ] >> Query.find [ tag "mark" ] >> Query.has [ text "card" ]
                        , Query.find [ class "av-doc-row-title" ] >> Query.has [ text "profile-pictures" ]
                        , Query.findAll [ class "av-doc-row-snip" ] >> Query.count (Expect.equal 0)
                        , Query.find [ class "av-archived-tag" ] >> Query.has [ text "Archived" ]
                        , Query.find [ class "av-doc-row-meta" ] >> Query.has [ text "v25 · v26 · v27 · Dec 18" ]
                        ]
                        row
            , test "a match in the title or the summary: the words marked there, the summary shown" <|
                \_ ->
                    let
                        row =
                            TL.foundRow ctx
                                (\_ -> "8:56 pm")
                                { found | thread = open, record = Nothing, matchedIn = [ "title", "summary" ], title = [ "hover-", "card", "-on-phones" ], summary = Just [ "… the person's ", "card", " opens under the thumb …" ], questions = [] }
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ Query.findAll [ class "av-doc-row-q" ] >> Query.count (Expect.equal 0)
                        , Query.find [ class "av-doc-row-title" ] >> Query.find [ tag "mark" ] >> Query.has [ text "card" ]
                        , Query.find [ class "av-doc-row-snip" ] >> Query.has [ text "… the person's ", text " opens under the thumb …" ]
                        , Query.find [ class "av-doc-row-snip" ] >> Query.find [ tag "mark" ] >> Query.has [ text "card" ]
                        , Query.find [ class "av-archived-tag" ] >> Query.has [ class "is-open", text "Open" ]
                        , Query.find [ class "av-doc-row-meta" ] >> Query.has [ text "active 8:56 pm" ]
                        ]
                        row
            , test "a match in a question and the summary shows both; one in the title alone shows the summary plain" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            TL.foundRow ctx (\_ -> "") { found | matchedIn = [ "question", "summary" ] }
                                |> Query.fromHtml
                                |> Query.findAll [ class "av-doc-row-snip" ]
                                |> Query.count (Expect.equal 1)
                        , \_ ->
                            TL.foundRow ctx (\_ -> "") { found | matchedIn = [ "title" ], questions = [] }
                                |> Query.fromHtml
                                |> Query.find [ class "av-doc-row-snip" ]
                                |> Query.findAll [ tag "mark" ]
                                |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "nothing a thread says is ever HTML: a title's tags are its words" <|
                \_ ->
                    TL.foundRow ctx (\_ -> "") { found | title = [ "<b>", "bold", "</b>" ] }
                        |> Query.fromHtml
                        |> Query.find [ class "av-doc-row-title" ]
                        |> Query.has [ text "<b>", text "</b>" ]
            ]
        , describe "what the server says"
            [ test "a search's answer: each thread's row, its record, where it matched and its parts" <|
                \_ ->
                    """{"ok":true,"threads":[{"id":7,"title":"profile-pictures","archived":true,"last_message_ms":9000,"last_message_id":9,"unread":0,
                       "record":{"archived_ms":5,"archived_by":null,"summary":"Pictures.","questions":["What does a card show?"],"written":null,"releases":["v25"],"messages":3},
                       "matched_in":["question"],"title_parts":["profile-pictures"],"summary_parts":["Pictures."],
                       "matched_questions":[{"text":"What does a card show?","parts":["What does a ","card"," show?"]}]}],
                       "matched":"any","count":4,"in":"all"}"""
                        |> D.decodeString W.findingDecoder
                        |> Result.map (\f -> ( ( f.matched, f.count ), List.map (\t -> ( t.thread.id, t.matchedIn, t.questions )) f.threads, List.map (\t -> ( Maybe.andThen .summary t.record, t.summary, t.title )) f.threads ))
                        |> Expect.equal (Ok ( ( "any", 4 ), [ ( 7, [ "question" ], [ [ "What does a ", "card", " show?" ] ] ) ], [ ( Just "Pictures.", Just [ "Pictures." ], [ "profile-pictures" ] ) ] ))
            , test "a row with none of the search's fields still reads: its title is its one part" <|
                \_ ->
                    """{"ok":true,"threads":[{"id":8,"title":"hover-card","last_message_ms":1,"last_message_id":1}]}"""
                        |> D.decodeString W.findingDecoder
                        |> Result.map (\f -> ( f.matched, f.count, List.map (\t -> ( t.title, t.summary, t.record )) f.threads ))
                        |> Expect.equal (Ok ( "all", 0, [ ( [ "hover-card" ], Nothing, Nothing ) ] ))
            ]
        , describe "on the page"
            [ test "the head is the view's menu button and New thread; under it the search box; no switch" <|
                \_ ->
                    html page
                        |> Expect.all
                            [ Query.find [ id "av-threads-view" ] >> Query.has [ text "Open threads", attribute (Html.Attributes.attribute "aria-expanded" "false"), attribute (Html.Attributes.attribute "aria-haspopup" "menu") ]
                            , Query.has [ id "av-new" ]
                            , Query.find [ id "av-threads-q" ] >> Query.has [ attribute (Html.Attributes.placeholder "Search threads"), attribute (Html.Attributes.type_ "search") ]
                            , Query.hasNot [ id "av-archived" ]
                            , Query.hasNot [ id "av-threads-menu" ]
                            ]
            , test "the button opens the menu: three rows, the view shown checked; a row picks its view" <|
                \_ ->
                    let
                        opened =
                            step OpenListMenu page
                    in
                    Expect.all
                        [ \_ -> html page |> Query.find [ id "av-threads-view" ] |> Event.simulate Event.click |> Event.expect OpenListMenu
                        , \_ -> html opened |> Query.find [ id "av-threads-menu" ] |> Query.findAll [ class "av-menu-row" ] |> Query.count (Expect.equal 3)
                        , \_ -> html opened |> Query.find [ id "av-threads-view-open" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-checked" "true"), text "Open threads" ]
                        , \_ -> html opened |> Query.find [ id "av-threads-view-archived" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-checked" "false"), text "Archived" ]
                        , \_ -> html opened |> Query.find [ id "av-threads-view-archived" ] |> Event.simulate Event.click |> Event.expect (PickListView TL.Archived)
                        , \_ -> html opened |> Query.find [ id "av-threads-view" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-expanded" "true") ]
                        , \_ -> html opened |> Query.find [ id "av-rail-scrim" ] |> Event.simulate Event.click |> Event.expect (CloseListMenu True)
                        , \_ -> step (CloseListMenu True) opened |> html |> Query.hasNot [ id "av-threads-menu" ]
                        , \_ -> step OpenListMenu opened |> .listMenu |> Expect.equal Nothing
                        , \_ -> step (ListMenuKey Down) opened |> .listMenu |> Expect.equal (Just TL.Archived)
                        , \_ -> opened |> step (ListMenuKey Down) |> step (ListMenuKey Press) |> .listView |> Expect.equal TL.Archived
                        , \_ -> step (ListMenuKey Away) opened |> .listMenu |> Expect.equal Nothing
                        ]
                        ()
            , test "Archived picked: the list is asked again, and only the archived list's answer lands in it" <|
                \_ ->
                    let
                        picked =
                            step (PickListView TL.Archived) page

                        landed =
                            step (GotArchived 0 (Ok (listing [ ( 7, record ) ] [ thread ]))) picked
                    in
                    Expect.all
                        [ \_ -> picked.threads |> Expect.equal []
                        , \_ -> picked.listMenu |> Expect.equal Nothing
                        , \_ -> html picked |> Query.find [ id "av-threads-view" ] |> Query.has [ text "Archived" ]
                        , \_ -> step (GotListing 0 (Ok (listing [] [ open ]))) picked |> .threads |> Expect.equal []
                        , \_ -> step (GotAll 0 (Ok (listing [] [ open, thread ]))) picked |> .threads |> Expect.equal []
                        , \_ -> landed.threads |> List.map .id |> Expect.equal [ 7 ]
                        , \_ -> html landed |> Query.find [ class "is-record" ] |> Query.has [ text "Profile pictures, a person's card and the online dot.", text "v25 · v26 · v27 · archived Dec 18" ]
                        , \_ -> step (GotArchived 0 (Ok (listing [ ( 7, record ) ] [ thread ]))) page |> .threads |> List.map .id |> Expect.equal [ 8 ]
                        , \_ ->
                            step (GotArchived 0 (Ok (listing [] []))) picked
                                |> html
                                |> Query.find [ class "av-list-empty" ]
                                |> Query.has [ text "No archived threads yet." ]
                        , \_ -> step (PickListView TL.Archived) landed |> .threads |> List.map .id |> Expect.equal [ 7 ]
                        ]
                        ()
            , test "among the archived, one brought back leaves the list live; one archived elsewhere has the list asked again" <|
                \_ ->
                    let
                        landed =
                            page
                                |> step (PickListView TL.Archived)
                                |> step (GotArchived 0 (Ok (listing [ ( 7, record ) ] [ thread ])))
                    in
                    Expect.all
                        [ \_ -> step (activity "unarchived" 7) landed |> .threads |> Expect.equal []
                        , \_ ->
                            -- The answer asked before it was brought back still says archived: it does not come back.
                            landed
                                |> step (activity "unarchived" 7)
                                |> step (GotArchived 0 (Ok (listing [ ( 7, record ) ] [ thread ])))
                                |> .threads
                                |> Expect.equal []
                        , \_ ->
                            Page.update (activity "archived" 9) landed
                                |> (\( _, cmd, _ ) -> cmd /= Cmd.none)
                                |> Expect.equal True
                        , \_ ->
                            Page.update (activity "archived" 9) page
                                |> (\( _, cmd, _ ) -> cmd == Cmd.none)
                                |> Expect.equal True
                        ]
                        ()
            , test "a further page of another view never lands; the archived view's does, with its records" <|
                \_ ->
                    let
                        paged =
                            page
                                |> step (PickListView TL.Archived)
                                |> step (GotArchived 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [ ( 7, record ) ], threads = [ thread ], more = Just "1_7", people = [] }))
                                |> step MoreThreads

                        older =
                            listing [ ( 5, { record | summary = Just "Older." } ) ] [ { thread | id = 5, title = "older" } ]
                    in
                    Expect.all
                        [ \_ -> step (GotMoreThreads 0 TL.Open (Ok older)) paged |> .threads |> List.map .id |> Expect.equal [ 7 ]
                        , \_ -> step (GotMoreThreads 0 TL.All (Ok older)) paged |> .threads |> List.map .id |> Expect.equal [ 7 ]
                        , \_ -> step (GotMoreThreads 0 TL.Archived (Ok older)) paged |> .threads |> List.map .id |> Expect.equal [ 7, 5 ]
                        , \_ -> step (GotMoreThreads 0 TL.Archived (Ok older)) paged |> html |> Query.has [ text "Older." ]
                        ]
                        ()
            , test "typing searches after a pause: the title says All threads, the rows are the search's, and emptied the list is back" <|
                \_ ->
                    let
                        typed =
                            step (FindTyped "card") page

                        landed =
                            step (GotFound typed.find.asked (Ok (finding [ found, { found | thread = open, record = Nothing, matchedIn = [ "title" ], title = [ "hover-", "card", "-on-phones" ], summary = Nothing, questions = [] } ]))) typed
                    in
                    Expect.all
                        [ \_ -> html page |> Query.find [ id "av-threads-q" ] |> Event.simulate (Event.input "card") |> Event.expect (FindTyped "card")
                        , \_ -> html typed |> Query.find [ id "av-threads-view" ] |> Query.has [ text "All threads" ]
                        , \_ -> html typed |> Query.findAll [ class "av-item" ] |> Query.count (Expect.equal 0)
                        , \_ -> html landed |> Query.find [ id "av-found" ] |> Query.findAll [ class "is-found" ] |> Query.count (Expect.equal 2)
                        , \_ -> html landed |> Query.find [ id "av-found" ] |> Query.findAll [ tag "mark" ] |> Query.count (Expect.equal 2)
                        , \_ -> html landed |> Query.has [ text "2 threads match." ]
                        , \_ -> step (GotFound 0 (Ok (finding [ found ]))) typed |> .find |> Expect.equal typed.find
                        , \_ -> step (FindTyped "") landed |> html |> Query.findAll [ class "is-found" ] |> Query.count (Expect.equal 0)
                        , \_ -> step (FindTyped "") landed |> html |> Query.find [ id "av-threads-view" ] |> Query.has [ text "Open threads" ]
                        , \_ -> step (FindTyped "") landed |> html |> Query.findAll [ class "av-item" ] |> Query.count (Expect.equal 1)
                        , \_ -> step (FindSettled 99) typed |> Expect.equal typed
                        ]
                        ()
            , test "nothing found, any word, more than shown, and a refusal each say so" <|
                \_ ->
                    let
                        typed =
                            step (FindTyped "card") page

                        got answer =
                            step (GotFound typed.find.asked answer) typed |> html
                    in
                    Expect.all
                        [ \_ -> got (Ok (finding [])) |> Query.find [ id "av-found-none" ] |> Query.has [ text "No threads match, open or archived." ]
                        , \_ -> got (Ok { threads = [ found ], matched = "any", count = 1 }) |> Query.has [ text "No thread has every word: these have some." ]
                        , \_ -> got (Ok { threads = [ found ], matched = "all", count = 31 }) |> Query.has [ text "The best 1 of 31. More words narrow it." ]
                        , \_ -> got (Err (Api.ApiError { code = "search_limited", message = "60 searches a minute: wait a moment and search again." })) |> Query.find [ id "av-found-refused" ] |> Query.has [ text "60 searches a minute: wait a moment and search again." ]
                        ]
                        ()
            , test "picking a view ends a search" <|
                \_ ->
                    page
                        |> step (FindTyped "card")
                        |> step (PickListView TL.All)
                        |> Expect.all
                            [ .find >> TL.searching >> Expect.equal False
                            , .listView >> Expect.equal TL.All
                            , html >> Query.find [ id "av-threads-q" ] >> Query.has [ attribute (Html.Attributes.value "") ]
                            ]
            ]
        ]


type Event
    = Key Int
    | Settled Int
    | Cooled


{-| The most searches sent in any one minute.
-}
busiestMinute : List Int -> Int
busiestMinute times =
    times
        |> List.map (\from -> List.length (List.filter (\t -> t >= from && t < from + 60000) times))
        |> List.maximum
        |> Maybe.withDefault 0


gaps : List Int -> List Int
gaps times =
    List.map2 (\a b -> b - a) times (List.drop 1 times)


idle_ : TL.Find
idle_ =
    TL.idle
