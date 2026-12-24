module SearchSkillsTest exposing (suite)

{-| Skills in the Search Desk (docs/client.md, "The Search Desk"): a
third kind of result. Its address (`in=skills`, `skill=<name>`), what
the server says of one, its chip and its row, the pane, Enter (the
skill's own page with the strip of the search, which a reload keeps),
and the Skills chip with nothing under it.
-}

import Expect
import Html
import Html.Attributes
import Json.Decode as D
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, text)
import Time
import Workspace.Api as W
import Workspace.Config as Config
import Workspace.Http as Http
import Workspace.Page as Page
import Workspace.Route as Route
import Workspace.Search.Address as Address exposing (Kinds(..), Pick(..))
import Workspace.Search.Api as Api exposing (Hit(..))
import Workspace.Search.Desk as Desk exposing (Msg(..), Out(..))
import Workspace.Search.Select exposing (Press(..))
import Workspace.Skills as Skills


empty : Address.Address
empty =
    Address.empty


thread : Int -> W.Thread
thread n =
    { id = n, title = "thread-" ++ String.fromInt n, lastMessageMs = 1000, lastMessageId = 1, unread = 0, status = Nothing, needsYou = False, preview = Nothing, archived = False, agent = Nothing, startedBy = Just "sam", starterAgent = Nothing, messages = 1, releases = 0, participants = [], pinned = False }


threadHit : Int -> Hit
threadHit n =
    ThreadHit
        { found = { thread = thread n, record = Nothing, matchedIn = [ "message" ], title = [ "thread-" ++ String.fromInt n ], summary = Nothing, questions = [] }
        , messageCount = 1
        , some = False
        , messages = [ { id = n * 10, author = W.Agent { id = Nothing, name = "Agent" }, at = 1, aside = False, parts = [ "the ", "archive", " card" ] } ]
        }


{-| A skill found by its name, by what it is for and in its text.
-}
archiving : Api.FoundSkill
archiving =
    { name = "archiving-threads"
    , named = Just [ "", "archiving", "-threads" ]
    , description = Just "Use when a person pressed Archive."
    , commit = "9352866c1d5e7b8a6c4d2e0f1a3b5c7d9e1f2a4b"
    , matchedIn = [ "name", "description", "body" ]
    , every = True
    , described = Just [ "Use when a person pressed ", "Archive", "." ]
    , snippets = [ { heading = Just "The tap", parts = [ "the thread is ", "archived", "" ] } ]
    }


{-| And one found in its text alone.
-}
using : Api.FoundSkill
using =
    { name = "using-aveline", named = Nothing, description = Just "Use at the start.", commit = "9352866c1d5e", matchedIn = [ "body" ], described = Nothing, snippets = [ { heading = Nothing, parts = [ "when to ", "archive", "" ] } ], every = True }


answer : List Hit -> Api.Answer
answer found =
    { hits = found, matched = "all", count = List.length found, docs = 0, threads = 1, skills = 2, read = { q = "archive", near = Nothing, maybe = Nothing, from = Nothing, noTags = [], skillsOut = Nothing }, next = Nothing }


three : Api.Answer
three =
    answer [ SkillHit archiving, threadHit 7, SkillHit using ]


ctx : Desk.Context
ctx =
    { config = Config.defaults, focus = \_ -> Cmd.none, find = \_ -> Cmd.none, pane = \_ -> Cmd.none, keep = \_ -> Cmd.none }


step : Desk.Msg -> Desk.Model -> Desk.Model
step msg model =
    Desk.update ctx msg model |> (\( next, _, _ ) -> next)


out : Desk.Msg -> Desk.Model -> Desk.Out
out msg model =
    Desk.update ctx msg model |> (\( _, _, o ) -> o)


{-| The Desk up, "archive" typed, settled and answered: the skill first,
and selected.
-}
shown : Desk.Model
shown =
    Desk.init
        |> (\m -> Desk.arrive ctx "" m |> (\( next, _, _ ) -> next))
        |> step (Typed "archive")
        |> (\m -> step (Settled m.typed) m)
        |> step (Got 1 (Ok three))


