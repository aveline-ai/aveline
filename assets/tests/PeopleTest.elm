module PeopleTest exposing (suite)

{-| People to people in a thread (docs/client.md, "Asides, reactions,
typing"): which words tag whom (the composer's guess at the server's
rule), tags drawn as chips, an aside marked as one, the composer's
warning and its `@` picker, who is typing, and reactions with their
counts, the reader's own lit, and their picker.
-}

import Expect
import Html.Attributes
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Time
import Workspace.Api as W exposing (Author(..), Message)
import Workspace.Composer as Composer
import Workspace.Config as Config
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route
import Workspace.Text as Text exposing (Run(..))


people : List W.Someone
people =
    [ { id = "sam", name = "Sam", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }
    , { id = "kim", name = "Kim", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }
    , { id = "ann", name = "Ann", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }
    , { id = "annlee", name = "Ann Lee", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }
    ]


kinds : List W.ReactionKind
kinds =
    [ { reaction = "up", glyph = "👍", label = "Thumbs up" }
    , { reaction = "down", glyph = "👎", label = "Thumbs down" }
    , { reaction = "skull", glyph = "💀", label = "Skull" }
    ]


kim : Author
kim =
    Person { id = "kim", name = "Kim", role = Just "member" }


message : Int -> Author -> String -> Message
message n author body =
    { id = n, threadId = 7, kind = "text", author = author, body = body, replies = [], card = Nothing, images = [], at = 1000 * n, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


thread : W.Thread
thread =
    { id = 7, title = "Prompts", lastMessageMs = 0, lastMessageId = 3, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


{-| The thread open for Sam (an owner), with the people and reactions the
server gave.
-}
opened : List Message -> Page.Model
opened messages =
    let
        ( model, _ ) =
            Page.init Config.defaults (Route.Thread 7)
    in
    step (GotThread 0 (Ok { role = "owner", me = "sam", thread = thread, shortcuts = [], messages = messages, more = False, people = people, reactionKinds = kinds, docEvents = [], searchEvents = [], record = Nothing })) model


step : Msg -> Page.Model -> Page.Model
step msg model =
    let
        ( next, _, _ ) =
            Page.update msg model
    in
    next


incoming : String -> E.Value -> Msg
incoming kind payload =
    Incoming (E.object [ ( "type", E.string kind ), ( "payload", payload ) ])


typist : String -> String -> W.Typing
typist id name =
    { userId = id, name = name, typing = True }


at : Int -> Time.Posix
at =
    Time.millisToPosix


suite : Test
suite =
    describe "People to people"
        [ describe "tags"
            [ test "a role-holder's name after an @, any case, the longest name first" <|
                \_ ->
                    Expect.equal
                        [ Text.tagged people "@kim look"
                        , Text.tagged people "@ann lee and @ANN"
                        , Text.tagged people "(@Kim)"
                        , Text.tagged people "@kim @Kim"
                        ]
                        [ [ "kim" ], [ "annlee", "ann" ], [ "kim" ], [ "kim" ] ]
            , test "anything else after an @ is plain text" <|
                \_ ->
                    Expect.equal
                        (List.map (Text.tagged people) [ "@Kimx", "mail kim@example.com", "x@Ann", "@ nobody", "@zed", "@" ])
                        [ [], [], [], [], [], [] ]
            , test "a tag as written is a chip with the name now; inside code it stays words" <|
                \_ ->
                    Expect.equal
                        (Text.tokensWith [ ( "@kim", "Kim" ) ] "hey @kim, see `@kim` too")
                        [ Plain "hey ", Tag "Kim", Plain ", see ", Code "@kim", Plain " too" ]
            , test "the tag being typed at the end of the words" <|
                \_ ->
                    Expect.equal
                        (List.map Text.mentionQuery [ "hey @ka", "@", "a@b", "@ann l", "@kim\nnext", "no tag" ])
                        [ Just "ka", Just "", Nothing, Just "ann l", Nothing, Nothing ]
            ]
        , describe "asides"
            [ test "an aside is marked as one and its tag is a chip; a plain message is not" <|
                \_ ->
                    let
                        aside =
                            message 1 kim "@sam this prompt"
                    in
                    Page.view (opened [ { aside | aside = True, tags = [ { id = "sam", name = "Sam", written = "@sam" } ] }, message 2 kim "plain" ])
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ id "av-m-1" ] >> Query.has [ class "is-aside", text "Aside · not sent to the agent" ]
                            , Query.find [ id "av-m-1" ] >> Query.find [ class "av-tag" ] >> Query.has [ text "@Sam" ]
                            , Query.find [ id "av-m-2" ] >> Query.hasNot [ class "is-aside" ]
                            , Query.find [ id "av-m-2" ] >> Query.findAll [ class "av-aside" ] >> Query.count (Expect.equal 0)
                            ]
            , test "the composer says the agent will not see it once the words tag someone, in a line that is always there" <|
                \_ ->
                    let
                        warn model =
                            Page.view model |> Query.fromHtml |> Query.find [ id "av-aside-warn" ]
                    in
                    Expect.all
                        [ \_ -> warn (opened []) |> Query.hasNot [ class "is-on" ]
                        , \_ -> warn (opened [] |> step (DraftChanged (Just (Composer.Thread 7)) "@kim look")) |> Query.has [ class "is-on", text "the agent won't see this" ]
                        , \_ -> warn (opened [] |> step (DraftChanged (Just (Composer.Thread 7)) "@nobody look")) |> Query.hasNot [ class "is-on" ]
                        , \_ -> Page.view (opened []) |> Query.fromHtml |> Query.findAll [ class "av-foot-line" ] |> Query.count (Expect.equal 1)
                        ]
                        ()
            , test "typing @ offers the people but the reader, filtered as typed; a tap puts the name in" <|
                \_ ->
                    let
                        typed =
                            opened [] |> step (DraftChanged (Just (Composer.Thread 7)) "look @a")
                    in
                    Expect.all
                        [ \m -> Expect.equal (List.map .name (Page.mentionChoices m)) [ "Ann", "Ann Lee" ]
                        , \m -> Expect.equal (List.map .name (Page.mentionChoices (step (DraftChanged (Just (Composer.Thread 7)) "@") m))) [ "Kim", "Ann", "Ann Lee" ]
                        , \m -> Expect.equal (step (Mention { id = "annlee", name = "Ann Lee", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }) m).draft "look @Ann Lee "
                        , \m -> Expect.equal (Page.mentionChoices (step (Mention { id = "annlee", name = "Ann Lee", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }) m)) []
                        , \m -> Expect.equal (Page.mentionChoices (step MentionShut m)) []
                        , \m -> Page.view m |> Query.fromHtml |> Query.find [ id "av-mentions" ] |> Query.findAll [ class "av-mention" ] |> Query.count (Expect.equal 2)
                        ]
                        typed
            , test "while the picker is up, Enter puts the chosen name in (not a send), the arrows choose" <|
                \_ ->
                    let
                        typed =
                            opened [] |> step (DraftChanged (Just (Composer.Thread 7)) "@a")

                        key k =
                            Page.view typed
                                |> Query.fromHtml
                                |> Query.find [ id "av-input" ]
                                |> Event.simulate (Event.custom "keydown" (E.object [ ( "key", E.string k ) ]))
                    in
                    Expect.all
                        [ \_ -> key "Enter" |> Event.expect (Mention { id = "ann", name = "Ann", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing })
                        , \_ -> key "ArrowDown" |> Event.expect (MentionMove 1)
                        , \_ -> key "Escape" |> Event.expect MentionShut
                        ]
                        ()
            ]
        , describe "typing"
            [ test "who is typing, in words" <|
                \_ ->
                    Expect.equal
                        (List.map Page.typingWords [ [ "Kim" ], [ "Kim", "Ann" ], [ "a", "b", "c" ] ])
                        [ "Kim is typing", "Kim and Ann are typing", "Several people are typing" ]
            , test "the dots and the name show, and go when they send, when they stop and by themselves" <|
                \_ ->
                    let
                        line model =
                            Page.view model |> Query.fromHtml |> Query.find [ id "av-typing" ]

                        typing =
                            opened [] |> step (TypingSeen (typist "kim" "Kim") (at 1000))
                    in
                    Expect.all
                        [ \_ -> line typing |> Query.has [ class "is-on", text "Kim is typing" ]
                        , \_ -> line typing |> Query.findAll [ class "av-typing-dots" ] |> Query.count (Expect.equal 1)
                        , \_ ->
                            line (step (TypingSeen (typist "ann" "Ann") (at 2000)) typing)
                                |> Query.has [ text "Kim and Ann are typing" ]
                        , \_ -> Expect.equal (step (TypingTick (at 5500)) typing).typing [ { id = "kim", name = "Kim", until = 6000 } ]
                        , \_ -> Expect.equal (step (TypingTick (at 6001)) typing).typing []
                        , \_ ->
                            Expect.equal
                                (step (incoming "message" (messageJson 5 "kim" "done")) typing).typing
                                []
                        , \_ ->
                            Expect.equal
                                (step (incoming "typing" (E.object [ ( "user_id", E.string "kim" ), ( "name", E.string "Kim" ), ( "typing", E.bool False ) ])) typing).typing
                                []
                        , \_ -> line (opened []) |> Query.hasNot [ class "is-on" ]
                        ]
                        ()
            , test "the reader's typing is said at most once every 2.5 s, and never for words already sent" <|
                \_ ->
                    let
                        typed =
                            opened [] |> step (DraftChanged (Just (Composer.Thread 7)) "hi") |> step (TypedAt (at 10000))
                    in
                    Expect.equal
                        [ typed.typedAt
                        , (step (TypedAt (at 11000)) typed).typedAt
                        , (step (TypedAt (at 12600)) typed).typedAt
                        , (opened [] |> step (TypedAt (at 10000))).typedAt
                        ]
                        [ 10000, 10000, 12600, 0 ]
            , test "the reader's own typing (another tab) is never shown" <|
                \_ ->
                    Expect.equal
                        (opened [] |> step (incoming "typing" (E.object [ ( "user_id", E.string "sam" ), ( "name", E.string "Sam" ), ( "typing", E.bool True ) ]))).typing
                        []
            ]
        , describe "reactions"
            [ test "chips with their counts, the reader's own lit, who reacted in the tip" <|
                \_ ->
                    let
                        m =
                            message 1 kim "my dumb prompt"

                        reacted =
                            { m
                                | reactions =
                                    [ { reaction = "down", count = 2, by = [ { id = "sam", name = "Sam" }, { id = "kim", name = "Kim" } ] }
                                    , { reaction = "skull", count = 1, by = [ { id = "kim", name = "Kim" } ] }
                                    ]
                            }
                    in
                    Page.view (opened [ reacted ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-m-1" ]
                        |> Query.findAll [ class "av-react" ]
                        |> Expect.all
                            [ Query.count (Expect.equal 2)
                            , Query.first >> Query.has [ class "is-mine", text "👎", text "2", attribute (Html.Attributes.attribute "data-tip" "Thumbs down: You, Kim") ]
                            , Query.index 1 >> Query.hasNot [ class "is-mine" ]
                            ]
            , test "no reactions: no chips, and the message is its words alone" <|
                \_ ->
                    Page.view (opened [ message 1 kim "words" ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-m-1" ]
                        |> Query.findAll [ class "av-reacts" ]
                        |> Query.count (Expect.equal 0)
            , test "the control opens the set over the composer, the message outlined; a choice sends and closes" <|
                \_ ->
                    let
                        picking =
                            opened [ message 1 kim "words" ] |> step (OpenReactions 1)
                    in
                    Expect.all
                        [ \m -> Page.view m |> Query.fromHtml |> Query.find [ id "av-react-pick" ] |> Query.findAll [ class "av-react-choice" ] |> Query.count (Expect.equal 3)
                        , \m -> Page.view m |> Query.fromHtml |> Query.has [ class "av-react-scrim" ]
                        , \m -> Page.view m |> Query.fromHtml |> Query.find [ class "is-picked" ] |> Query.has [ id "av-m-1" ]
                        , \m -> Expect.equal (step (React 1 "up") m).reacting Nothing
                        , \m -> Expect.equal (step CloseReactions m).reacting Nothing
                        , \m -> Expect.equal (step Escape m).reacting Nothing
                        , \m -> Expect.equal (step (OpenReactions 1) m).reacting Nothing
                        ]
                        picking
            , test "a reaction from anyone lands on its message live" <|
                \_ ->
                    let
                        landed =
                            opened [ message 1 kim "words" ]
                                |> step
                                    (incoming "reactions"
                                        (E.object
                                            [ ( "message_id", E.int 1 )
                                            , ( "reactions"
                                              , E.list identity
                                                    [ E.object [ ( "reaction", E.string "up" ), ( "count", E.int 1 ), ( "by", E.list identity [ E.object [ ( "id", E.string "kim" ), ( "name", E.string "Kim" ) ] ] ) ] ]
                                              )
                                            ]
                                        )
                                    )
                    in
                    Page.view landed
                        |> Query.fromHtml
                        |> Query.find [ id "av-m-1" ]
                        |> Query.find [ class "av-react" ]
                        |> Query.has [ text "👍", text "1" ]
            , test "a server that names no reactions draws no control" <|
                \_ ->
                    let
                        ( model, _ ) =
                            Page.init Config.defaults (Route.Thread 7)
                    in
                    step (GotThread 0 (Ok { role = "owner", me = "sam", thread = thread, shortcuts = [], messages = [ message 1 kim "w" ], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing })) model
                        |> Page.view
                        |> Query.fromHtml
                        |> Query.findAll [ class "av-react-add" ]
                        |> Query.count (Expect.equal 0)
            ]
        ]


messageJson : Int -> String -> String -> E.Value
messageJson n authorId body =
    E.object
        [ ( "id", E.int n )
        , ( "thread_id", E.int 7 )
        , ( "kind", E.string "text" )
        , ( "author", E.object [ ( "kind", E.string "user" ), ( "id", E.string authorId ), ( "name", E.string "Kim" ) ] )
        , ( "body", E.string body )
        , ( "at_ms", E.int (n * 1000) )
        ]
