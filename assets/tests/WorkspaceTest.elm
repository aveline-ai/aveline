module WorkspaceTest exposing (suite)

{-| The Workspace's page: its words drawn as text (mono
and links tokenised, never HTML), its rows, the chips over the composer,
the release card per role and state, the optimistic send and its retry,
and the pinning that decides the "new messages" pill.
-}

import Expect
import Html
import Html.Attributes
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Time
import Workspace.Api as W exposing (Author(..), Message)
import Workspace.Camera as Camera
import Workspace.Composer as Composer
import Workspace.Config as Config exposing (Config)
import Workspace.Http as Api
import Workspace.Page as Page exposing (Msg(..), Row(..))
import Workspace.Releases as R
import Workspace.Route as Route
import Workspace.Text as Text exposing (Run(..))
import Workspace.ThreadList as TL
import Workspace.Viewer as Viewer


{-| The host's config as a host would pass it: the default addresses, and
the owner's name for a member's "Waiting for ...".
-}
config : Config
config =
    let
        d =
            Config.defaults
    in
    { d | csrf = "tok", ownerName = Just "Sam" }


thread : W.Thread
thread =
    { id = 7, title = "The level sheet", lastMessageMs = 0, lastMessageId = 3, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }


message : Int -> Author -> String -> Message
message n author body =
    { id = n, threadId = 7, kind = "text", author = author, body = body, replies = [], card = Nothing, images = [], at = 1000 * n, clientRef = Nothing, aside = False, tags = [], reactions = [], refs = [], handoverRef = Nothing, links = [], form = Nothing, answersTo = Nothing, grid = Nothing, review = Nothing, archive = Nothing, archiveTap = Nothing }


asking : List String -> Message
asking replies =
    let
        m =
            message 1 (Agent W.deployer) "Look?"
    in
    { m | replies = replies }


answerRow : Message
answerRow =
    let
        m =
            message 3 sam "Ship it"
    in
    { m | kind = "answer" }


sam : Author
sam =
    Person { id = "sam", name = "Sam", role = Just "owner" }


card : String -> Message
card state =
    { id = 9
    , threadId = 7
    , kind = "approval"
    , author = Agent W.deployer
    , body = "Two fixes."
    , replies = []
    , card = Just { title = "Ship v538", ref = "deploy-v538", state = state, answeredBy = Just "Sam", answeredAt = Just 5000, withdrawnAt = Just 6000, deploy = False, liveIn = Nothing }
    , images = []
    , at = 9000
    , clientRef = Nothing
    , aside = False
    , tags = []
    , reactions = []
    , refs = []
    , handoverRef = Nothing
    , links = []
    , form = Nothing
    , answersTo = Nothing
    , grid = Nothing
    , review = Nothing
    , archive = Nothing
    , archiveTap = Nothing
    }


deployRef : String
deployRef =
    "deploy-" ++ String.repeat 20 "a1"


{-| An approved deploy's card, live in a version or not yet.
-}
deployCard : Maybe String -> Message
deployCard =
    deployCardIn "approved"


deployCardIn : String -> Maybe String -> Message
deployCardIn state liveIn =
    let
        base =
            card state
    in
    { base | card = Maybe.map (\c -> { c | ref = deployRef, deploy = True, liveIn = liveIn }) base.card }


{-| The Workspace's people as the server gives them: Sam (the reader in
`opened`), Kim and Ann Lee.
-}
people : List W.Someone
people =
    [ { id = "sam", name = "Sam", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }, { id = "kim", name = "Kim", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing }, { id = "ann", name = "Ann Lee", photo = Nothing, zone = Nothing, role = "member", joinedAt = 0, invitedBy = Nothing } ]


{-| The reactions as the server defines them (a test's copy; the one
definition is the server's `Workspace.Rules.reactions/0`).
-}
kinds : List W.ReactionKind
kinds =
    [ { reaction = "up", glyph = "👍", label = "Thumbs up" }
    , { reaction = "down", glyph = "👎", label = "Thumbs down" }
    , { reaction = "skull", glyph = "💀", label = "Skull" }
    ]


opened : String -> List Message -> Page.Model
opened role messages =
    let
        ( model, _ ) =
            Page.init config (Route.Thread 7)

        ( landed, _, _ ) =
            Page.update
                (GotThread 0
                    (Ok
                        { role = role
                        , me = "sam"
                        , thread = thread
                        , shortcuts = [ { label = "Status?", action = "send" }, { label = "New nit", action = "attach" } ]
                        , messages = messages
                        , more = False
                        , people = people
                        , reactionKinds = kinds
                        , docEvents = []
                        , searchEvents = []
                        , record = Nothing
                        }
                    )
                )
                model
    in
    landed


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


agentJson : Int -> String -> E.Value
agentJson n body =
    E.object
        [ ( "id", E.int n )
        , ( "thread_id", E.int 7 )
        , ( "kind", E.string "text" )
        , ( "author", E.object [ ( "kind", E.string "agent" ) ] )
        , ( "body", E.string body )
        , ( "replies", E.list E.string [] )
        , ( "card", E.null )
        , ( "images", E.list E.string [] )
        , ( "at_ms", E.int (n * 1000) )
        ]


{-| The list with the camera's new thread open, as `Page.compose` leaves it
but for the screenshot (a File cannot be made outside a browser; the smoke
attaches a real one).
-}
camera : String -> Page.Model
camera line =
    Page.init config Route.Inbox
        |> Tuple.first
        |> (\m -> { m | composing = True, context = Just line })


cameraSuite : Test
cameraSuite =
    let
        at path =
            { path = path, width = 390, height = 844, scheme = "dark" }
    in
    describe "the bar's camera"
        [ test "where it was taken, as one line" <|
            \_ ->
                Camera.contextLine [ "board: midnight" ] (at "/games/123456")
                    |> Expect.equal "Page: /games/123456 · 390×844 · dark · board: midnight"
        , test "never a query or a fragment" <|
            \_ ->
                Camera.contextLine [] (at "/puzzle/9?s=story#x")
                    |> Expect.equal "Page: /puzzle/9 · 390×844 · dark"
        , test "a sign-in link's token is left out" <|
            \_ -> Camera.cleanPath "/login/SFMyNTY.abc" |> Expect.equal "/login/…"
        , test "an unreadable path is the root" <|
            \_ -> Camera.cleanPath "javascript:x" |> Expect.equal "/"
        , test "an answer without a screenshot opens nothing, and says why" <|
            \_ ->
                [ "empty", "refused", "unfocused", "file", "timeout", "unsupported" ]
                    |> List.map
                        (\reason ->
                            Camera.decode [ "board: midnight" ]
                                (E.object [ ( "path", E.string "/map" ), ( "width", E.int 320 ), ( "height", E.int 568 ), ( "scheme", E.string "light" ), ( "file", E.null ), ( "reason", E.string reason ) ])
                        )
                    |> Expect.equal
                        [ Camera.NoScreenshot "Copy a screenshot first"
                        , Camera.NoScreenshot "Allow clipboard access"
                        , Camera.NoScreenshot "Tap the camera again"
                        , Camera.NoScreenshot "Copy the picture, not the file"
                        , Camera.NoScreenshot "Copy a screenshot first"
                        , Camera.NoScreenshot "Copy a screenshot first"
                        ]
        , test "an answer that is not one opens nothing" <|
            \_ -> Camera.decode [ "board: midnight" ] (E.string "nonsense") |> Expect.equal (Camera.NoScreenshot "Copy a screenshot first")
        , test "the new thread's composer shows the line over the box" <|
            \_ ->
                camera "Page: /map · 320×568 · light · board: midnight"
                    |> Page.view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ id "av-context" ] >> Query.has [ text "Page: /map · 320×568 · light · board: midnight" ]
                        , Query.has [ id "av-input" ]
                        , Query.has [ text "New thread" ]
                        ]
        , test "the line goes under the words; alone when there are none" <|
            \_ ->
                ( Page.outgoing "  The dice overlap  " (Just "Page: /x"), Page.outgoing "" (Just "Page: /x"), Page.outgoing "hi" Nothing )
                    |> Expect.equal ( "The dice overlap\n\nPage: /x", "Page: /x", "hi" )
        , test "Back throws the new thread away: the words, the images and the line" <|
            \_ ->
                camera "Page: /x"
                    |> step (DraftChanged (Just Composer.New) "half a thought")
                    |> step Back
                    |> (\m -> ( m.context, m.draft, m.attachments == [] ))
                    |> Expect.equal ( Nothing, "", True )
        , test "the × leaves the line out" <|
            \_ -> camera "Page: /x" |> step DropContext |> .context |> Expect.equal Nothing
        ]


