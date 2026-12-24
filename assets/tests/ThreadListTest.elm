module ThreadListTest exposing (suite)

{-| The threads' list (docs/client.md, "The threads' views"): its three
views and their menu, an archived thread's row drawn from its record,
and the way to the Search Desk where its search box was.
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
import Workspace.ThreadList as TL exposing (Does(..))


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
        , describe "on the page"
            [ test "the head is the view's menu button, the way to the Search Desk (a magnifier, set to threads) and New thread; no box, no switch" <|
                \_ ->
                    html page
                        |> Expect.all
                            [ Query.find [ id "av-threads-view" ] >> Query.has [ text "Open threads", attribute (Html.Attributes.attribute "aria-expanded" "false"), attribute (Html.Attributes.attribute "aria-haspopup" "menu") ]
                            , Query.has [ id "av-new" ]
                            , Query.find [ id "av-threads-search" ] >> Query.has [ tag "a", class "av-icon-btn", attribute (Html.Attributes.href "/workspace/search?in=threads"), attribute (Html.Attributes.attribute "aria-label" "Search threads and messages") ]
                            , Query.hasNot [ id "av-threads-q" ]
                            , Query.hasNot [ tag "input" ]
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
            ]
        ]