view : Desk.Model -> Query.Single Desk.Msg
view model =
    Desk.view
        { config = Config.defaults
        , zone = Time.utc
        , now = 200000000
        , people = []
        , threads = []
        , toMsg = identity
        , thread = \_ _ -> []
        , head = \_ -> Html.text ""
        , authorName = \_ -> "Agent"
        , backTo = \_ -> "/workspace"
        }
        model
        |> Query.fromHtml


read : Api.Skill
read =
    { name = "archiving-threads", description = Just "Use when a person pressed Archive.", commit = "9352866c1d5e7b8a6c4d2e0f1a3b5c7d9e1f2a4b", body = "# Archiving a thread\n\nThe thread is archived." }


pageStep : Page.Msg -> Page.Model -> Page.Model
pageStep msg model =
    Page.update msg model |> (\( next, _, _ ) -> next)


pageOut : Page.Msg -> Page.Model -> Page.Out
pageOut msg model =
    Page.update msg model |> (\( _, _, o ) -> o)


{-| The skill as its own page reads it.
-}
skill : Skills.Skill
skill =
    case
        D.decodeString Skills.skillDecoder
            """{"name":"archiving-threads","sha256":"aa","bytes":90,
                "text":"---\\nname: archiving-threads\\ndescription: Use when a person pressed Archive.\\n---\\n\\n# Archiving a thread\\n\\nThe thread is archived.\\n",
                "body_line":5,"frontmatter":{"name":"archiving-threads","description":"Use when a person pressed Archive."},"files":[],"sync":null}"""
    of
        Ok s ->
            s

        Err e ->
            Debug.todo (D.errorToString e)


{-| The skill's page, come to with the search its address carries.
-}
landed : String -> Page.Model
landed carried =
    Page.init Config.defaults (Route.Skill "archiving-threads")
        |> Tuple.first
        |> pageStep (Page.SkillsMsg (Skills.GotSkill "archiving-threads" (Ok skill)))
        |> Page.strip (Just carried)
        |> Tuple.first