{-| A thread of four images: two on the agent's message, one on a card,
one on a person's message.
-}
gallery : Page.Model
gallery =
    let
        still n =
            { id = n, url = "/papi/workspace/files/" ++ String.fromInt n, width = 1600, height = 900 }

        first =
            message 4 (Agent W.deployer) "Two options\nand more"
                |> (\m -> { m | images = [ still 11, still 12 ] })

        shipCard =
            card "pending" |> (\m -> { m | images = [ still 21 ] })

        mine =
            message 10 sam "" |> (\m -> { m | images = [ still 31 ] })
    in
    opened "owner" [ first, shipCard, mine ]


viewerOf : Page.Model -> Query.Single Msg
viewerOf model =
    Page.view model |> Query.fromHtml |> Query.find [ id "av-viewer-root" ]


viewerSuite : Test
viewerSuite =
    describe "the viewer"
        [ test "a press on a thumbnail opens that image, counted across the thread's messages" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Page.view gallery
                            |> Query.fromHtml
                            |> Query.find [ id "av-thumb-12" ]
                            |> Event.simulate Event.click
                            |> Event.expect (OpenImage 12)
                    , \_ -> viewerOf (step (OpenImage 12) gallery) |> Query.find [ id "av-viewer-count" ] |> Query.has [ text "2 / 4" ]
                    , \_ -> viewerOf (step (OpenImage 11) gallery) |> Query.find [ id "av-viewer-count" ] |> Query.has [ text "1 / 4" ]
                    , \_ ->
                        -- who and when, and the message's first line
                        viewerOf (step (OpenImage 12) gallery)
                            |> Query.find [ class "av-viewer-caption" ]
                            |> Query.has [ text "The deployer · ", text "Two options" ]
                    , \_ ->
                        -- the open image is the stage's, its stored size laid out
                        viewerOf (step (OpenImage 12) gallery)
                            |> Query.find [ tag "av-zoom" ]
                            |> Query.has [ Test.Html.Selector.attribute (Html.Attributes.attribute "data-w" "1600"), Test.Html.Selector.attribute (Html.Attributes.attribute "data-h" "900") ]
                    , \_ ->
                        -- the original, in a new tab
                        viewerOf (step (OpenImage 12) gallery)
                            |> Query.find [ id "av-viewer-orig" ]
                            |> Query.has [ Test.Html.Selector.attribute (Html.Attributes.href "/papi/workspace/files/12"), Test.Html.Selector.attribute (Html.Attributes.target "_blank") ]
                    , \_ ->
                        -- an id that is not in the thread opens nothing
                        Page.view (step (OpenImage 99) gallery) |> Query.fromHtml |> Query.hasNot [ id "av-viewer-root" ]
                    ]
                    ()
        , test "next crosses into the next message, a card's images included, and stops at the end" <|
            \_ ->
                let
                    at model =
                        viewerOf model |> Query.find [ id "av-viewer-count" ]

                    third =
                        gallery |> step (OpenImage 12) |> step (ViewerStep 1 Nothing)

                    last =
                        third |> step (ViewerStep 1 Nothing)
                in
                Expect.all
                    [ \_ -> at third |> Query.has [ text "3 / 4" ]
                    , \_ -> viewerOf third |> Query.find [ class "av-viewer-words" ] |> Query.has [ text "Ship v538" ]
                    , \_ -> at last |> Query.has [ text "4 / 4" ]
                    , \_ -> at (step (ViewerStep 1 Nothing) last) |> Query.has [ text "4 / 4" ]
                    , \_ -> viewerOf last |> Query.find [ id "av-viewer-next" ] |> Query.has [ Test.Html.Selector.disabled True ]
                    , \_ -> viewerOf last |> Query.find [ id "av-viewer-prev" ] |> Query.has [ Test.Html.Selector.disabled False ]
                    , \_ -> viewerOf last |> Query.find [ class "av-viewer-who" ] |> Query.has [ text "You · " ]
                    ]
                    ()
        , test "previous stops at the first, its arrow disabled" <|
            \_ ->
                let
                    first =
                        gallery |> step (OpenImage 12) |> step (ViewerStep -1 Nothing)
                in
                Expect.all
                    [ \_ -> viewerOf first |> Query.find [ id "av-viewer-count" ] |> Query.has [ text "1 / 4" ]
                    , \_ -> viewerOf (step (ViewerStep -1 Nothing) first) |> Query.find [ id "av-viewer-count" ] |> Query.has [ text "1 / 4" ]
                    , \_ -> viewerOf first |> Query.find [ id "av-viewer-prev" ] |> Query.has [ Test.Html.Selector.disabled True ]
                    , \_ -> viewerOf first |> Query.find [ id "av-viewer-next" ] |> Event.simulate Event.click |> Event.expect (ViewerStep 1 (Just "av-viewer-next"))
                    , \_ ->
                        -- a swipe from the stage
                        viewerOf first
                            |> Query.find [ tag "av-zoom" ]
                            |> Event.simulate (Event.custom "viewerswipe" (E.object [ ( "detail", E.int 1 ) ]))
                            |> Event.expect (ViewerStep 1 Nothing)
                    ]
                    ()
        , test "Escape, the X and a press on the ground close it; a press on the image does not" <|
            \_ ->
                let
                    open =
                        step (OpenImage 12) gallery

                    gone model =
                        Page.view model |> Query.fromHtml |> Query.hasNot [ id "av-viewer-root" ]

                    pressOn dataset =
                        E.object [ ( "target", E.object [ ( "dataset", dataset ) ] ) ]
                in
                Expect.all
                    [ \_ -> gone (step Escape open)
                    , \_ -> gone (step CloseImage open)
                    , \_ -> viewerOf open |> Query.find [ id "av-viewer-x" ] |> Event.simulate Event.click |> Event.expect CloseImage
                    , \_ ->
                        viewerOf open
                            |> Event.simulate (Event.custom "click" (pressOn (E.object [ ( "close", E.string "1" ) ])))
                            |> Event.expect CloseImage
                    , \_ ->
                        viewerOf open
                            |> Event.simulate (Event.custom "click" (pressOn (E.object [])))
                            |> Event.toResult
                            |> Expect.err
                    , \_ ->
                        -- Back closed it (`workspace.js` says so)
                        gone (step (incoming "viewer-back" (E.object [])) open)
                    ]
                    ()
        , test "a refetch that drops the open image closes the viewer; no key reopens it" <|
            \_ ->
                let
                    newest =
                        message 10 sam "" |> (\m -> { m | images = [ { id = 31, url = "/papi/workspace/files/31", width = 1600, height = 900 } ] })

                    -- the socket's "joined" asks the thread again: only the
                    -- newest page comes back, without the open image's
                    refetched =
                        gallery
                            |> step (OpenImage 12)
                            |> step
                                (GotThread 0
                                    (Ok { role = "owner", me = "sam", thread = thread, shortcuts = [], messages = [ newest ], more = True, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing })
                                )

                    gone model =
                        Page.view model |> Query.fromHtml |> Query.hasNot [ id "av-viewer-root" ]
                in
                Expect.all
                    [ \_ -> gone refetched
                    , \_ -> gone (step (ViewerStep 1 Nothing) refetched)
                    , \_ -> gone (step (ViewerStep 1 (Just "av-input")) refetched)
                    , \_ -> refetched |> step StartRename |> Page.view |> Query.fromHtml |> Query.has [ id "av-rename" ]
                    , \_ ->
                        -- Escape is the rename's again
                        refetched
                            |> step StartRename
                            |> step Escape
                            |> Page.view
                            |> Query.fromHtml
                            |> Query.findAll [ id "av-rename" ]
                            |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "a failed image says so quietly, and the arrows still move" <|
            \_ ->
                let
                    failed =
                        gallery |> step (OpenImage 12) |> step (ViewerFailed 12)
                in
                Expect.all
                    [ \_ -> viewerOf failed |> Query.find [ class "av-viewer-failed" ] |> Query.has [ text "This image didn't load." ]
                    , \_ -> viewerOf failed |> Query.findAll [ class "av-viewer-img" ] |> Query.count (Expect.equal 0)
                    , \_ -> viewerOf (step (ViewerStep 1 Nothing) failed) |> Query.find [ id "av-viewer-count" ] |> Query.has [ text "3 / 4" ]
                    , \_ -> viewerOf (step (ViewerLoaded 12) (step (OpenImage 12) gallery)) |> Query.find [ tag "av-zoom" ] |> Query.has [ class "is-loaded" ]
                    ]
                    ()
        , test "only the open image and its neighbours load" <|
            \_ ->
                viewerOf (step (OpenImage 12) gallery)
                    |> Query.findAll [ tag "img" ]
                    |> Query.count (Expect.equal 3)
        , test "Tab goes round the viewer's controls, never out of it" <|
            \_ ->
                let
                    ids =
                        Viewer.controls 0 4
                in
                Expect.all
                    [ \_ -> ids |> Expect.equal [ "av-viewer-orig", "av-viewer-x", "av-viewer-next" ]
                    , \_ -> Viewer.controls 3 4 |> Expect.equal [ "av-viewer-orig", "av-viewer-x", "av-viewer-prev" ]
                    , \_ -> Viewer.tabTarget ids "av-viewer-next" False |> Expect.equal "av-viewer-orig"
                    , \_ -> Viewer.tabTarget ids "av-viewer-orig" True |> Expect.equal "av-viewer-next"
                    , \_ -> Viewer.tabTarget ids "av-viewer-orig" False |> Expect.equal "av-viewer-x"
                    , \_ -> Viewer.tabTarget ids "av-viewer-root" False |> Expect.equal "av-viewer-orig"
                    , \_ -> Viewer.tabTarget ids "av-viewer-root" True |> Expect.equal "av-viewer-next"
                    , \_ ->
                        viewerOf (step (OpenImage 11) gallery)
                            |> Event.simulate (Event.custom "keydown" (E.object [ ( "key", E.string "Tab" ), ( "shiftKey", E.bool False ), ( "target", E.object [ ( "id", E.string "av-viewer-next" ) ] ) ]))
                            |> Event.expect (ViewerFocus "av-viewer-orig")
                    ]
                    ()
        , test "the dialog is modal and labelled" <|
            \_ ->
                viewerOf (step (OpenImage 12) gallery)
                    |> Query.has
                        [ Test.Html.Selector.attribute (Html.Attributes.attribute "role" "dialog")
                        , Test.Html.Selector.attribute (Html.Attributes.attribute "aria-modal" "true")
                        , Test.Html.Selector.attribute (Html.Attributes.attribute "aria-label" "Images")
                        ]
        , test "a lone image keeps its own shape; a tall sheet is never narrower than 9:16" <|
            \_ ->
                let
                    sheet =
                        message 4 (Agent W.deployer) "" |> (\m -> { m | images = [ { id = 41, url = "/f/41", width = 390, height = 3000 } ] })
                in
                opened "owner" [ sheet ]
                    |> Page.view
                    |> Query.fromHtml
                    |> Query.find [ id "av-thumb-41" ]
                    |> Query.has [ Test.Html.Selector.style "aspect-ratio" "135 / 240" ]
        ]


