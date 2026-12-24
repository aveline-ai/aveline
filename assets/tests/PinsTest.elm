module PinsTest exposing (suite)

{-| The reader's own pins (docs/client.md, "Pins"): the row's toggle and
mark, the head's toggle, the order (pins first, a waiting card's first
among them, then the other waiting cards), and another tab's pin heard.
-}

import Expect
import Html.Attributes
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id)
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Page as Page exposing (Msg(..))
import Workspace.Route as Route


thread : Int -> Int -> Bool -> Bool -> W.Thread
thread n at pinned needsYou =
    { id = n, title = "T" ++ String.fromInt n, lastMessageMs = at, lastMessageId = n, unread = 0, status = Nothing, needsYou = needsYou, preview = Nothing, archived = False, agent = Nothing, startedBy = Nothing, starterAgent = Nothing, messages = 0, releases = 0, participants = [], pinned = pinned }


listed : Route.Route -> List W.Thread -> Page.Model
listed route threads =
    let
        ( model, _ ) =
            Page.init Config.defaults route
    in
    step (GotListing 0 (Ok { role = "owner", me = "a", shortcuts = [], records = [], threads = threads, more = Nothing, people = [] })) model


step : Msg -> Page.Model -> Page.Model
step msg model =
    let
        ( next, _, _ ) =
            Page.update msg model
    in
    next


ids : Page.Model -> List Int
ids model =
    List.map .id (Page.threadsOf model)


suite : Test
suite =
    describe "Pins"
        [ test "a pinned row wears its pin, lit, Unpin in its tip; another offers Pin" <|
            \_ ->
                let
                    model =
                        listed Route.Inbox [ thread 1 3000 True False, thread 2 2000 False False ]

                    pinOf n =
                        Page.view model |> Query.fromHtml |> Query.find [ id ("av-pin-" ++ String.fromInt n) ]
                in
                Expect.all
                    [ \_ -> pinOf 1 |> Query.has [ class "is-on", attribute (Html.Attributes.attribute "data-tip" "Unpin"), attribute (Html.Attributes.attribute "aria-pressed" "true") ]
                    , \_ -> pinOf 1 |> Query.find [ class "av-ico" ] |> Query.has [ class "av-ico-pin-solid" ]
                    , \_ -> pinOf 2 |> Query.find [ class "av-ico" ] |> Expect.all [ Query.has [ class "av-ico-pin" ], Query.hasNot [ class "av-ico-pin-solid" ] ]
                    , \_ -> pinOf 2 |> Query.has [ attribute (Html.Attributes.attribute "data-tip" "Pin"), attribute (Html.Attributes.attribute "aria-pressed" "false") ]
                    , \_ -> pinOf 2 |> Query.hasNot [ class "is-on" ]
                    , \_ -> pinOf 2 |> Event.simulate Event.click |> Event.expect (TogglePin 2 True)
                    , \_ -> pinOf 1 |> Event.simulate Event.click |> Event.expect (TogglePin 1 False)
                    , \_ -> Page.view model |> Query.fromHtml |> Query.findAll [ class "av-pin-room" ] |> Query.count (Expect.equal 2)
                    ]
                    ()
        , test "the order: pins first (a waiting card's first among them), then the other waiting cards, then the rest" <|
            \_ ->
                listed Route.Inbox
                    [ thread 1 1000 False False
                    , thread 2 2000 False True
                    , thread 3 3000 True False
                    , thread 4 4000 False False
                    , thread 5 500 True True
                    ]
                    |> step (TogglePin 4 True)
                    |> ids
                    |> Expect.equal [ 5, 4, 3, 2, 1 ]
        , test "pinned and unpinned at once in this tab; another tab's pin is heard" <|
            \_ ->
                let
                    model =
                        listed Route.Inbox [ thread 1 3000 False False, thread 2 2000 False False, thread 3 1000 False False ]

                    heard n on =
                        Incoming (E.object [ ( "type", E.string "pinned" ), ( "payload", E.object [ ( "thread_id", E.int n ), ( "pinned", E.bool on ) ] ) ])
                in
                Expect.all
                    [ \_ -> model |> step (TogglePin 3 True) |> ids |> Expect.equal [ 3, 1, 2 ]
                    , \_ -> model |> step (heard 2 True) |> ids |> Expect.equal [ 2, 1, 3 ]
                    , \_ -> model |> step (heard 2 True) |> step (heard 2 False) |> ids |> Expect.equal [ 1, 2, 3 ]
                    ]
                    ()
        , test "the head's pin sits beside Archive, its state the thread's" <|
            \_ ->
                let
                    ( base, _ ) =
                        Page.init Config.defaults (Route.Thread 1)

                    opened pinned =
                        base
                            |> step (GotListing 0 (Ok { role = "owner", me = "a", shortcuts = [], records = [], threads = [ thread 1 3000 pinned False ], more = Nothing, people = [] }))
                            |> step (GotThread 0 (Ok { role = "owner", me = "a", thread = thread 1 3000 pinned False, shortcuts = [], messages = [], more = False, people = [], reactionKinds = [], docEvents = [], searchEvents = [], record = Nothing }))

                    head model =
                        Page.view model |> Query.fromHtml |> Query.find [ id "av-head-pin" ]
                in
                Expect.all
                    [ \_ -> head (opened False) |> Query.has [ attribute (Html.Attributes.attribute "data-tip" "Pin") ]
                    , \_ -> head (opened True) |> Query.has [ class "is-on", attribute (Html.Attributes.attribute "data-tip" "Unpin"), attribute (Html.Attributes.attribute "aria-pressed" "true") ]
                    , \_ -> head (opened True) |> Query.find [ class "av-ico" ] |> Query.has [ class "av-ico-pin-solid", class "is-20" ]
                    , \_ -> head (opened False) |> Query.find [ class "av-ico" ] |> Expect.all [ Query.has [ class "av-ico-pin", class "is-20" ], Query.hasNot [ class "av-ico-pin-solid" ] ]
                    , \_ -> head (opened False) |> Event.simulate Event.click |> Event.expect (TogglePin 1 True)
                    , \_ -> head (opened False |> step (TogglePin 1 True)) |> Query.has [ class "is-on" ]
                    ]
                    ()
        ]
