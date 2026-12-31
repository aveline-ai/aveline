module DocsChatTest exposing (suite)

{-| Docs in the chat (docs/client.md, "Docs in the chat"): a doc's, view's
or query's reference is a quiet chip with its title now; a doc's change is
a quiet line in the flow, folded as "3 changes"; a chart block in a
message draws in a box of fixed height, three at most; the picker offers
docs; and a tab still running the last release's decoders reads the new server's
answers (unknown fields are skipped).
-}

import Expect
import Html
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, containing, id, tag, text)
import Workspace.Api as W exposing (Author(..), Message)
import Workspace.Composer as Composer
import Workspace.Config as Config
import Workspace.Markdown as Markdown
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route
import Workspace.Text as Text exposing (Run(..))


agent : Author
agent =
    Agent W.deployer


message : Int -> String -> List W.Link -> Message
message n body links =
    { id = n, threadId = 7, kind = "text", author = agent, body = body, replies = [], card = Nothing, images = [], at = 1000 * n, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = links, form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


thread : W.Thread
thread =
    { id = 7, title = "here", lastMessageMs = 9000, lastMessageId = 3, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


event : Int -> Int -> Int -> W.DocEvent
event n after changes =
    { id = n, threadId = 7, afterId = after, slug = "pricing", title = Just "Pricing", change = "updated", why = "Added the yearly prices.", by = "The agent", changes = changes, at = 2000 }


opened : List Message -> List W.DocEvent -> Page.Model
opened messages events =
    Page.init Config.defaults (Route.Thread 7)
        |> Tuple.first
        |> step (GotThread 0 (Ok { role = "owner", me = "ann", thread = thread, shortcuts = [], messages = messages, more = False, people = [ { id = "ann", name = "Ann", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing } ], reactionKinds = [], docEvents = events, searchEvents = [], record = Nothing }))


step : Msg -> Page.Model -> Page.Model
step msg model =
    let
        ( next, _, _ ) =
            Page.update msg model
    in
    next


html : Page.Model -> Query.Single Msg
html model =
    Page.view model |> Query.fromHtml


suite : Test
suite =
    describe "Docs in the chat"
        [ describe "references"
            [ test "#doc:, #view: and #query: the server resolved are chips; others and near misses stay words" <|
                \_ ->
                    Text.tokensMarked { tags = [], refs = [], links = [ ( "doc", "pricing", "Pricing" ) ] } "see #doc:pricing, not a#doc:pricing or #doc:pricing-old or #doc:other"
                        |> Expect.equal [ Plain "see ", Named "doc" "pricing" "Pricing", Plain ", not a#doc:pricing or #doc:pricing-old or #doc:other" ]
            , test "in a message: a quiet chip with the title now, linking to the doc, the view, the query" <|
                \_ ->
                    opened [ message 1 "See #doc:pricing and #view:work-board and #query:by-day." [ { kind = "doc", key = "pricing", title = "Pricing" }, { kind = "view", key = "work-board", title = "Work board" }, { kind = "query", key = "by-day", title = "by-day" } ] ] []
                        |> html
                        |> Expect.all
                            [ Query.find [ class "av-ref-doc" ] >> Query.has [ text "Pricing", attribute (Html.Attributes.href "/workspace/docs/pricing"), attribute (Html.Attributes.attribute "data-tip" "Doc pricing: Pricing") ]
                            , Query.find [ class "av-ref-doc" ] >> Query.has [ class "av-ico-document-text" ]
                            , Query.find [ class "av-ref-view" ] >> Query.has [ text "Work board", attribute (Html.Attributes.href "/workspace/docs?view=work-board") ]
                            , Query.find [ class "av-ref-query" ] >> Query.has [ attribute (Html.Attributes.href "/workspace/docs/queries/by-day") ]
                            ]
            , test "the picker offers docs after the threads; choosing one writes #doc:<slug>" <|
                \_ ->
                    let
                        model =
                            opened [] []
                                |> step (DraftChanged (Just (Composer.Thread 7)) "#pri")
                                |> step (GotRefLinks (Ok [ ( "doc", "pricing", "Pricing" ), ( "doc", "runbook", "Runbook" ), ( "view", "prices", "Prices board" ) ]))
                    in
                    Expect.all
                        [ \m -> m |> html |> Query.find [ id "av-mentions" ] |> Query.has [ text "Pricing", text "Prices board" ]
                        , \m -> (m |> step (ReferLink ( "doc", "pricing", "Pricing" ))).draft |> Expect.equal "#doc:pricing "
                        ]
                        model
            ]
        , test "a doc's own Markdown draws its resolved references as chips, the rest as words" <|
            \_ ->
                Html.div [] (Markdown.viewMarked { chart = \_ -> Html.text "", words = Text.viewLinks "/workspace" [ ( "query", "by-day", "by-day" ) ] } "The saved query #query:by-day, not #query:other.")
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ class "av-ref-query" ] >> Query.has [ text "by-day", attribute (Html.Attributes.href "/workspace/docs/queries/by-day") ]
                        , Query.has [ text "not #query:other." ]
                        ]
        , describe "a doc's change in the thread"
            [ test "one quiet line where it stood, after its message; folded changes say how many; not a message" <|
                \_ ->
                    opened [ message 1 "Pricing is next." [], message 3 "Done." [] ] [ event 1 1 3 ]
                        |> html
                        |> Expect.all
                            [ Query.findAll [ class "av-doc-line" ] >> Query.count (Expect.equal 1)
                            , Query.find [ class "av-doc-line" ] >> Query.has [ text "The deployer updated ", text "Pricing", text ": Added the yearly prices.", text " · 3 changes" ]
                            , Query.findAll [ class "av-msg" ] >> Query.count (Expect.equal 2)

                            -- It ends the agent's group: two groups around it.
                            , Query.findAll [ class "av-group" ] >> Query.count (Expect.equal 2)
                            ]
            , test "a live line folds into the one it updates" <|
                \_ ->
                    opened [ message 1 "Pricing is next." [] ] [ event 1 1 1 ]
                        |> step (Incoming (encodeEvent 1 2))
                        |> html
                        |> Expect.all
                            [ Query.findAll [ class "av-doc-line" ] >> Query.count (Expect.equal 1)
                            , Query.find [ class "av-doc-line" ] >> Query.has [ text " · 2 changes" ]
                            ]
            ]
        , describe "a chart in a message"
            [ test "a block draws in a fixed box with Open the query; three at most, a fourth stays words" <|
                \_ ->
                    let
                        block =
                            "```chart\nquery: signups-by-day\ndraw: line\nx: day\ny: n\n```"
                    in
                    opened [ message 1 ("Sign-ups:\n" ++ String.join "\n" (List.repeat 4 block)) [] ] []
                        |> html
                        |> Expect.all
                            [ Query.findAll [ class "av-msg-chart" ] >> Query.count (Expect.equal 3)
                            , Query.findAll [ class "av-msg-chart" ] >> Query.first >> Query.has [ text "Open the query" ]
                            , Query.has [ text "Sign-ups:" ]
                            , Query.find [ class "av-msg" ] >> Query.findAll [ class "av-text" ] >> Query.count (Expect.equal 2)
                            , Query.find [ class "av-group" ] >> Query.has [ class "has-chart" ]
                            , Query.find [ class "av-msg" ] >> Query.has [ class "has-chart" ]
                            ]
            , test "a chart message's words are drawn like any message's: **bold** is bold, text first" <|
                \_ ->
                    opened [ message 1 "Games per day, from **Metrics growth**:\n\n```chart\nquery: metrics-daily\ndraw: line\nx: day\ny: n\n```" [] ] []
                        |> html
                        |> Query.find [ class "av-msg" ]
                        |> Expect.all
                            [ Query.find [ tag "strong" ] >> Query.has [ text "Metrics growth" ]
                            , Query.hasNot [ text "**" ]
                            , Query.children [] >> Query.first >> Query.has [ class "av-text" ]
                            ]
            , test "a message of words alone is not marked as a chart's: its bubble keeps its width" <|
                \_ ->
                    opened [ message 1 "Just words, with a ``` fence that is not a chart." [] ] []
                        |> html
                        |> Expect.all
                            [ Query.findAll [ class "has-chart" ] >> Query.count (Expect.equal 0)
                            , Query.findAll [ class "av-msg" ] >> Query.count (Expect.equal 1)
                            ]
            ]
        , describe "a thread's reads"
            [ test "a read that answers late (older than what the page holds) takes no message off the page" <|
                \_ ->
                    opened [ message 1 "first words" [], message 2 "came on the channel" [] ] []
                        |> step (GotThread 0 (Ok { role = "owner", me = "ann", thread = thread, shortcuts = [], messages = [ message 1 "first words" [] ], more = False, people = [ { id = "ann", name = "Ann", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing } ], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }))
                        |> html
                        |> Expect.all
                            [ Query.has [ text "first words" ]
                            , Query.has [ text "came on the channel" ]
                            , Query.findAll [ attribute (Html.Attributes.attribute "data-msg-id" "1") ] >> Query.count (Expect.equal 1)
                            ]
            ]
        , describe "a rolling deploy"
            [ test "the new decoders read an old server's answers: no links, no lines" <|
                \_ ->
                    Expect.all
                        [ \_ -> D.decodeString W.messageDecoder oldMessage |> Result.map .links |> Expect.equal (Ok [])
                        , \_ -> D.decodeString W.messageDecoder newMessage |> Result.map (.links >> List.map .title) |> Expect.equal (Ok [ "Pricing" ])
                        ]
                        ()
            ]
        ]