suite : Test
suite =
    describe "The Workspace"
        [ cameraSuite
        , describe "words are text"
            [ test "backticks are mono, addresses are links, markup is words" <|
                \_ ->
                    Text.tokens "see `Ui.LevelSheet` at https://example.com/x. <b>hi</b>"
                        |> Expect.equal [ Plain "see ", Code "Ui.LevelSheet", Plain " at ", Link "https://example.com/x", Plain ". <b>hi</b>" ]
            , test "an unpaired backtick stays a backtick" <|
                \_ -> Text.tokens "a ` b" |> Expect.equal [ Plain "a ` b" ]
            , test "a javascript: address is never a link" <|
                \_ -> Text.tokens "javascript:alert(1)" |> Expect.equal [ Plain "javascript:alert(1)" ]
            , test "**words** are bold, as an agent writes them" <|
                \_ ->
                    Text.tokens "Games per day, from **Metrics growth**: see **this** and **that**"
                        |> Expect.equal [ Plain "Games per day, from ", Strong "Metrics growth", Plain ": see ", Strong "this", Plain " and ", Strong "that" ]
            , test "a ** with no partner, an empty pair, spaces inside or a line break stay as written" <|
                \_ ->
                    Expect.all
                        [ \_ -> Text.tokens "2 ** 8 is 256" |> Expect.equal [ Plain "2 ** 8 is 256" ]
                        , \_ -> Text.tokens "a **** b" |> Expect.equal [ Plain "a **** b" ]
                        , \_ -> Text.tokens "a ** b ** c" |> Expect.equal [ Plain "a ** b ** c" ]
                        , \_ -> Text.tokens "**a\nb**" |> Expect.equal [ Plain "**a\nb**" ]
                        ]
                        ()
            , test "code wins over bold, and bold is words, never markup" <|
                \_ ->
                    Expect.all
                        [ \_ -> Text.tokens "`**x**` **<b>y</b>**" |> Expect.equal [ Code "**x**", Plain " ", Strong "<b>y</b>" ]
                        , \_ ->
                            Html.div [] (Text.view "from **Metrics growth**:")
                                |> Query.fromHtml
                                |> Query.find [ tag "strong" ]
                                |> Query.has [ text "Metrics growth" ]
                        ]
                        ()
            ]
        , describe "rows"
            [ test "one author's messages close together are one group; answers are no row" <|
                \_ ->
                    Page.rows Time.utc 100000 "sam" [ message 1 (Agent W.deployer) "a", message 2 (Agent W.deployer) "b", answerRow ]
                        |> List.map
                            (\r ->
                                case r of
                                    Day _ ->
                                        "day"

                                    Group g ->
                                        "group" ++ String.fromInt (List.length g.messages)

                                    Quiet _ ->
                                        "quiet"

                                    CardRow _ ->
                                        "card"

                                    ArchiveRow _ _ ->
                                        "archive"

                                    Handover _ ->
                                        "handover"

                                    DocLine _ ->
                                        "doc"

                                    SearchRow _ ->
                                        "search"
                            )
                        |> Expect.equal [ "day", "group2" ]
            , test "a kind the page does not know draws its words as text" <|
                \_ ->
                    let
                        odd =
                            message 1 (Agent W.deployer) "A line of a kind from later."

                        ( model, _ ) =
                            Page.init config (Route.Thread 7)
                    in
                    step (GotThread 0 (Ok { role = "owner", me = "sam", thread = thread, shortcuts = [], messages = [ { odd | kind = "from-later" } ], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing })) model
                        |> Page.view
                        |> Query.fromHtml
                        |> Query.has [ text "A line of a kind from later." ]
            ]
        , describe "chips"
            [ test "the agent's newest replies take the row" <|
                \_ ->
                    opened "owner" [ asking [ "Yes", "Later" ] ]
                        |> Page.chips
                        |> Expect.equal ( True, [ { label = "Yes", action = "send" }, { label = "Later", action = "send" } ] )
            , test "a newer message sends them away: the shortcuts are back" <|
                \_ ->
                    opened "owner" [ asking [ "Yes" ], message 2 sam "ok" ]
                        |> Page.chips
                        |> Tuple.first
                        |> Expect.equal False
            , test "tapping a reply sends it and the chips go" <|
                \_ ->
                    opened "owner" [ asking [ "Yes" ] ]
                        |> step (PressedShortcut { label = "Yes", action = "send" })
                        |> (\m -> ( Page.chips m |> Tuple.first, List.map .text m.pending ))
                        |> Expect.equal ( False, [ "Yes" ] )
            ]
        , describe "the release card"
            [ test "the owner has Ship it and Not yet" <|
                \_ ->
                    Page.view (opened "owner" [ card "pending" ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9" ]
                        |> Query.has [ id "av-ship-9", id "av-hold-9" ]
            , test "a member waits, with no buttons" <|
                \_ ->
                    Page.view (opened "member" [ card "pending" ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9" ]
                        |> Expect.all
                            [ Query.has [ text "Waiting for Sam" ]
                            , Query.find [ class "av-card-foot" ] >> Query.findAll [ tag "button" ] >> Query.count (Expect.equal 0)
                            ]
            , test "answered, it is stamped with who and when, and has no buttons" <|
                \_ ->
                    Page.view (opened "owner" [ card "approved" ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9" ]
                        |> Expect.all
                            [ Query.has [ class "av-stamp", text "Approved by Sam" ]
                            , Query.find [ class "av-card-foot" ] >> Query.findAll [ tag "button" ] >> Query.count (Expect.equal 0)
                            , Query.hasNot [ text "Shipped" ]
                            , Query.hasNot [ text "Shipping" ]
                            ]
            , test "a deploy's card, approved, is shipping, not shipped" <|
                \_ ->
                    Page.view (opened "member" [ deployCard Nothing ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9" ]
                        |> Expect.all
                            [ Query.find [ class "av-stamp" ] >> Query.has [ class "is-shipping", text "Shipping · approved by Sam" ]
                            , Query.hasNot [ text "Live in" ]
                            , Query.hasNot [ text "Shipped" ]
                            ]
            , test "a deploy's card whose release is recorded is live in that version, a link to that release" <|
                \_ ->
                    Page.view (opened "owner" [ deployCard (Just "v553") ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9" ]
                        |> Expect.all
                            [ Query.find [ class "av-stamp" ] >> Query.has [ class "is-live", text "Live in v553", text " · approved by Sam", attribute (Html.Attributes.href "/workspace/releases?v=v553") ]
                            , Query.hasNot [ text "Shipping" ]
                            ]
            , test "a held deploy card is held: never shipping" <|
                \_ ->
                    Page.view (opened "owner" [ deployCardIn "declined" Nothing ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9" ]
                        |> Expect.all
                            [ Query.has [ class "av-stamp", text "Held by Sam" ]
                            , Query.hasNot [ class "is-shipping" ]
                            , Query.hasNot [ class "is-live" ]
                            ]
            , test "the release pushed on the channel turns the open card live at once" <|
                \_ ->
                    let
                        wentLive =
                            E.object
                                [ ( "id", E.int 9 )
                                , ( "thread_id", E.int 7 )
                                , ( "kind", E.string "approval" )
                                , ( "author", E.object [ ( "kind", E.string "agent" ) ] )
                                , ( "body", E.string "Two fixes." )
                                , ( "replies", E.list E.string [] )
                                , ( "card", E.object [ ( "title", E.string "Ship v553" ), ( "ref", E.string deployRef ), ( "state", E.string "approved" ), ( "answered_by", E.string "Sam" ), ( "answered_at_ms", E.int 5000 ), ( "withdrawn_at_ms", E.null ), ( "deploy", E.bool True ), ( "live_in", E.string "v553" ) ] )
                                , ( "images", E.list E.string [] )
                                , ( "at_ms", E.int 9000 )
                                ]
                    in
                    opened "owner" [ deployCard Nothing ]
                        |> step (incoming "card" wentLive)
                        |> Page.view
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9", class "av-card" ]
                        |> Query.find [ class "av-stamp" ]
                        |> Query.has [ class "is-live", text "Live in v553" ]
            , test "withdrawn, it is greyed with its stamp and has no buttons, for the owner too" <|
                \_ ->
                    Page.view (opened "owner" [ card "withdrawn" ])
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9" ]
                        |> Expect.all
                            [ Query.has [ class "is-withdrawn" ]
                            , Query.find [ class "av-stamp" ] >> Query.has [ class "is-withdrawn", text "Withdrawn · " ]
                            , Query.find [ class "av-card-foot" ] >> Query.findAll [ tag "button" ] >> Query.count (Expect.equal 0)
                            , Query.hasNot [ text "Waiting for Sam" ]
                            ]
            , test "a withdrawal pushed on the channel swaps the open card at once" <|
                \_ ->
                    let
                        withdrawn =
                            E.object
                                [ ( "id", E.int 9 )
                                , ( "thread_id", E.int 7 )
                                , ( "kind", E.string "approval" )
                                , ( "author", E.object [ ( "kind", E.string "agent" ) ] )
                                , ( "body", E.string "Two fixes." )
                                , ( "replies", E.list E.string [] )
                                , ( "card", E.object [ ( "title", E.string "Ship v538" ), ( "ref", E.string "deploy-v538" ), ( "state", E.string "withdrawn" ), ( "answered_by", E.null ), ( "answered_at_ms", E.null ), ( "withdrawn_at_ms", E.int 7000 ) ] )
                                , ( "images", E.list E.string [] )
                                , ( "at_ms", E.int 9000 )
                                ]
                    in
                    opened "owner" [ card "pending" ]
                        |> step (incoming "card" withdrawn)
                        |> Page.view
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9" ]
                        |> Expect.all
                            [ Query.has [ class "is-withdrawn" ]
                            , Query.find [ class "av-card-foot" ] >> Query.findAll [ tag "button" ] >> Query.count (Expect.equal 0)
                            ]
            , test "a second tap while the first is on its way does nothing" <|
                \_ ->
                    opened "owner" [ card "pending" ]
                        |> step (Answer 9 True)
                        |> step (Answer 9 False)
                        |> .answering
                        |> Expect.equal (Just 9)
            ]
        , describe "sending"
            [ test "a send is drawn at once, failed on an error, and again on retry" <|
                \_ ->
                    let
                        sent =
                            opened "owner" [] |> step (DraftChanged (Just (Composer.Thread 7)) "hello") |> step (Composed True)

                        ref =
                            sent.pending |> List.map .ref |> List.head |> Maybe.withDefault ""

                        failed =
                            sent |> step (Sent ref (Err Api.NetworkError))
                    in
                    Expect.all
                        [ \_ -> Expect.equal [ ( "hello", False ) ] (List.map (\p -> ( p.text, p.failed )) sent.pending)
                        , \_ -> Expect.equal "" sent.draft
                        , \_ -> Expect.equal [ True ] (List.map .failed failed.pending)
                        , \_ -> Expect.equal [ False ] (List.map .failed (step (Retry ref) failed).pending)
                        ]
                        ()
            , test "a send the server is too busy to read goes again by itself three times, then says so with Retry" <|
                \_ ->
                    let
                        sent =
                            opened "owner" [] |> step (DraftChanged (Just (Composer.Thread 7)) "a picture") |> step (Composed True)

                        ref =
                            sent.pending |> List.map .ref |> List.head |> Maybe.withDefault ""

                        busy =
                            Sent ref (Err (Api.ApiError { code = "upload_busy", message = "One upload at a time. Try again in a moment." }))

                        state m =
                            List.map (\p -> ( p.failed, p.tries )) m.pending

                        thrice =
                            sent |> step busy |> step (Resend ref) |> step busy |> step (Resend ref) |> step busy |> step (Resend ref)

                        fourth =
                            thrice |> step busy
                    in
                    Expect.all
                        [ \_ -> Expect.equal [ ( False, 1 ) ] (state (step busy sent))
                        , \_ -> Expect.equal Nothing (step busy sent).notice
                        , \_ -> Expect.equal [ ( False, 3 ) ] (state thrice)
                        , \_ -> Expect.equal [ ( True, 3 ) ] (state fourth)
                        , \_ -> Expect.equal (Just "One upload at a time. Try again in a moment.") fourth.notice
                        , \_ ->
                            Page.view fourth
                                |> Query.fromHtml
                                |> Query.find [ class "av-sending" ]
                                |> Query.has [ text "One upload at a time. Try again in a moment.", text "Retry" ]

                        -- Retry by hand starts the count again.
                        , \_ -> Expect.equal [ ( False, 0 ) ] (state (step (Retry ref) fourth))

                        -- Any other refusal fails at once, as before.
                        , \_ ->
                            sent
                                |> step (Sent ref (Err (Api.ApiError { code = "rate_limited", message = "That's a lot at once." })))
                                |> state
                                |> Expect.equal [ ( True, 0 ) ]

                        -- Discarded while it waited: the resend finds nothing to send.
                        , \_ -> Expect.equal [] (sent |> step busy |> step (Discard ref) |> step (Resend ref)).pending
                        ]
                        ()
            , test "words alone go as JSON (no upload slot); multipart only with images" <|
                \_ ->
                    Expect.all
                        [ \_ -> Expect.equal W.AsJson (W.postEncoding [])
                        , \_ ->
                            Expect.equal
                                "{\"text\":\"hello\",\"client_ref\":\"r1\"}"
                                (E.encode 0 (W.postJson { text = "hello", ref = "r1" }))
                        ]
                        ()
            ]
        , describe "pinning"
            [ test "at the bottom a new message keeps the thread pinned: no pill" <|
                \_ ->
                    opened "owner" []
                        |> step (incoming "message" (agentJson 4 "new"))
                        |> .below
                        |> Expect.equal 0
            , test "scrolled up, a new message counts on the pill" <|
                \_ ->
                    opened "owner" []
                        |> step (incoming "scrolled" (E.object [ ( "at_bottom", E.bool False ) ]))
                        |> step (incoming "message" (agentJson 4 "new"))
                        |> step (incoming "message" (agentJson 5 "newer"))
                        |> .below
                        |> Expect.equal 2
            , test "the same message twice is one row" <|
                \_ ->
                    opened "owner" []
                        |> step (incoming "message" (agentJson 4 "new"))
                        |> step (incoming "message" (agentJson 4 "new"))
                        |> .current
                        |> Maybe.map (.messages >> List.length)
                        |> Expect.equal (Just 1)
            ]
        , describe "the card's ref"
            [ test "the card shows the ref it authorises: whole, cut in the middle, and whole in the tip" <|
                \_ ->
                    let
                        sha =
                            "deploy-0123456789abcdef0123456789abcdef01234567"

                        long =
                            let
                                c =
                                    card "pending"
                            in
                            { c | card = Maybe.map (\k -> { k | ref = sha }) c.card }

                        ref =
                            opened "owner" [ long ] |> Page.view |> Query.fromHtml |> Query.find [ class "av-card-ref" ]
                    in
                    Expect.all
                        [ \q -> q |> Query.has [ Test.Html.Selector.attribute (Html.Attributes.attribute "data-tip" sha) ]
                        , \q -> q |> Query.find [ class "av-ref-full" ] |> Query.has [ text sha ]
                        , \q -> q |> Query.find [ class "av-ref-short" ] |> Query.has [ text "deploy-01234567…ef01234567" ]
                        ]
                        ref
            , test "a path in backticks wraps after its slashes and dots, never mid-word" <|
                \_ ->
                    Text.view "`assets/src/Page/LevelSheet.elm`"
                        |> Html.div []
                        |> Query.fromHtml
                        |> Query.findAll [ tag "wbr" ]
                        |> Query.count (Expect.equal 4)
            ]
        , describe "who wrote"
            [ test "a person's name wears their role; the agent's chip comes from its kind" <|
                \_ ->
                    let
                        charlie =
                            Person { id = "c", name = "Agent", role = Just "member" }

                        page =
                            opened "owner" [ message 1 charlie "I am the agent", message 2 (Agent W.deployer) "No." ]
                                |> Page.view
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \q -> q |> Query.findAll [ class "av-chip-agent" ] |> Query.count (Expect.equal 1)
                        , \q -> q |> Query.find [ class "av-role" ] |> Query.has [ text "MEMBER" ]
                        ]
                        page
            , test "the agent's message with images: the AGENT chip, reserved thumbnails, the viewer" <|
                \_ ->
                    let
                        still n =
                            { id = n, url = "/papi/workspace/files/" ++ String.fromInt n, width = 1600, height = 900 }

                        stills =
                            message 4 (Agent W.deployer) "Two options"
                                |> (\m -> { m | images = [ still 11, still 12 ] })

                        model =
                            opened "owner" [ stills ]

                        page =
                            Page.view model |> Query.fromHtml

                        msg =
                            page |> Query.find [ id "av-m-4" ]
                    in
                    Expect.all
                        [ \_ -> page |> Query.findAll [ class "av-chip-agent" ] |> Query.count (Expect.equal 1)
                        , \_ -> msg |> Query.has [ text "Two options" ]
                        , \_ -> msg |> Query.findAll [ class "av-thumb" ] |> Query.count (Expect.equal 2)
                        , \_ ->
                            -- Several are a grid of square boxes, reserved
                            -- by the grid before a byte loads.
                            msg |> Query.find [ class "av-images" ] |> Query.has [ class "is-grid", class "is-n2" ]
                        , \_ ->
                            -- Pressable: a tip, a name, an id the focus
                            -- comes back to.
                            msg
                                |> Query.find [ id "av-thumb-12" ]
                                |> Query.has [ Test.Html.Selector.attribute (Html.Attributes.attribute "data-tip" "View"), Test.Html.Selector.attribute (Html.Attributes.attribute "aria-label" "View image") ]
                        , \_ ->
                            step (OpenImage 12) model
                                |> Page.view
                                |> Query.fromHtml
                                |> Query.has [ id "av-viewer-root" ]
                        ]
                        ()
            ]
        , viewerSuite
        , describe "the list"
            [ test "each line previews the newest message in one line of words" <|
                \_ ->
                    let
                        with p =
                            { thread | preview = Just p }

                        words t =
                            listed [ t ] |> Page.view |> Query.fromHtml |> Query.find [ class "av-item-preview" ]

                        base =
                            { agent = False, authorId = Just "c", name = "Charlie Brown", text = "Bigger,\nplease", images = 0, card = Nothing }
                    in
                    Expect.all
                        [ \_ -> words (with base) |> Query.has [ text "Charlie: Bigger, please" ]
                        , \_ -> words (with { base | authorId = Just "sam" }) |> Query.has [ text "You: Bigger, please" ]
                        , \_ -> words (with { base | agent = True, authorId = Nothing, name = "Agent" }) |> Query.has [ text "The deployer: Bigger, please" ]
                        , \_ -> words (with { base | agent = True, authorId = Nothing, name = "Bo's agent" }) |> Query.has [ text "Bo's agent: Bigger, please" ]
                        , \_ -> words (with { base | text = "", images = 1 }) |> Query.has [ text "Charlie: Photo" ]
                        , \_ -> words (with { base | card = Just "pending" }) |> Query.has [ text "Ship card · waiting" ]
                        , \_ -> words (with { base | card = Just "approved" }) |> Query.has [ text "Approved" ]
                        , \_ -> words (with { base | card = Just "declined" }) |> Query.has [ text "Held" ]
                        , \_ -> words (with { base | card = Just "withdrawn" }) |> Query.has [ text "Ship card · withdrawn" ]
                        ]
                        ()
            , test "a card waiting for the owner is marked, and More asks the next page" <|
                \_ ->
                    let
                        page =
                            listedMore [ { thread | needsYou = True }, { thread | id = 8 } ] (Just "1_8")
                    in
                    Expect.all
                        [ \m -> m |> Page.view |> Query.fromHtml |> Query.findAll [ class "av-needs" ] |> Query.count (Expect.equal 1)
                        , \m -> m |> Page.view |> Query.fromHtml |> Query.has [ id "av-more-threads" ]
                        , \m -> step MoreThreads m |> .loadingMore |> Expect.equal True
                        ]
                        page
            ]
        , describe "archived threads"
            [ test "the list shows the open threads by default; All threads, the open and the archived together, an archived one as its record's row" <|
                \_ ->
                    let
                        off =
                            listed [ thread ]

                        on =
                            step (PickListView TL.All) off

                        button m =
                            m |> Page.view |> Query.fromHtml |> Query.find [ id "av-threads-view" ]

                        both =
                            step (GotAll 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ { thread | id = 9, title = "Old", archived = True }, thread ], more = Nothing, people = [] })) on

                        items m =
                            m |> Page.view |> Query.fromHtml |> Query.findAll [ class "av-item" ]
                    in
                    Expect.all
                        [ \_ -> button off |> Query.has [ text "Open threads" ]
                        , \_ -> button on |> Query.has [ text "All threads" ]
                        , \_ -> off |> Page.view |> Query.fromHtml |> Query.hasNot [ id "av-archived" ]
                        , \_ -> off |> Page.view |> Query.fromHtml |> Query.hasNot [ class "is-record" ]
                        , \_ -> Expect.equal [] on.threads
                        , \_ -> items both |> Query.count (Expect.equal 2)
                        , \_ -> items both |> Query.index 0 |> Query.has [ class "is-record", text "Old", text "archived" ]
                        , \_ -> items both |> Query.index 1 |> Query.hasNot [ class "is-record" ]
                        , \_ ->
                            -- The open list alone, asked before the view was picked, is not shown.
                            step (GotListing 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ thread ], more = Nothing, people = [] })) on
                                |> .threads
                                |> Expect.equal []
                        , \_ ->
                            step (GotAll 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [], more = Nothing, people = [] })) on
                                |> Page.view
                                |> Query.fromHtml
                                |> Query.find [ class "av-list-empty" ]
                                |> Query.has [ text "No threads yet, open or archived." ]
                        , \_ -> step (PickListView TL.Open) on |> .listView |> Expect.equal TL.Open
                        ]
                        ()
            , test "with all shown, a thread archived stays, as an archived row; unarchived it is an open row again" <|
                \_ ->
                    let
                        shown =
                            listed []
                                |> step (PickListView TL.All)
                                |> step (GotAll 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ thread, { thread | id = 8 } ], more = Nothing, people = [] }))

                        archived =
                            step (incoming "activity" (E.object [ ( "thread_id", E.int 7 ), ( "kind", E.string "archived" ) ])) shown
                    in
                    Expect.all
                        [ \_ -> archived.threads |> List.map (\t -> ( t.id, t.archived )) |> Expect.equal [ ( 7, True ), ( 8, False ) ]
                        , \_ -> archived |> Page.view |> Query.fromHtml |> Query.findAll [ class "is-record" ] |> Query.count (Expect.equal 1)
                        , \_ ->
                            step (incoming "activity" (E.object [ ( "thread_id", E.int 7 ), ( "kind", E.string "unarchived" ) ])) archived
                                |> .threads
                                |> List.map (\t -> ( t.id, t.archived ))
                                |> Expect.equal [ ( 7, False ), ( 8, False ) ]
                        ]
                        ()
            , test "archiving the open thread from its head: it stays in the list while archived ones show" <|
                \_ ->
                    let
                        ( model, _ ) =
                            Page.init config (Route.Thread 7)

                        land m =
                            m
                                |> step (GotThread 0 (Ok { role = "owner", me = "sam", thread = thread, shortcuts = [], messages = [], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }))

                        on =
                            model
                                |> step (PickListView TL.All)
                                |> step (GotAll 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ thread ], more = Nothing, people = [] }))
                                |> land
                                |> step Archive

                        off =
                            model
                                |> step (GotListing 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ thread ], more = Nothing, people = [] }))
                                |> land
                                |> step Archive
                    in
                    Expect.all
                        [ \_ -> on.threads |> List.map (\t -> ( t.id, t.archived )) |> Expect.equal [ ( 7, True ) ]
                        , \_ -> off.threads |> Expect.equal []
                        ]
                        ()
            , test "a new message in an archived thread moves its row by activity, and it stays archived" <|
                \_ ->
                    listed []
                        |> step (PickListView TL.All)
                        |> step (GotAll 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ { thread | id = 8, lastMessageMs = 5000 }, { thread | lastMessageMs = 1000, archived = True } ], more = Nothing, people = [] }))
                        |> step (incoming "activity" (E.object [ ( "thread_id", E.int 7 ), ( "kind", E.string "text" ), ( "at_ms", E.int 9000 ), ( "message_id", E.int 40 ) ]))
                        |> .threads
                        |> List.map (\t -> ( t.id, t.archived ))
                        |> Expect.equal [ ( 7, True ), ( 8, False ) ]
            , test "a further page asked for the open list never lands in the archived one" <|
                \_ ->
                    let
                        more =
                            { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ { thread | id = 12, title = "Open one" } ], more = Nothing, people = [] }

                        asked =
                            listedMore [ thread ] (Just "1_7") |> step MoreThreads

                        toggled =
                            asked |> step (PickListView TL.All) |> step MoreThreads
                    in
                    Expect.all
                        [ \_ -> step (GotMoreThreads 0 TL.Open (Ok more)) toggled |> .threads |> Expect.equal []
                        , \_ -> step (GotMoreThreads 0 TL.Open (Ok more)) asked |> .threads |> List.map .id |> Expect.equal [ 7, 12 ]
                        ]
                        ()
            , test "an archived thread reads as any other, with Unarchive where Archive sits" <|
                \_ ->
                    let
                        ( model, _ ) =
                            Page.init config (Route.Thread 7)

                        page t =
                            step (GotThread 0 (Ok { role = "owner", me = "sam", thread = t, shortcuts = [], messages = [ message 1 (Agent W.deployer) "Kept." ], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing })) model
                                |> Page.view
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> page { thread | archived = True } |> Query.has [ id "av-unarchive" ]
                        , \_ -> page { thread | archived = True } |> Query.hasNot [ id "av-archive" ]
                        , \_ -> page { thread | archived = True } |> Query.has [ text "Kept." ]
                        , \_ -> page { thread | archived = True } |> Query.has [ id "av-input" ]
                        , \_ -> page thread |> Query.has [ id "av-archive" ]
                        ]
                        ()
            , test "unarchived: its row brightens, and its head offers Archive again" <|
                \_ ->
                    let
                        ( model, _ ) =
                            Page.init config (Route.Thread 7)

                        old =
                            { thread | archived = True }

                        opened_ =
                            model
                                |> step (PickListView TL.All)
                                |> step (GotAll 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ old ], more = Nothing, people = [] }))
                                |> step (GotThread 0 (Ok { role = "owner", me = "sam", thread = old, shortcuts = [], messages = [], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }))

                        back =
                            step (Unarchived (Ok thread)) opened_
                    in
                    Expect.all
                        [ \m -> m.threads |> List.map .archived |> Expect.equal [ False ]
                        , \m -> m |> Page.view |> Query.fromHtml |> Query.has [ id "av-archive" ]
                        , \m -> m |> Page.view |> Query.fromHtml |> Query.hasNot [ class "is-record" ]
                        ]
                        back
            , test "a thread archived elsewhere leaves the open list live" <|
                \_ ->
                    listed [ thread, { thread | id = 8 } ]
                        |> step (incoming "activity" (E.object [ ( "thread_id", E.int 7 ), ( "kind", E.string "archived" ) ]))
                        |> .threads
                        |> List.map .id
                        |> Expect.equal [ 8 ]
            ]
        , describe "the sections (the sidebar draws them; Ui.Sidebar)"
            [ test "Inbox is the default: the list, its switch, an empty pane" <|
                \_ ->
                    let
                        html =
                            listed [ thread ] |> Page.view |> Query.fromHtml
                    in
                    Expect.all
                        [ \h -> h |> Query.has [ id "av-inbox" ]
                        , \h -> h |> Query.has [ id "av-threads-view" ]
                        , \h -> h |> Query.has [ id "av-threads-search" ]
                        , \h -> h |> Query.has [ class "av-pane-empty" ]
                        , \h -> h |> Query.hasNot [ class "is-releases" ]
                        , \h -> h |> Query.has [ id "av-new" ]
                        ]
                        html
            , test "Releases selected: the releases are the list column, the Inbox's list and its New thread are gone, the gear stays" <|
                \_ ->
                    let
                        html =
                            releasesOpen (live Nothing False) [] |> Page.view |> Query.fromHtml
                    in
                    Expect.all
                        [ \h -> h |> Query.hasNot [ id "av-inbox" ]
                        , \h -> h |> Query.has [ id "av-releases" ]
                        , \h -> h |> Query.hasNot [ id "av-new" ]
                        , \h -> h |> Query.find [ class "av-list" ] |> Query.has [ id "av-releases" ]
                        , \h -> h |> Query.find [ class "av-pane" ] |> Query.has [ id "av-rel-detail-empty" ]
                        ]
                        html
            , test "Releases, then Inbox: the fresh landing again" <|
                \_ ->
                    let
                        ( back, _ ) =
                            releasesOpen (live Nothing False) [] |> step (GotListing 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = [ thread ], more = Nothing, people = [] })) |> Page.open Route.Inbox

                        html =
                            back |> Page.view |> Query.fromHtml
                    in
                    Expect.all
                        [ \h -> h |> Query.has [ id "av-inbox" ]
                        , \h -> h |> Query.has [ class "av-pane-empty" ]
                        , \h -> h |> Query.hasNot [ id "av-releases" ]
                        , \h -> h |> Query.find [ class "av-item" ] |> Query.has [ text "The level sheet" ]
                        ]
                        html
            , test "the plus on Releases opens the new thread's composer on the Inbox" <|
                \_ ->
                    let
                        ( composing, _, out ) =
                            Page.update NewThread (releasesOpen (live Nothing False) [])

                        ( arrived, _ ) =
                            Page.open Route.Inbox composing
                    in
                    Expect.all
                        [ \_ -> Expect.equal (Page.Go "/workspace") out
                        , \_ -> composing |> Page.view |> Query.fromHtml |> Query.has [ id "av-input" ]
                        , \_ -> composing |> Page.view |> Query.fromHtml |> Query.find [ id "av-title" ] |> Query.has [ text "New thread" ]
                        , \_ -> composing |> Page.view |> Query.fromHtml |> Query.hasNot [ id "av-releases" ]
                        , \_ -> arrived |> Page.view |> Query.fromHtml |> Query.has [ id "av-input" ]
                        ]
                        ()
            , test "the camera's new thread while Releases was up is the composer, on the Inbox" <|
                \_ ->
                    let
                        ( model, _ ) =
                            Page.init config Route.Releases

                        -- As `Page.compose` leaves it but for the screenshot
                        -- (a File cannot be made outside a browser), and
                        -- before the address has moved.
                        shot =
                            { model | composing = True, context = Just "Page: /map" }
                    in
                    shot
                        |> Page.view
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ id "av-input" ]
                            , Query.has [ id "av-context" ]
                            , Query.hasNot [ id "av-releases" ]
                            ]
            , test "a thread from Releases (a release's chip, a deep link, the bell) opens on the Inbox" <|
                \_ ->
                    let
                        ( model, _ ) =
                            releasesOpen (live Nothing False) [] |> Page.open (Route.Thread 7)
                    in
                    Expect.all
                        [ \m -> m.releasesOpen |> Expect.equal False
                        , \m -> m |> Page.view |> Query.fromHtml |> Query.hasNot [ id "av-releases" ]
                        , \m -> m |> Page.view |> Query.fromHtml |> Query.has [ id "av-input" ]
                        ]
                        model
            , test "the Inbox tab leaves an unsent new thread for the fresh landing" <|
                \_ ->
                    listed [ thread ]
                        |> step NewThread
                        |> step (DraftChanged (Just Composer.New) "half a thought")
                        |> step InboxTab
                        |> Expect.all
                            [ \m -> ( m.composing, m.draft ) |> Expect.equal ( False, "" )
                            , \m -> m |> Page.view |> Query.fromHtml |> Query.has [ class "av-pane-empty" ]
                            ]
            ]
        , describe "releases"
            [ test "the live version is the page's to tell the sidebar, on either section" <|
                \_ ->
                    Expect.all
                        [ \_ -> Page.liveVersion (releasesOpen (live (Just sha553) True) [ release 553 "Point numbers." ]) |> Expect.equal (Just "v553")
                        , \_ ->
                            releasesOpen (live (Just sha553) True) [ release 553 "Point numbers." ]
                                |> Page.open Route.Inbox
                                |> Tuple.first
                                |> Page.liveVersion
                                |> Expect.equal (Just "v553")
                        ]
                        ()
            , test "no entry yet: no tag, and the empty words" <|
                \_ ->
                    let
                        none =
                            { version = Nothing, sha = Nothing, shippedAt = Nothing, buildSha = Nothing, matches = False, unrecorded = False }

                        html =
                            releasesOpen none [] |> Page.view |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> releasesOpen none [] |> Page.liveVersion |> Expect.equal Nothing
                        , \h -> h |> Query.find [ id "av-rel-empty" ] |> Query.has [ text "No releases written up yet." ]
                        , \h -> h |> Query.hasNot [ id "av-rel-note" ]
                        ]
                        html
            , test "the entry the running build is wears LIVE; its words are text; its thread is a chip" <|
                \_ ->
                    let
                        html =
                            releasesOpen (live (Just sha553) True)
                                [ release 553 "Point <b>numbers</b>.", release 552 "Pictures." ]
                                |> Page.view
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \h -> h |> Query.findAll [ class "av-rel-entry" ] |> Query.count (Expect.equal 2)
                        , \h -> h |> Query.find [ id "av-rel-row-v553" ] |> Query.has [ text "v553", text "LIVE", text "Point <b>numbers</b>." ]
                        , \h -> h |> Query.find [ id "av-rel-row-v552" ] |> Query.findAll [ class "av-rel-live-chip" ] |> Query.count (Expect.equal 0)

                        -- The newest is shown in full beside the list.
                        , \h -> h |> Query.find [ id "av-rel-detail" ] |> Query.has [ text "LIVE", text "Point <b>numbers</b>.", text sha553 ]
                        , \h -> h |> Query.findAll [ tag "b" ] |> Query.count (Expect.equal 0)
                        , \_ ->
                            -- Another release picked: it is shown in full, its threads links.
                            releasesOpen (live (Just sha553) True)
                                [ release 553 "Point <b>numbers</b>.", release 552 "Pictures." ]
                                |> step (PickRelease "v552")
                                |> Page.view
                                |> Query.fromHtml
                                |> Query.find [ id "av-rel-detail" ]
                                |> Query.find [ class "av-rel-thread" ]
                                |> Expect.all
                                    [ Query.has [ text "The level sheet" ]
                                    , Query.has [ Test.Html.Selector.attribute (Html.Attributes.href "/workspace/t/7") ]
                                    ]
                        , \h -> h |> Query.find [ id "av-rel-live" ] |> Query.has [ text "Live: v553 · a1b2c3d" ]
                        , \h -> h |> Query.hasNot [ id "av-rel-note" ]
                        ]
                        html
            , test "a running build no entry speaks for gets the quiet note, and nothing is LIVE" <|
                \_ ->
                    let
                        html =
                            releasesOpen (live (Just "e5f6a7b8e5f6a7b8e5f6a7b8e5f6a7b8e5f6a7b8") False)
                                [ release 553 "Point numbers." |> (\r -> { r | live = False }) ]
                                |> Page.view
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \h -> h |> Query.find [ id "av-rel-note" ] |> Query.has [ text "Running build e5f6a7b has no entry yet." ]
                        , \h -> h |> Query.findAll [ class "av-rel-live-chip" ] |> Query.count (Expect.equal 0)
                        ]
                        html
            , test "the agent writing one up is no thread's line: the list is left as it is" <|
                \_ ->
                    let
                        before =
                            releasesOpen (live Nothing False) []

                        ( after, _, out ) =
                            Page.update (incoming "activity" (E.object [ ( "kind", E.string "release" ), ( "version", E.string "v554" ) ])) before
                    in
                    Expect.equal ( before.threads, out ) ( after.threads, Page.NoOut )
            , test "a 404 from the releases (an older machine mid-roll) is a retry, never the unknown page" <|
                \_ ->
                    let
                        ( model, _ ) =
                            Page.init config Route.Releases

                        ( failed, _, out ) =
                            Page.update (GotReleases (Err (Api.ApiError { code = "not_found", message = "Not found." }))) model
                    in
                    Expect.all
                        [ \_ -> Expect.equal Page.NoOut out
                        , \_ -> failed |> Page.view |> Query.fromHtml |> Query.find [ id "av-rel-failed" ] |> Query.has [ text "Couldn't load the releases." ]
                        , \_ -> failed |> Page.view |> Query.fromHtml |> Query.has [ id "av-rel-retry" ]
                        , \_ -> step RetryReleases failed |> .releasesFailed |> Expect.equal False
                        ]
                        ()
            , test "Back from the releases goes to the list" <|
                \_ ->
                    let
                        ( _, _, out ) =
                            Page.update Back (releasesOpen (live Nothing False) [])
                    in
                    Expect.equal (Page.Go "/workspace") out
            ]
        ]


