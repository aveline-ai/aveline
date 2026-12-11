module TelegramTest exposing (suite)

{-| An owner's Telegram card (docs/workspace.md, "Telegram"; docs/client.md,
"Telegram"): drawn for an owner only, its states (not set up, no bot, a
bot waiting for its code, connected, a problem), the token leaving the
model once sent, the automatic checks bounded and a stale one ignored,
and the status line always there (nothing moves).
-}

import Expect
import Html
import Html.Attributes
import Json.Decode as D
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, id, text)
import Workspace.AgentPanel as AgentPanel
import Workspace.Config as Config
import Workspace.Http as Api
import Workspace.Telegram as Telegram exposing (Msg(..))


statusJson : String -> String
statusJson inner =
    """{"available":true,"bot":"@test_bot","enabled":true,"excerpt":false,"problem":null,"code_expires_ms":null,""" ++ inner ++ "}"


status : String -> Telegram.Status
status inner =
    case D.decodeString Telegram.statusDecoder (statusJson inner) of
        Ok s ->
            s

        Err _ ->
            { available = False, state = "undecodable", bot = Nothing, enabled = False, excerpt = False, problem = Nothing, codeExpires = Nothing }


base : Telegram.Model
base =
    Tuple.first (Telegram.init Config.defaults)


with : Telegram.Status -> Telegram.Model
with s =
    Tuple.first (Telegram.update (Got (Ok s)) base)


card : Telegram.Model -> Query.Single Msg
card model =
    Telegram.view model |> Query.fromHtml


step : Msg -> Telegram.Model -> Telegram.Model
step msg model =
    Tuple.first (Telegram.update msg model)


panelJson : String -> String
panelJson role =
    """{"ok":true,"me":{"id":"u1","role":\"""" ++ role ++ """","agent":null,"route":"auto","request":null},"deployer":{"name":"Agent","online":true,"last_seen_ms":1},"requests":[],"agents":[]}"""


agentPanel : String -> AgentPanel.Model
agentPanel role =
    let
        ( model, _ ) =
            AgentPanel.init Config.defaults
    in
    case Api.parseBody AgentPanel.panelDecoder (panelJson role) of
        Ok p ->
            Tuple.first (AgentPanel.update (AgentPanel.Got (Ok p)) model)

        Err _ ->
            model