suite : Test
suite =
    describe "Skills in the Search Desk"
        [ describe "the address"
            [ test "in=skills and skill=<name>: written and read back; a name no skill could have is none" <|
                \_ ->
                    Expect.all
                        [ \_ -> Address.toQuery { empty | q = "archive", kinds = Skills, pick = Just (Skill "archiving-threads") } |> Expect.equal "q=archive&in=skills&skill=archiving-threads"
                        , \_ -> Address.fromQuery "q=archive&in=skills&skill=archiving-threads&pane=1" |> (\a -> ( a.kinds, a.pick, a.reading )) |> Expect.equal ( Skills, Just (Skill "archiving-threads"), True )
                        , \_ -> Address.fromQuery "q=a&skill=Not%20One" |> .pick |> Expect.equal Nothing
                        , \_ -> Address.fromQuery "q=a&skill=-x" |> .pick |> Expect.equal Nothing

                        -- A thread, then a doc, then a skill: one is picked.
                        , \_ -> Address.fromQuery "q=a&doc=d&skill=s" |> .pick |> Expect.equal (Just (Doc "d"))
                        , \_ -> Address.fromQuery "q=a&skill=s&m=4" |> (\a -> ( a.pick, a.message )) |> Expect.equal ( Just (Skill "s"), Nothing )
                        ]
                        ()
            , test "in:skills typed presses the chip as the chip does; a tag still means docs alone" <|
                \_ ->
                    Expect.all
                        [ \_ -> Address.kindsOf { empty | q = "in:skills archive" } |> Expect.equal Skills
                        , \_ -> Address.kindsOf { empty | q = "in:skill archive", kinds = Docs } |> Expect.equal Skills
                        , \_ -> Address.kindsOf { empty | q = "\"in:skills\" archive" } |> Expect.equal All
                        , \_ -> Address.kindsOf { empty | q = "in:skills tag:runbook" } |> Expect.equal Docs
                        , \_ -> Address.sameSearch { empty | q = "a", kinds = Skills } { empty | q = "a" } |> Expect.equal False
                        ]
                        ()
            ]
        , describe "what the server says"
            [ test "a skill: its name, what it is for, its commit, what matched; the counts hold the skills" <|
                \_ ->
                    D.decodeString Api.answerDecoder """{"results":[
                        {"kind":"skill","name":"archiving-threads","description":"Use when a person pressed Archive.","commit":"9352866c1d5e7b8a6c4d2e0f1a3b5c7d9e1f2a4b","at_ms":5,
                         "matched_in":["name","description","body"],"every":true,"name_parts":["","archiving","-threads"],"description_parts":["Use when a person pressed ","Archive","."],
                         "snippets":[{"heading":"The tap","text":"the thread is archived","parts":["the thread is ","archived",""]}]},
                        {"kind":"skill","name":"bare","description":null,"commit":"abc","matched_in":["body"],"every":true,"name_parts":null,"description_parts":null,"snippets":[]}],
                        "matched":"all","count":2,"counts":{"docs":1,"threads":4,"skills":2},
                        "read":{"q":"archive","near":null,"in":"all","state":"all","from":null,"skills_out":"from"}}"""
                        |> Result.map (\a -> ( ( a.hits, ( a.docs, a.threads, a.skills ) ), a.read.skillsOut, Api.rows a.hits ))
                        |> Expect.equal
                            (Ok
                                ( ( [ SkillHit archiving, SkillHit { name = "bare", named = Nothing, description = Nothing, commit = "abc", matchedIn = [ "body" ], described = Nothing, snippets = [], every = True } ], ( 1, 4, 2 ) )
                                , Just "from"
                                , [ { pick = Skill "archiving-threads", messages = [] }, { pick = Skill "bare", messages = [] } ]
                                )
                            )
            , test "an answer from before skills still reads: none of them" <|
                \_ ->
                    D.decodeString Api.answerDecoder """{"results":[],"counts":{"docs":1,"threads":1}}"""
                        |> Result.map (\a -> ( a.skills, a.read.skillsOut ))
                        |> Expect.equal (Ok ( 0, Nothing ))
            , test "the words a skill's hit marks: its snippets' and its description's" <|
                \_ -> Api.hitWords (SkillHit archiving) |> Expect.equal [ "archived", "archive" ]
            , test "a SKILL.md from the line its Markdown starts on" <|
                \_ ->
                    [ Api.skillBody 5 "---\nname: a\ndescription: b\n---\n# T\nwords", Api.skillBody 5 "---\u{000D}\nname: a\u{000D}\ndescription: b\u{000D}\n---\u{000D}\n# T", Api.skillBody 1 "\u{FEFF}# T", Api.skillBody 9 "one" ]
                        |> Expect.equal [ "# T\nwords", "# T", "# T", "" ]
            ]
        , describe "the Desk"
            [ test "the chip: after Docs, with its count; All counts every kind; pressed, it asks for skills alone" <|
                \_ ->
                    Expect.all
                        [ \_ -> view shown |> Query.find [ id "av-desk-in-skills" ] |> Query.has [ text "Skills", text "2" ]
                        , \_ -> view shown |> Query.find [ id "av-desk-in-all" ] |> Query.has [ text "3" ]
                        , \_ -> view shown |> Query.find [ id "av-desk-in-skills" ] |> Event.simulate Event.click |> Event.expect (SetKinds Skills)
                        , \_ -> out (SetKinds Skills) shown |> Expect.equal (Replace "q=archive&in=skills&skill=archiving-threads")
                        , \_ -> step (SetKinds Skills) shown |> .asked |> Maybe.map .seq |> Expect.equal (Just 2)
                        , \_ -> view (step (SetKinds Skills) shown) |> Query.find [ id "av-desk-in-skills" ] |> Query.has [ class "is-on", attribute (Html.Attributes.attribute "aria-pressed" "true") ]

                        -- A skill has no state and no author to pick.
                        , \_ -> view (step (SetKinds Skills) shown) |> Query.hasNot [ id "av-desk-state" ]
                        , \_ -> view (step (SetKinds Skills) shown) |> Query.hasNot [ id "av-desk-from" ]

                        -- The words' own `in:` goes when the chip is pressed.
                        , \_ -> shown |> step (Typed "in:skills archive") |> step (SetKinds All) |> .address |> (\a -> ( a.q, a.kinds )) |> Expect.equal ( "archive", All )
                        ]
                        ()
            , test "the row: its name marked, Skill, what it is for when the words are there, snippets under their headings" <|
                \_ ->
                    Expect.all
                        [ \_ -> view shown |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)
                        , \_ -> view shown |> Query.find [ id "av-desk-r-s-archiving-threads" ] |> Query.has [ class "is-skill", class "is-sel", class "av-ico-command-line", text "Skill", text "archiving", text "-threads", text "Use when a person pressed ", text "The tap" ]
                        , \_ -> view shown |> Query.find [ id "av-desk-r-s-archiving-threads" ] |> Query.findAll [ class "av-desk-hit-q" ] |> Query.count (Expect.equal 1)
                        , \_ -> view shown |> Query.find [ id "av-desk-r-s-using-aveline" ] |> Query.has [ text "using-aveline", text "when to " ]

                        -- What it is for is not said where the words are not in it.
                        , \_ -> view shown |> Query.find [ id "av-desk-r-s-using-aveline" ] |> Query.hasNot [ class "av-desk-hit-q" ]
                        , \_ -> view shown |> Query.find [ id "av-desk-count" ] |> Query.has [ text "3 results · 1 message" ]
                        ]
                        ()
            , test "selected as any result: the first, the arrows through it, a tap" <|
                \_ ->
                    Expect.all
                        [ \_ -> shown.address.pick |> Expect.equal (Just (Skill "archiving-threads"))
                        , \_ -> shown |> step (Key Down) |> .address |> .pick |> Expect.equal (Just (Thread 7))
                        , \_ -> shown |> step (Key Down) |> step (Key Down) |> .address |> (\a -> ( a.pick, a.message )) |> Expect.equal ( Just (Skill "using-aveline"), Nothing )
                        , \_ -> Desk.update ctx (Tapped (Skill "using-aveline") Nothing True) shown |> (\( m, _, o ) -> ( m.address.reading, o )) |> Expect.equal ( True, Push "q=archive&skill=using-aveline&pane=1" )
                        , \_ -> shown |> step (Tapped (Skill "using-aveline") Nothing True) |> out Unread |> Expect.equal Back
                        ]
                        ()
            , test "the pane: the skill read, its name, its commit, Open in Skills, what it is for first" <|
                \_ ->
                    let
                        paned =
                            shown |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Ok read))
                    in
                    Expect.all
                        [ \_ -> shown.paneAsked |> Expect.equal (Just ( Skill "archiving-threads", Nothing ))
                        , \_ -> paned.pane |> Expect.equal (Just (Desk.SkillPane read))
                        , \_ -> view paned |> Query.find [ id "av-desk-title" ] |> Query.has [ text "archiving", text "-threads", class "is-skill" ]

                        -- The words found in its name are marked in the head.
                        , \_ -> view paned |> Query.find [ id "av-desk-title" ] |> Query.find [ class "av-found-mark" ] |> Query.has [ text "archiving" ]

                        -- Left and right are a thread's keys: not said under a skill.
                        , \_ -> view paned |> Query.hasNot [ id "av-desk-foot-matches" ]
                        , \_ -> view paned |> Query.find [ class "av-desk-head" ] |> Query.has [ text "Skill · 9352866", text " in Skills", class "av-ico-command-line" ]
                        , \_ -> view paned |> Query.find [ id "av-desk-lead" ] |> Query.has [ text "Use when a person pressed Archive." ]
                        , \_ -> view paned |> Query.find [ id "av-desk-pane" ] |> Query.has [ text "Archiving a thread", text "The thread is archived." ]

                        -- An answer for a skill no longer picked is dropped.
                        , \_ -> shown |> step (Key Down) |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Ok read)) |> .pane |> Expect.notEqual (Just (Desk.SkillPane read))

                        -- One that could not be read: said, not a blank.
                        , \_ -> shown |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Err Http.NetworkError)) |> view |> Query.has [ id "av-desk-pane-failed" ]
                        ]
                        ()
            , test "Enter opens the skill's own page, with the words to mark there" <|
                \_ ->
                    Expect.all
                        [ \_ -> out (Key Enter) shown |> Expect.equal (OpenSkill "archiving-threads" [ "archived", "archive" ])
                        , \_ -> out Open shown |> Expect.equal (OpenSkill "archiving-threads" [ "archived", "archive" ])
                        ]
                        ()
            , test "the Skills chip with nothing: the other kinds' count, and Search everything alone" <|
                \_ ->
                    let
                        none =
                            shown
                                |> step (SetKinds Skills)
                                |> step (Got 2 (Ok { three | hits = [], count = 0, docs = 1, threads = 1, skills = 0 }))

                        nowhere =
                            shown
                                |> step (SetKinds Skills)
                                |> step (Got 2 (Ok { three | hits = [], count = 0, docs = 0, threads = 0, skills = 0 }))
                    in
                    Expect.all
                        [ \_ -> view none |> Query.find [ id "av-desk-none" ] |> Query.has [ text "Nothing has “archive”", text "No skill has it. Threads and docs do: 2 results." ]
                        , \_ -> view none |> Query.find [ id "av-desk-none-all" ] |> Event.simulate Event.click |> Event.expect (SetKinds All)
                        , \_ -> view none |> Query.hasNot [ id "av-desk-none-thread" ]
                        , \_ -> view none |> Query.hasNot [ id "av-desk-none-doc" ]
                        , \_ -> view none |> Query.find [ id "av-desk-in-skills" ] |> Query.has [ text "0" ]
                        , \_ ->
                            shown
                                |> step (SetKinds Skills)
                                |> step (Got 2 (Ok { three | hits = [], count = 0, docs = 1, threads = 0, skills = 0 }))
                                |> view
                                |> Query.has [ text "No skill has it. Threads and docs do: 1 result." ]

                        -- Nothing anywhere: as any search with nothing.
                        , \_ -> view nowhere |> Query.hasNot [ id "av-desk-none-skill" ]
                        , \_ -> view nowhere |> Query.has [ id "av-desk-none-all", id "av-desk-none-thread" ]
                        ]
                        ()
            ]
        , describe "found in review"
            [ test "the pane is not marked or brought while it still shows the result before" <|
                \_ ->
                    Expect.all
                        [ \_ -> shown |> step (Key Down) |> (\m -> ( m.paneAsked, m.brought )) |> Expect.equal ( Just ( Thread 7, Just 70 ), Just ( Thread 7, Just 70 ) )
                        , \_ -> shown |> step (Key Down) |> Desk.refinds |> Expect.equal False
                        , \_ -> shown |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Ok read)) |> Desk.refinds |> Expect.equal True
                        , \_ -> Desk.init |> Desk.refinds |> Expect.equal False
                        , \_ -> shown |> step (Key Down) |> .finds |> Expect.equal (shown.finds + 1)
                        ]
                        ()
            , test "a phone's pane opening is a new asking, even on the row already selected" <|
                \_ ->
                    let
                        paned =
                            shown |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Ok read))
                    in
                    Expect.all
                        [ \_ -> paned |> step (Tapped (Skill "archiving-threads") Nothing True) |> .finds |> Expect.equal (paned.finds + 1)

                        -- A wide screen: the same row tapped asks nothing new.
                        , \_ -> paned |> step (Tapped (Skill "archiving-threads") Nothing False) |> .finds |> Expect.equal paned.finds
                        ]
                        ()
            , test "other words under the same skill are a new asking; a filter is not" <|
                \_ ->
                    let
                        paned =
                            shown |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Ok read))

                        other =
                            paned
                                |> step (Typed "record")
                                |> (\m -> step (Settled m.typed) m)
                                |> step (Got 2 (Ok { three | read = { q = "record", near = Nothing, maybe = Nothing, from = Nothing, noTags = [], skillsOut = Nothing } }))

                        filtered =
                            paned |> step (SetState "open") |> step (Got 2 (Ok three))
                    in
                    Expect.all
                        [ \_ -> other.address.pick |> Expect.equal (Just (Skill "archiving-threads"))
                        , \_ -> other.finds |> Expect.equal (paned.finds + 1)
                        , \_ -> filtered.finds |> Expect.equal paned.finds
                        ]
                        ()
            , test "every word of the search is marked in a skill, not only those its row shows" <|
                \_ ->
                    shown
                        |> step (Typed "archive \"short record\" -draft from:mara")
                        |> (\m -> step (Settled m.typed) m)
                        |> step (Got 2 (Ok three))
                        |> out (Key Enter)
                        |> Expect.equal (OpenSkill "archiving-threads" [ "archived", "archive", "short", "record" ])
            , test "the Skills chip drops whose messages, as it drops a tag; typed with in:skills it is said, with the way out" <|
                \_ ->
                    let
                        left =
                            shown
                                |> step (Typed "in:skills from:mara archive")
                                |> (\m -> step (Settled m.typed) m)
                                |> step (Got 2 (Ok { three | hits = [], count = 0, docs = 0, threads = 1, skills = 0, read = { q = "archive", near = Nothing, maybe = Nothing, from = Just { written = "mara", known = True }, noTags = [], skillsOut = Just "from" } }))
                    in
                    Expect.all
                        [ \_ -> shown |> step (SetFrom "mara") |> step (SetKinds Skills) |> .address |> (\a -> ( a.from, a.kinds )) |> Expect.equal ( Nothing, Skills )
                        , \_ -> shown |> step (Typed "archive from:mara") |> step (SetKinds Skills) |> .address |> .q |> Expect.equal "archive"
                        , \_ -> shown |> step (SetFrom "mara") |> step (SetKinds Docs) |> .address |> .from |> Expect.equal (Just "mara")
                        , \_ -> view left |> Query.find [ id "av-desk-none" ] |> Query.has [ text "Skills have no author, so from: leaves them out." ]
                        , \_ -> view left |> Query.hasNot [ id "av-desk-none-skill" ]
                        , \_ -> view left |> Query.find [ id "av-desk-none-nofrom" ] |> Event.simulate Event.click |> Event.expect DropFrom
                        , \_ -> left |> step DropFrom |> .address |> (\a -> ( a.q, a.from )) |> Expect.equal ( "in:skills archive", Nothing )
                        ]
                        ()
            , test "a skill a sync removed: its row goes, it is said, the next result is selected" <|
                \_ ->
                    let
                        gone =
                            shown |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Err (Http.ApiError { code = "not_found", message = "Not found." })))
                    in
                    Expect.all
                        [ \_ -> gone.address.pick |> Expect.equal (Just (Thread 7))
                        , \_ -> gone.pane |> Expect.equal Nothing
                        , \_ -> view gone |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 2)
                        , \_ -> view gone |> Query.hasNot [ id "av-desk-r-s-archiving-threads" ]
                        , \_ -> view gone |> Query.find [ id "av-desk-gone" ] |> Query.has [ text "archiving-threads", text " is no longer here: a sync took it away." ]
                        , \_ -> view gone |> Query.find [ id "av-desk-in-skills" ] |> Query.has [ text "1" ]
                        , \_ -> out (Key Enter) gone |> Expect.equal (OpenThread 7 (Just 70))

                        -- The next search says it no more.
                        , \_ -> gone |> step (SetKinds Threads) |> step (Got 2 (Ok three)) |> view |> Query.hasNot [ id "av-desk-gone" ]

                        -- Any other failure: said in the pane, the row kept.
                        , \_ -> shown |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Err Http.NetworkError)) |> view |> Query.findAll [ class "av-desk-hit" ] |> Query.count (Expect.equal 3)
                        ]
                        ()
            , test "a row of another sync than the text read: the skill is read again" <|
                \_ ->
                    let
                        paned =
                            shown |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Ok read))

                        synced =
                            { three | hits = [ SkillHit { archiving | commit = "1111111" }, threadHit 7, SkillHit using ] }
                    in
                    Expect.all
                        [ \_ -> paned |> step Again |> step (Got 2 (Ok synced)) |> .paneAsked |> Expect.equal (Just ( Skill "archiving-threads", Nothing ))
                        , \_ -> paned |> step Again |> step (Got 2 (Ok three)) |> .paneAsked |> Expect.equal Nothing
                        ]
                        ()
            , test "some words only, and a skill listed holds them all in its text: the note says no doc or thread does" <|
                \_ ->
                    Expect.all
                        [ \_ -> shown |> step Again |> step (Got 2 (Ok { three | matched = "any" })) |> view |> Query.find [ id "av-desk-any" ] |> Query.has [ text "No doc or thread has every word. These have some of them." ]
                        , \_ ->
                            shown
                                |> step Again
                                |> step (Got 2 (Ok { three | matched = "any", hits = [ SkillHit { archiving | every = False }, threadHit 7 ] }))
                                |> view
                                |> Query.find [ id "av-desk-any" ]
                                |> Query.has [ text "Nothing has" ]
                        ]
                        ()
            , test "under Skills the count says skills" <|
                \_ ->
                    Expect.all
                        [ \_ -> shown |> step (SetKinds Skills) |> step (Got 2 (Ok { three | hits = [ SkillHit archiving, SkillHit using ], count = 2 })) |> view |> Query.find [ id "av-desk-count" ] |> Query.has [ text "2 skills" ]
                        , \_ -> shown |> step (SetKinds Skills) |> step (Got 2 (Ok { three | hits = [ SkillHit archiving ], count = 1 })) |> view |> Query.find [ id "av-desk-count" ] |> Query.has [ text "1 skill" ]
                        ]
                        ()
            , test "no strip over a skill that is not there" <|
                \_ ->
                    Page.init Config.defaults (Route.Skill "archiving-threads")
                        |> Tuple.first
                        |> pageStep (Page.SkillsMsg (Skills.GotSkill "archiving-threads" (Err (Http.ApiError { code = "not_found", message = "Not found." }))))
                        |> Page.strip (Just "q=archive&skill=archiving-threads")
                        |> Tuple.first
                        |> pageStep (Page.GotFindResults "q=archive&skill=archiving-threads" (Ok three))
                        |> Page.view
                        |> Query.fromHtml
                        |> Expect.all [ Query.has [ id "av-skill-missing" ], Query.hasNot [ id "av-find" ] ]
            , test "a skill found not there is forgotten by the Desk: its row, its count and its text in the pane" <|
                \_ ->
                    let
                        paned =
                            shown |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Ok read))

                        forgot =
                            Desk.forget "archiving-threads" paned
                    in
                    Expect.all
                        [ \_ -> forgot.pane |> Expect.equal Nothing
                        , \_ -> Desk.selectedHit forgot |> Expect.equal Nothing
                        , \_ -> view forgot |> Query.hasNot [ id "av-desk-r-s-archiving-threads" ]
                        , \_ -> view forgot |> Query.find [ id "av-desk-gone" ] |> Query.has [ text "archiving-threads" ]
                        , \_ -> view forgot |> Query.find [ id "av-desk-in-skills" ] |> Query.has [ text "1" ]

                        -- Another skill's text in the pane is left there.
                        , \_ -> Desk.forget "using-aveline" paned |> .pane |> Expect.equal paned.pane
                        ]
                        ()
            , test "a phone's pane opening on a skill reads it again: it may have been synced away while hidden" <|
                \_ ->
                    shown
                        |> step (GotSkill ( Skill "archiving-threads", Nothing ) (Ok read))
                        |> step (Tapped (Skill "archiving-threads") Nothing True)
                        |> .paneAsked
                        |> Expect.equal (Just ( Skill "archiving-threads", Nothing ))
            , test "on the skill's own page the words found in its name are marked in the head" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            Html.div [] (Skills.nameParts [ "archiving", "archive" ] "archiving-threads")
                                |> Query.fromHtml
                                |> Expect.all
                                    [ Query.find [ class "av-found-mark" ] >> Query.has [ text "archiving" ]
                                    , Query.findAll [ class "av-found-mark" ] >> Query.count (Expect.equal 1)
                                    , Query.has [ text "-", text "threads" ]
                                    ]
                        , \_ -> Html.div [] (Skills.nameParts [] "archiving-threads") |> Query.fromHtml |> Query.hasNot [ class "av-found-mark" ]
                        ]
                        ()
            ]
        , describe "on the page"
            [ test "Enter: the skill's page, its address carrying the search; the strip under its head" <|
                \_ ->
                    let
                        desked =
                            Page.init Config.defaults (Route.Search "q=archive")
                                |> Tuple.first
                                |> pageStep (Page.DeskMsg (Got 1 (Ok three)))
                    in
                    Expect.all
                        [ \_ -> desked |> pageOut (Page.DeskMsg (Key Enter)) |> Expect.equal (Page.Go "/workspace/skills/archiving-threads?found=q%3Darchive%26skill%3Darchiving-threads")
                        , \_ ->
                            desked
                                |> pageStep (Page.DeskMsg (Key Enter))
                                |> .docFinding
                                |> Maybe.map (\f -> ( f.pick, f.q, f.words ))
                                |> Expect.equal (Just ( Skill "archiving-threads", "archive", [ "archived", "archive" ] ))
                        ]
                        ()
            , test "a reload: the strip is read from the address, its results asked for again; Result i of n, next, close" <|
                \_ ->
                    let
                        back =
                            "q=archive&skill=archiving-threads"

                        again =
                            landed back |> pageStep (Page.GotFindResults back (Ok three))

                        strip =
                            Page.view >> Query.fromHtml >> Query.find [ id "av-find" ]
                    in
                    Expect.all
                        [ \_ -> landed back |> .docFinding |> Maybe.map (\f -> ( f.pick, f.words, f.results )) |> Expect.equal (Just ( Skill "archiving-threads", [ "archive" ], [] ))
                        , \_ -> landed back |> strip |> Query.has [ text "archive", id "av-find-close" ]
                        , \_ -> again |> strip |> Query.has [ text "Result 1 of 3", text "next result" ]
                        , \_ -> again |> strip |> Query.find [ id "av-find-back" ] |> Query.has [ attribute (Html.Attributes.href "/workspace/search?q=archive&skill=archiving-threads") ]

                        -- The words as the search found them in the skill.
                        , \_ -> again |> .docFinding |> Maybe.map .words |> Expect.equal (Just [ "archived", "archive" ])

                        -- The strip is under the head, over what is read.
                        , \_ -> again |> Page.view |> Query.fromHtml |> Query.has [ id "av-skill-body", id "av-find" ]

                        -- The next result is the thread: there, with its strip.
                        , \_ -> again |> pageOut Page.FindNext |> Expect.equal (Page.Go "/workspace/t/7?found=q%3Darchive%26thread%3D7%26m%3D70")

                        -- The last result has no next.
                        , \_ ->
                            Page.init Config.defaults (Route.Skill "using-aveline")
                                |> Tuple.first
                                |> Page.strip (Just "q=archive&skill=using-aveline")
                                |> Tuple.first
                                |> pageStep (Page.GotFindResults "q=archive&skill=using-aveline" (Ok three))
                                |> (\m -> ( m.docFinding |> Maybe.map .results |> Maybe.map List.length, pageOut Page.FindNext m ))
                                |> Expect.equal ( Just 3, Page.NoOut )

                        -- Closed: no strip, and the address says so.
                        , \_ -> again |> pageOut Page.FindClose |> Expect.equal (Page.Replace "/workspace/skills/archiving-threads")
                        , \_ -> again |> pageStep Page.FindClose |> .docFinding |> Expect.equal Nothing

                        -- Another skill, or the list: no strip.
                        , \_ -> again |> Page.open (Route.Skill "using-aveline") |> Tuple.first |> .docFinding |> Expect.equal Nothing
                        , \_ -> again |> Page.open Route.Skills |> Tuple.first |> .docFinding |> Expect.equal Nothing

                        -- No search carried: no strip.
                        , \_ -> Page.init Config.defaults (Route.Skill "archiving-threads") |> Tuple.first |> Page.strip Nothing |> Tuple.first |> .docFinding |> Expect.equal Nothing
                        ]
                        ()
            , test "from a doc's strip, the next result may be a skill" <|
                \_ ->
                    let
                        back =
                            "q=archive&doc=how"

                        hits =
                            answer [ DocHit { slug = "how", title = "How", at = 1, matchedIn = [ "body" ], questions = [], snippets = [] }, SkillHit archiving ]
                    in
                    Page.init Config.defaults (Route.Docs (Route.DocPage "how"))
                        |> Tuple.first
                        |> Page.strip (Just back)
                        |> Tuple.first
                        |> pageStep (Page.GotFindResults back (Ok hits))
                        |> pageOut Page.FindNext
                        |> Expect.equal (Page.Go "/workspace/skills/archiving-threads?found=q%3Darchive%26skill%3Darchiving-threads")
            , test "the Skills page's magnifier goes to the Desk over the skills" <|
                \_ ->
                    Page.init Config.defaults Route.Skills
                        |> Tuple.first
                        |> Page.view
                        |> Query.fromHtml
                        |> Query.find [ id "av-skills-search" ]
                        |> Query.has [ attribute (Html.Attributes.href "/workspace/search?in=skills"), attribute (Html.Attributes.attribute "aria-label" "Search skills") ]
            ]
        ]