{-| A tab's `aria-selected`.
-}
selected : Bool -> Test.Html.Selector.Selector
selected on =
    Test.Html.Selector.attribute
        (Html.Attributes.attribute "aria-selected"
            (if on then
                "true"

             else
                "false"
            )
        )


listed : List W.Thread -> Page.Model
listed threads =
    listedMore threads Nothing


listedMore : List W.Thread -> Maybe String -> Page.Model
listedMore threads more =
    let
        ( model, _ ) =
            Page.init config Route.Inbox
    in
    step (GotListing 0 (Ok { role = "owner", me = "sam", shortcuts = [], records = [], threads = threads, more = more, people = [] })) model


sha553 : String
sha553 =
    "a1b2c3d4a1b2c3d4a1b2c3d4a1b2c3d4a1b2c3d4"


release : Int -> String -> R.Release
release n body =
    { id = n
    , version = "v" ++ String.fromInt n
    , sha =
        if n == 553 then
            sha553

        else
            "b2c3d4e5b2c3d4e5b2c3d4e5b2c3d4e5b2c3d4e5"
    , body = body
    , threads =
        if n == 552 then
            [ { id = 7, title = "The level sheet" } ]

        else
            []
    , shippedAt = 1000 * n
    , live = n == 553
    , links = []
    , by = Nothing
    }


live : Maybe String -> Bool -> R.Live
live build matches =
    { version = Just "v553"
    , sha = Just sha553
    , shippedAt = Just 553000
    , buildSha = build
    , matches = matches
    , unrecorded = build /= Nothing && not matches
    }


{-| The releases pane, open, with a page.
-}
releasesOpen : R.Live -> List R.Release -> Page.Model
releasesOpen l releases =
    let
        ( model, _ ) =
            Page.init config Route.Releases
    in
    step (GotReleases (Ok { live = l, releases = releases, more = Nothing })) model