suite : Test
suite =
    describe "Telegram"
        [ test "an owner's My agent has the card; a member's has none" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        AgentPanel.view { now = 0 } (agentPanel "owner")
                            |> Html.div []
                            |> Query.fromHtml
                            |> Query.findAll [ id "av-tg" ]
                            |> Query.count (Expect.equal 1)
                    , \_ ->
                        AgentPanel.view { now = 0 } (agentPanel "member")
                            |> Html.div []
                            |> Query.fromHtml
                            |> Query.findAll [ id "av-tg" ]
                            |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "not set up on this server: it says so, and offers nothing" <|
            \_ ->
                let
                    s =
                        status "\"state\":\"none\""
                in
                Expect.all
                    [ \q -> q |> Query.find [ id "av-tg-off" ] |> Query.has [ text "not set up" ]
                    , \q -> q |> Query.findAll [ id "av-tg-token" ] |> Query.count (Expect.equal 0)
                    ]
                    (card (with { s | available = False }))
        , test "no bot: a password field and Connect, and the status line" <|
            \_ ->
                Expect.all
                    [ \q -> q |> Query.find [ id "av-tg-token" ] |> Query.has [ attribute (Html.Attributes.type_ "password") ]
                    , \q -> q |> Query.find [ id "av-tg-token" ] |> Query.has [ attribute (Html.Attributes.attribute "autocomplete" "off") ]
                    , \q -> q |> Query.findAll [ id "av-tg-connect" ] |> Query.count (Expect.equal 1)
                    , \q -> q |> Query.findAll [ id "av-tg-status" ] |> Query.count (Expect.equal 1)
                    ]
                    (card (with (status "\"state\":\"none\"")))
        , test "connected: the token leaves the model, the code shows with the bot's link, and checks start" <|
            \_ ->
                let
                    typed =
                        with (status "\"state\":\"none\"") |> step (Input "123:abc")

                    shown =
                        typed |> step (Coded (Ok ( status "\"state\":\"pairing\"", "K7QF2M9X" )))
                in
                Expect.all
                    [ \m -> m.input |> Expect.equal ""
                    , \m -> m.tries |> Expect.equal 15
                    , \m -> card m |> Query.find [ id "av-tg-code" ] |> Query.has [ text "K7QF2M9X" ]
                    , \m -> card m |> Query.find [ id "av-tg-open" ] |> Query.has [ attribute (Html.Attributes.href "https://t.me/test_bot?start=K7QF2M9X") ]
                    , \m -> card m |> Query.find [ id "av-tg-status" ] |> Query.has [ text "Watching for the code..." ]
                    , \m -> card m |> Query.findAll [ id "av-tg-check" ] |> Query.count (Expect.equal 1)
                    ]
                    shown
        , test "a refused token keeps what was typed and says why" <|
            \_ ->
                with (status "\"state\":\"none\"")
                    |> step (Input "nope")
                    |> step (Coded (Err (Api.ApiError { code = "validation_failed", message = "That is not a bot token." })))
                    |> Expect.all
                        [ \m -> m.input |> Expect.equal "nope"
                        , \m -> card m |> Query.find [ id "av-tg-status" ] |> Query.has [ text "That is not a bot token." ]
                        ]
        , test "the automatic checks: bounded, and a tick of an older code does nothing" <|
            \_ ->
                let
                    shown =
                        with (status "\"state\":\"none\"")
                            |> step (Coded (Ok ( status "\"state\":\"pairing\"", "K7QF2M9X" )))

                    stale =
                        step (Tick (shown.round - 1)) shown

                    ticked =
                        step (Tick shown.round) shown

                    spent =
                        { shown | tries = 0 } |> step (Checked True (Ok ( status "\"state\":\"pairing\"", False )))
                in
                Expect.all
                    [ \_ -> stale.tries |> Expect.equal 15
                    , \_ -> ticked.tries |> Expect.equal 14
                    , \_ -> card spent |> Query.find [ id "av-tg-status" ] |> Query.has [ text "Not seen yet. Send the code, then press Check." ]
                    ]
                    ()
        , test "found: paired, the code gone, connected with its switches" <|
            \_ ->
                with (status "\"state\":\"none\"")
                    |> step (Coded (Ok ( status "\"state\":\"pairing\"", "K7QF2M9X" )))
                    |> step (Checked False (Ok ( status "\"state\":\"connected\"", True )))
                    |> Expect.all
                        [ \m -> m.code |> Expect.equal Nothing
                        , \m -> card m |> Query.find [ id "av-tg-state" ] |> Query.has [ text "· connected" ]
                        , \m -> card m |> Query.find [ id "av-tg-enabled" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-checked" "true") ]
                        , \m -> card m |> Query.find [ id "av-tg-excerpt" ] |> Query.has [ attribute (Html.Attributes.attribute "aria-checked" "false") ]
                        , \m -> card m |> Query.find [ id "av-tg-status" ] |> Query.has [ text "Paired: a test message is on its way." ]
                        ]
        , test "a pairing left without its code (a reload) offers a new one" <|
            \_ ->
                card (with (status "\"state\":\"pairing\""))
                    |> Query.find [ id "av-tg-newcode" ]
                    |> Query.has [ text "Make a pairing code" ]
        , test "a problem is said; delivery off reads as off" <|
            \_ ->
                let
                    s =
                        status "\"state\":\"connected\""
                in
                Expect.all
                    [ \_ -> card (with { s | enabled = False, problem = Just "refused" }) |> Query.find [ id "av-tg-problem" ] |> Query.has [ text "Telegram refused a message" ]
                    , \_ -> card (with { s | enabled = False }) |> Query.find [ id "av-tg-state" ] |> Query.has [ text "· connected, off" ]
                    , \_ -> card (with { s | problem = Just "unreadable" }) |> Query.find [ id "av-tg-problem" ] |> Query.has [ text "connect it again" ]
                    ]
                    ()
        , test "a switch keeps its place while it saves (disabled, same label)" <|
            \_ ->
                with (status "\"state\":\"connected\"")
                    |> step (SetExcerpt True)
                    |> card
                    |> Query.find [ id "av-tg-excerpt" ]
                    |> Expect.all
                        [ Query.has [ attribute (Html.Attributes.disabled True) ]
                        , Query.has [ attribute (Html.Attributes.attribute "aria-checked" "true") ]
                        , Query.has [ text "Include an excerpt" ]
                        ]
        , test "Remove asks first" <|
            \_ ->
                with (status "\"state\":\"connected\"")
                    |> step AskRemove
                    |> card
                    |> Expect.all
                        [ \q -> q |> Query.findAll [ id "av-tg-remove-yes" ] |> Query.count (Expect.equal 1)
                        , \q -> q |> Query.findAll [ id "av-tg-remove-no" ] |> Query.count (Expect.equal 1)
                        ]
        ]