encodeEvent : Int -> Int -> E.Value
encodeEvent id changes =
    E.object
        [ ( "type", E.string "doc_event" )
        , ( "payload"
          , E.object
                [ ( "id", E.int id )
                , ( "thread_id", E.int 7 )
                , ( "after_id", E.int 1 )
                , ( "doc", E.object [ ( "slug", E.string "pricing" ), ( "title", E.string "Pricing" ) ] )
                , ( "change", E.string "updated" )
                , ( "why", E.string "Again." )
                , ( "by", E.object [ ( "kind", E.string "deployer" ), ( "name", E.string "The agent" ) ] )
                , ( "changes", E.int changes )
                , ( "at_ms", E.int 2000 )
                , ( "updated_ms", E.int 3000 )
                ]
          )
        ]


oldMessage : String
oldMessage =
    """{"id":1,"thread_id":7,"kind":"text","author":{"kind":"agent","agent_id":null,"name":"Agent"},"body":"See #doc:pricing","replies":[],"card":null,"images":[],"at_ms":1000,"client_ref":null,"aside":false,"tags":[],"reactions":[],"refs":[],"handover_ref":null}"""


newMessage : String
newMessage =
    String.dropRight 1 oldMessage ++ ""","links":[{"kind":"doc","key":"pricing","title":"Pricing"}]}"""


newPage : String
newPage =
    """{"role":"owner","me":"ann","thread":"""
        ++ threadJson
        ++ ""","shortcuts":[],"messages":["""
        ++ newMessage
        ++ """],"doc_events":[{"id":1,"thread_id":7,"after_id":1,"doc":{"slug":"pricing","title":"Pricing"},"change":"updated","why":"w","by":{"kind":"deployer","name":"The agent"},"changes":1,"at_ms":1,"updated_ms":1}],"more":false,"people":[],"reactions":[],"pinned":false}"""


threadJson : String
threadJson =
    """{"id":7,"title":"here","last_message_ms":9000,"last_message_id":1,"unread":0,"status":null,"needs_you":false,"preview":null,"archived":false,"agent":null,"started_by":null,"starter_agent":null,"messages":1,"releases":0,"participants":[],"pinned":false}"""
