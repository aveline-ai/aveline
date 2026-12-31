module RefsTest exposing (suite)

{-| Thread references and names (docs/client.md, "Thread references and
names"): `#12` in a message's words, resolved by the server, drawn as a
chip with the thread's title now, a link to it; the composer's `#`
picker (the same picker as `@`): the threads filtered as typed, archived
last, the arrows, Enter, Tab and Escape; the picker floats inside the
words' box; and the pencil beside the title.
-}

import Expect
import Html.Attributes
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, containing, id, tag, text)
import Workspace.Api as W exposing (Author(..), Message)
import Workspace.Composer as Composer
import Workspace.Config as Config
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route
import Workspace.Text as Text exposing (Run(..))


ann : Author
ann =
    Person { id = "ann", name = "Ann", role = Just "owner" }


message : Int -> String -> List W.ThreadRef -> Message
message n body refs =
    { id = n, threadId = 7, kind = "text", author = ann, body = body, replies = [], card = Nothing, images = [], at = 1000 * n, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = refs, handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


thread : Int -> String -> Int -> Bool -> W.Thread
thread n title at archived =
    { id = n, title = title, lastMessageMs = at, lastMessageId = n, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = archived, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


listing : List W.Thread -> W.Listing
listing threads =
    { role = "owner", me = "ann", shortcuts = [], records = [], threads = threads, more = Nothing, people = [ { id = "ann", name = "Ann", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }, { id = "bo", name = "Bo", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing } ] }


{-| Thread 7 open for Ann, the list holding the open threads, and the
`#` picker's read (open and archived) answered.
-}
opened : List Message -> Page.Model
opened messages =
    let
        ( model, _ ) =
            Page.init Config.defaults (Route.Thread 7)

        open =
            [ thread 7 "here" 9000 False, thread 12 "upload-retry-button" 8000 False, thread 15 "dark-mode-contrast" 7000 False ]
    in
    model
        |> step (GotThread 0 (Ok { role = "owner", me = "ann", thread = thread 7 "here" 9000 False, shortcuts = [], messages = messages, more = False, people = [ { id = "ann", name = "Ann", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }, { id = "bo", name = "Bo", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing } ], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }))
        |> step (GotListing 0 (Ok (listing open)))
        |> step (DraftChanged (Just (Composer.Thread 7)) "#")
        |> step (GotRefThreads (Ok (listing (open ++ [ thread 21 "old-upload-test" 9500 True, thread 3 "Upload sound" 100 False ]))))
        |> step (DraftChanged (Just (Composer.Thread 7)) "")


step : Msg -> Page.Model -> Page.Model
step msg model =
    let
        ( next, _, _ ) =
            Page.update msg model
    in
    next


titles : Page.Model -> List String
titles model =
    List.map .title (Page.refChoices model)


suite : Test
suite =
    describe "Thread references and names"
        [ describe "the words"
            [ test "a reference the server resolved is a chip with its title; the rest stays words" <|
                \_ ->
                    Expect.equal
                        (Text.tokensMarked { tags = [], links = [], refs = [ ( 12, "upload-retry-button" ) ] } "see #12, not #13 or a#12 or #12b or #012")
                        [ Plain "see ", Ref 12 "upload-retry-button", Plain ", not #13 or a#12 or #12b or #012" ]
            , test "at the start, after punctuation and a line break; never inside code or a link" <|
                \_ ->
                    Expect.equal
                        (Text.tokensMarked { tags = [], links = [], refs = [ ( 3, "t" ) ] } "#3 (#3)\n#3. `#3` https://x.y/#3")
                        [ Ref 3 "t", Plain " (", Ref 3 "t", Plain ")\n", Ref 3 "t", Plain ". ", Code "#3", Plain " ", Link "https://x.y/#3" ]
            , test "a # right after a reference's digits is not one" <|
                \_ ->
                    Expect.equal
                        (Text.tokensMarked { tags = [], links = [], refs = [ ( 3, "a" ), ( 4, "b" ) ] } "#3#4")
                        [ Ref 3 "a", Plain "#4" ]
            , test "with a tag in the same words, both are chips" <|
                \_ ->
                    Expect.equal
                        (Text.tokensMarked { tags = [ ( "@bo", "Bo" ) ], links = [], refs = [ ( 3, "t" ) ] } "@bo see #3")
                        [ Tag "Bo", Plain " see ", Ref 3 "t" ]
            , test "the picker's query: the later of @ and #, at a word's start" <|
                \_ ->
                    Expect.equal
                        (List.map Text.pickQuery [ "@kim #ne", "#ne @k", "a#1", "(#ne", "#", "#a\nb" ])
                        [ Just ( '#', "ne" ), Just ( '@', "k" ), Nothing, Just ( '#', "ne" ), Just ( '#', "" ), Nothing ]
            ]
        , describe "a message"
            [ test "its reference is a link to the thread, the title its words and its tip" <|
                \_ ->
                    Page.view (opened [ message 1 "look at #15" [ { id = 15, title = "dark-mode-contrast" } ] ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-m-1" ]
                        |> Query.find [ class "av-ref" ]
                        |> Query.has
                            [ tag "a"
                            , attribute (Html.Attributes.href "/workspace/t/15")
                            , attribute (Html.Attributes.attribute "data-tip" "dark-mode-contrast")
                            , text "#dark-mode-contrast"
                            ]
            , test "a thread that does not exist (the server resolved none) is words" <|
                \_ ->
                    Page.view (opened [ message 1 "look at #99" [] ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-m-1" ]
                        |> Expect.all
                            [ Query.findAll [ class "av-ref" ] >> Query.count (Expect.equal 0)
                            , Query.has [ text "look at #99" ]
                            ]
            , test "renamed live, the chip says the new title" <|
                \_ ->
                    opened [ message 1 "look at #12" [ { id = 12, title = "upload-retry-button" } ] ]
                        |> step (Incoming (E.object [ ( "type", E.string "activity" ), ( "payload", E.object [ ( "thread_id", E.int 12 ), ( "kind", E.string "thread" ), ( "title", E.string "Uploads" ) ] ) ]))
                        |> Page.view
                        |> Query.fromHtml
                        |> Query.find [ class "av-ref" ]
                        |> Query.has [ text "#Uploads" ]
            , test "an archived thread's reference is a chip like any" <|
                \_ ->
                    Page.view (opened [ message 1 "#21" [ { id = 21, title = "old-upload-test" } ] ])
                        |> Query.fromHtml
                        |> Query.find [ class "av-ref" ]
                        |> Query.has [ text "#old-upload-test" ]
            , test "a reference in an aside: still an aside, the chip drawn" <|
                \_ ->
                    let
                        m =
                            message 1 "@bo #12" [ { id = 12, title = "upload-retry-button" } ]
                    in
                    Page.view (opened [ { m | aside = True, tags = [ { id = "bo", name = "Bo", written = "@bo" } ] } ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-m-1" ]
                        |> Expect.all
                            [ Query.has [ class "is-aside" ]
                            , Query.find [ class "av-ref" ] >> Query.has [ text "#upload-retry-button" ]
                            , Query.find [ class "av-tag" ] >> Query.has [ text "@Bo" ]
                            ]
            ]
        , describe "the # picker"
            [ test "the threads but this one, filtered as typed (any case, a hyphen as a space), the archived last" <|
                \_ ->
                    Expect.all
                        [ \m -> Expect.equal (titles (step (DraftChanged (Just (Composer.Thread 7)) "see #upload") m)) [ "upload-retry-button", "Upload sound", "old-upload-test" ]
                        , \m -> Expect.equal (titles (step (DraftChanged (Just (Composer.Thread 7)) "#UPLOAD RETRY") m)) [ "upload-retry-button" ]
                        , \m -> Expect.equal (titles (step (DraftChanged (Just (Composer.Thread 7)) "#") m)) [ "upload-retry-button", "dark-mode-contrast", "Upload sound", "old-upload-test" ]
                        , \m -> Expect.equal (titles (step (DraftChanged (Just (Composer.Thread 7)) "#her") m)) []
                        , \m -> Expect.equal (titles (step (DraftChanged (Just (Composer.Thread 7)) "#zzz") m)) []
                        , \m -> Expect.equal (titles (step (DraftChanged (Just (Composer.Thread 7)) "a#upload") m)) []
                        ]
                        (opened [])
            , test "an id: those it starts; typed in full it is a reference already, nothing offered" <|
                \_ ->
                    Expect.all
                        [ \m -> Expect.equal (titles (step (DraftChanged (Just (Composer.Thread 7)) "#1") m)) [ "upload-retry-button", "dark-mode-contrast" ]
                        , \m -> Expect.equal (titles (step (DraftChanged (Just (Composer.Thread 7)) "#12") m)) []
                        ]
                        (opened [])
            , test "a choice puts #<id> in; Escape puts the picker away" <|
                \_ ->
                    let
                        typed =
                            opened [] |> step (DraftChanged (Just (Composer.Thread 7)) "look at #dark")
                    in
                    Expect.all
                        [ \m -> Expect.equal (step (Refer (thread 15 "dark-mode-contrast" 7000 False)) m).draft "look at #15 "
                        , \m -> Expect.equal (titles (step (Refer (thread 15 "dark-mode-contrast" 7000 False)) m)) []
                        , \m -> Expect.equal (titles (step MentionShut m)) []
                        , \m -> Expect.equal (Page.mentionChoices m) []
                        ]
                        typed
            , test "the keys: Enter and Tab put the chosen one in (not a send), the arrows choose, Escape hides" <|
                \_ ->
                    let
                        typed =
                            opened [] |> step (DraftChanged (Just (Composer.Thread 7)) "#upload")

                        key k =
                            Page.view typed
                                |> Query.fromHtml
                                |> Query.find [ id "av-input" ]
                                |> Event.simulate (Event.custom "keydown" (E.object [ ( "key", E.string k ) ]))
                    in
                    Expect.all
                        [ \_ -> key "Enter" |> Event.expect (Refer (thread 12 "upload-retry-button" 8000 False))
                        , \_ -> key "Tab" |> Event.expect (Refer (thread 12 "upload-retry-button" 8000 False))
                        , \_ -> key "ArrowDown" |> Event.expect (MentionMove 1)
                        , \_ -> key "ArrowUp" |> Event.expect (MentionMove -1)
                        , \_ -> key "Escape" |> Event.expect MentionShut
                        , \_ -> step (MentionMove 1) typed |> Page.view |> Query.fromHtml |> Query.find [ class "av-mention", class "is-at" ] |> Query.has [ text "Upload sound" ]
                        ]
                        ()
            , test "the picker is one: it floats inside the words' box, an archived thread marked" <|
                \_ ->
                    let
                        box model =
                            Page.view model |> Query.fromHtml |> Query.find [ class "av-input-box" ]
                    in
                    Expect.all
                        [ \m -> box (step (DraftChanged (Just (Composer.Thread 7)) "#old") m) |> Query.find [ id "av-mentions" ] |> Query.has [ class "is-threads", text "old-upload-test", text "Archived" ]
                        , \m -> box (step (DraftChanged (Just (Composer.Thread 7)) "@b") m) |> Query.find [ id "av-mentions" ] |> Query.has [ text "Bo" ]
                        , \m -> box (step (DraftChanged (Just (Composer.Thread 7)) "@b") m) |> Query.find [ id "av-mentions" ] |> Query.hasNot [ class "is-threads" ]
                        , \m -> Page.view (step (DraftChanged (Just (Composer.Thread 7)) "#old") m) |> Query.fromHtml |> Query.findAll [ id "av-mentions" ] |> Query.count (Expect.equal 1)
                        ]
                        (opened [])
            ]
        , describe "the name"
            [ test "a pencil beside the title opens it for editing; Escape puts it back" <|
                \_ ->
                    let
                        model =
                            opened []

                        head m =
                            Page.view m |> Query.fromHtml |> Query.find [ class "av-head" ]
                    in
                    Expect.all
                        [ \_ -> head model |> Query.find [ id "av-rename-open" ] |> Query.has [ attribute (Html.Attributes.attribute "data-tip" "Rename") ]
                        , \_ -> head model |> Query.find [ id "av-rename-open" ] |> Event.simulate Event.click |> Event.expect StartRename
                        , \_ -> head (step StartRename model) |> Query.find [ id "av-rename" ] |> Query.has [ attribute (Html.Attributes.value "here") ]
                        , \_ -> head (step StartRename model |> step Escape) |> Query.has [ containing [ id "av-rename-open" ] ]
                        ]
                        ()
            ]
        ]
