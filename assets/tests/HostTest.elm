module HostTest exposing (suite)

{-| What a host app sets and reads: the routes under its own base, the
config's addresses and owner's name, the CSRF retry's rule, the camera in
its bar, and the menu's membership.
-}

import Dict
import Expect
import Html
import Html.Attributes
import Http
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, text)
import Url
import Workspace.Api
import Workspace.Camera as Camera
import Workspace.Config as Config exposing (Config)
import Workspace.Http as Api
import Workspace.Menu as Menu
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route exposing (Route(..))


at : String -> Config
at base =
    let
        d =
            Config.defaults
    in
    { d | pageBase = base }


path : String -> String -> Maybe Route
path base p =
    Url.fromString ("https://example.com" ++ p) |> Maybe.andThen (Route.fromUrl base)


suite : Test
suite =
    describe "The host's side"
        [ describe "routes"
            [ test "the default base reads the three places" <|
                \_ ->
                    [ "/workspace", "/workspace/", "/workspace/t/42", "/workspace/releases", "/workspace/releases?x=1#y" ]
                        |> List.map (path "/workspace")
                        |> Expect.equal [ Just Inbox, Just Inbox, Just (Thread 42), Just Releases, Just Releases ]
            , test "anything else is no Workspace address" <|
                \_ ->
                    [ "/", "/workspaces", "/workspace/t", "/workspace/t/x", "/workspace/t/4/5", "/workspace/other", "/other/workspace" ]
                        |> List.map (path "/workspace")
                        |> Expect.equal (List.repeat 7 Nothing)
            , test "a base of the host's own, nested or with a trailing slash" <|
                \_ ->
                    [ path "/admin/chat" "/admin/chat/t/7", path "/admin/chat/" "/admin/chat", path "/admin/chat" "/workspace" ]
                        |> Expect.equal [ Just (Thread 7), Just Inbox, Nothing ]
            , test "the paths built under a base" <|
                \_ ->
                    [ Route.toPath "/workspace" Inbox, Route.toPath "/workspace" (Thread 3), Route.toPath "/admin/chat/" Releases, Route.toPath "/" Inbox, Route.toPath "/" (Thread 1) ]
                        |> Expect.equal [ "/workspace", "/workspace/t/3", "/admin/chat/releases", "/", "/t/1" ]
            , test "a built path reads back as itself" <|
                \_ ->
                    [ Inbox, Thread 9, Releases ]
                        |> List.map (\r -> Route.fromPath "/team/workspace" (Route.toPath "/team/workspace" r))
                        |> Expect.equal [ Just Inbox, Just (Thread 9), Just Releases ]
            ]
        , describe "the config"
            [ test "the page's links and moves use the host's base" <|
                \_ ->
                    let
                        ( model, _ ) =
                            Page.init (at "/admin/chat") Route.Inbox

                        html =
                            Page.view model |> Query.fromHtml

                        ( _, _, out ) =
                            Page.update (TabKey "End") model
                    in
                    Expect.all
                        [ \_ -> html |> Query.find [ id "av-tab-inbox" ] |> Query.has [ attribute (Html.Attributes.href "/admin/chat") ]
                        , \_ -> html |> Query.find [ id "av-tab-releases" ] |> Query.has [ attribute (Html.Attributes.href "/admin/chat/releases") ]
                        , \_ -> Expect.equal (Page.Go "/admin/chat/docs") out
                        ]
                        ()
            , test "with no owner's name (several owners, or none given), a member waits for an owner" <|
                \_ ->
                    let
                        ( model, _ ) =
                            Page.init Config.defaults (Route.Thread 7)

                        card =
                            { id = 9
                            , threadId = 7
                            , kind = "approval"
                            , author = Workspace.Api.Agent Workspace.Api.deployer
                            , body = ""
                            , replies = []
                            , card = Just { title = "Ship", ref = "deploy-x", state = "pending", answeredBy = Nothing, answeredAt = Nothing, withdrawnAt = Nothing, deploy = False, liveIn = Nothing }
                            , images = []
                            , at = 1000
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
                            }

                        thread =
                            { id = 7, title = "T", lastMessageMs = 0, lastMessageId = 9, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = False }

                        ( landed, _, _ ) =
                            Page.update (GotThread (Ok { role = "member", me = "m1", thread = thread, shortcuts = [], messages = [ card ], more = False, people = [], reactionKinds = [], docEvents = [] })) model
                    in
                    Page.view landed
                        |> Query.fromHtml
                        |> Query.find [ id "av-card-9" ]
                        |> Query.has [ text "Waiting for an owner" ]
            , test "a 404 from the list is the host's unknown page" <|
                \_ ->
                    let
                        ( model, _ ) =
                            Page.init Config.defaults Route.Inbox

                        ( _, _, out ) =
                            Page.update (GotListing (Err (Api.ApiError { code = "not_found", message = "Not found." }))) model
                    in
                    Expect.equal Page.NotFound out
            ]
        , describe "the CSRF retry"
            [ test "only a 403 that says csrf is a stale token worth one more try" <|
                \_ ->
                    let
                        answer status body =
                            Http.BadStatus_ { url = "/papi/workspace/threads", statusCode = status, statusText = "", headers = Dict.empty } body

                        csrf =
                            """{"ok":false,"error":{"code":"csrf","message":"This page was open a while. Try again."}}"""

                        other =
                            """{"ok":false,"error":{"code":"forbidden","message":"No."}}"""
                    in
                    List.map Api.refusedAsForged [ answer 403 csrf, answer 403 other, answer 422 csrf, Http.NetworkError_ ]
                        |> Expect.equal [ True, False, False, False ]
            , test "the envelope: a payload, a refusal's sentence, or nothing readable" <|
                \_ ->
                    [ Api.parseBody (D.field "n" D.int) """{"ok":true,"n":3}""" |> Result.map String.fromInt
                    , Api.parseBody (D.field "n" D.int) """{"ok":false,"error":{"code":"not_found","message":"Nothing there."}}""" |> Result.map String.fromInt
                    ]
                        |> List.map (Result.mapError (\e -> ( Api.errorCode e, Api.errorMessage e )))
                        |> Expect.equal [ Ok "3", Err ( "not_found", "Nothing there." ) ]
            ]
        , describe "the camera"
            [ test "at rest: a button with its tip, an empty hint" <|
                \_ ->
                    Camera.view Camera.init
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ id "nav-camera" ] >> Query.has [ class "av-camera-btn", attribute (Html.Attributes.attribute "aria-busy" "false"), attribute (Html.Attributes.attribute "data-tip" "Screenshot to the Workspace") ]
                            , Query.find [ id "nav-camera-hint" ] >> Query.children [] >> Query.count (Expect.equal 0)
                            ]
            , test "a tap marks it busy" <|
                \_ ->
                    Camera.update [] Camera.Pressed Camera.init
                        |> (\( s, _, _ ) -> Camera.view s)
                        |> Query.fromHtml
                        |> Query.find [ id "nav-camera" ]
                        |> Query.has [ attribute (Html.Attributes.attribute "aria-busy" "true") ]
            , test "no screenshot: at rest, the hint under it, its tooltip out of the way; the hint's own timer takes it" <|
                \_ ->
                    let
                        none =
                            E.object [ ( "path", E.string "/x" ), ( "width", E.int 390 ), ( "height", E.int 844 ), ( "scheme", E.string "light" ), ( "file", E.null ), ( "reason", E.string "refused" ) ]

                        ( hinted, _, shot ) =
                            Camera.update [] Camera.Pressed Camera.init
                                |> (\( s, _, _ ) -> Camera.update [] (Camera.Answered none) s)

                        ( again, _, _ ) =
                            Camera.update [] (Camera.Answered none) hinted
                    in
                    Expect.all
                        [ \_ -> Expect.equal Nothing (Maybe.map .context shot)
                        , \_ ->
                            Camera.view hinted
                                |> Query.fromHtml
                                |> Expect.all
                                    [ Query.find [ id "nav-camera" ] >> Query.has [ attribute (Html.Attributes.attribute "aria-busy" "false") ]
                                    , Query.find [ id "nav-camera" ] >> Query.hasNot [ attribute (Html.Attributes.attribute "data-tip" "Screenshot to the Workspace") ]
                                    , Query.find [ id "nav-camera-hint" ] >> Query.has [ text "Allow clipboard access" ]
                                    ]
                        , \_ -> Camera.update [] (Camera.HintGone 1) hinted |> (\( s, _, _ ) -> s.hint) |> Expect.equal Nothing
                        , \_ -> Camera.update [] (Camera.HintGone 1) again |> (\( s, _, _ ) -> Maybe.map Tuple.second s.hint) |> Expect.equal (Just "Allow clipboard access")
                        ]
                        ()
            ]
        , describe "the menu"
            [ test "a role-holder's membership, and its dot" <|
                \_ ->
                    Expect.all
                        [ \_ -> D.decodeString Menu.decoder """{"role":"owner","unread":2}""" |> Expect.equal (Ok { role = Menu.Owner, unread = 2 })
                        , \_ -> D.decodeString Menu.decoder """{"role":"member"}""" |> Expect.equal (Ok { role = Menu.Member, unread = 0 })
                        , \_ -> D.decodeString Menu.decoder """{"role":"admin","unread":0}""" |> Result.toMaybe |> Expect.equal Nothing
                        , \_ -> Menu.dot { role = Menu.Member, unread = 1 } |> Query.fromHtml |> Query.has [ class "av-menu-dot", class "is-on" ]
                        , \_ -> Menu.dot { role = Menu.Member, unread = 0 } |> Query.fromHtml |> Query.hasNot [ class "is-on" ]
                        ]
                        ()
            ]
        ]
