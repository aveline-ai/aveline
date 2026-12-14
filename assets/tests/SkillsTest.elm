module SkillsTest exposing (suite)

{-| Skills (docs/api.md, "Skills"; docs/client.md, "Skills"): the wire as
the page reads it, the section's states (none yet, the list, a skill
open, a request pending, a skill gone), what Sync does, what the lobby's
`skills` activity does, and that a skill's words are drawn as text.
-}

import Expect
import Html
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector exposing (attribute, class, id, tag, text)
import Workspace.Config as Config
import Workspace.Http as Api
import Workspace.Page as Page
import Workspace.Route as Route
import Workspace.Skills as Skills exposing (Load(..), Open(..))


minute : Int
minute =
    60000


{-| The clock the views are drawn at.
-}
now : Int
now =
    100 * minute


syncJson : String
syncJson =
    """{"id":7,"commit":"3f2a9c1d5e7b8a6c4d2e0f1a3b5c7d9e1f2a4b6c","at_ms":0,"added":2,"changed":1,"removed":0,"unchanged":3,
        "by":{"kind":"agent","name":"Agent","agent_key_id":4,"agent_kind":"deployer","minted_by":{"id":"u-ann","name":"ann"},"for":null},
        "requested":{"by":{"id":"u-bo","name":"bo"},"role":"member","at_ms":0}}"""


listingJson : String -> String
listingJson pending =
    """{"ok":true,"skills":[
        {"name":"release-notes","description":null,"sha256":"bb","bytes":90,"file_count":0,"synced":{"id":7,"commit":"3f2a9c1d5e7b","at_ms":0}},
        {"name":"db-migrations","description":"Write a migration.","sha256":"aa","bytes":1840,"file_count":2,"synced":{"id":7,"commit":"3f2a9c1d5e7b","at_ms":0}}
      ],"last_sync":""" ++ syncJson ++ ""","pending":""" ++ pending ++ "}"


skillJson : String
skillJson =
    """{"name":"db-migrations","sha256":"aa","bytes":1840,
        "text":"---\\nname: db-migrations\\ndescription: Write a migration.\\n---\\n\\n# Database migrations\\n\\nRun `mix ecto.migrate`.\\n\\n```sql\\nSELECT 1;\\n```\\n\\n<script>alert(1)</script> and [the runbook](https://example.com/run)\\n",
        "body_line":5,"frontmatter":{"name":"db-migrations","description":"Write a migration."},
        "files":[{"path":"checklist.md","size":1840},{"path":"examples/add_column.exs","size":612}],
        "sync":""" ++ syncJson ++ "}"


decoded : D.Decoder a -> String -> a
decoded decoder json =
    case D.decodeString decoder json of
        Ok value ->
            value

        Err e ->
            Debug.todo (D.errorToString e)


listing : String -> Skills.Listing
listing pending =
    decoded Skills.listingDecoder (listingJson pending)


skill : Skills.Skill
skill =
    decoded Skills.skillDecoder skillJson


refusal : String -> String -> Api.Error
refusal code message =
    case Api.parseBody (D.succeed ()) ("""{"ok":false,"error":{"code":\"""" ++ code ++ """","message":\"""" ++ message ++ """"}}""") of
        Err e ->
            e

        Ok _ ->
            Debug.todo "a refusal"


{-| The section with its list read, a skill picked or none.
-}
loaded : Maybe String -> String -> Skills.Model
loaded picked pending =
    Skills.init Config.defaults picked
        |> Tuple.first
        |> Skills.update (Skills.GotList (Ok (listing pending)))
        |> Tuple.first


opened : Skills.Model
opened =
    loaded (Just "db-migrations") "null"
        |> Skills.update (Skills.GotSkill "db-migrations" (Ok skill))
        |> Tuple.first


ctx : { now : Int, pageBase : String }
ctx =
    { now = now, pageBase = "/w/acme" }


rail : Skills.Model -> Query.Single Skills.Msg
rail model =
    Skills.railView ctx model |> Html.div [] |> Query.fromHtml


content : Skills.Model -> Query.Single Skills.Msg
content model =
    Skills.contentView ctx model |> Html.div [] |> Query.fromHtml


pendingAt : Int -> String
pendingAt at =
    """{"by":{"id":"u-bo","name":"bo"},"role":"member","at_ms":""" ++ String.fromInt at ++ "}"


activity : String -> E.Value
activity event =
    E.object [ ( "type", E.string "activity" ), ( "payload", E.object [ ( "kind", E.string "skills" ), ( "event", E.string event ) ] ) ]


suite : Test
suite =
    describe "Skills"
        [ describe "its addresses"
            [ test "<base>/skills and <base>/skills/<name>, both ways" <|
                \_ ->
                    Expect.all
                        [ \_ -> Route.fromPath "/w/acme" "/w/acme/skills" |> Expect.equal (Just Route.Skills)
                        , \_ -> Route.fromPath "/w/acme" "/w/acme/skills/db-migrations" |> Expect.equal (Just (Route.Skill "db-migrations"))
                        , \_ -> Route.toPath "/w/acme" Route.Skills |> Expect.equal "/w/acme/skills"
                        , \_ -> Route.toPath "/w/acme" (Route.Skill "db-migrations") |> Expect.equal "/w/acme/skills/db-migrations"
                        ]
                        ()
            , test "a name is the server's: lowercase letters, digits and hyphens, a letter or a digit first, 64 at most" <|
                \_ ->
                    [ "a", "9lives", "db-migrations", String.repeat 64 "a", "", "-x", "Db", "a_b", "a.b", "a b", String.repeat 65 "a", "é" ]
                        |> List.map (Route.skillName >> (/=) Nothing)
                        |> Expect.equal [ True, True, True, True, False, False, False, False, False, False, False, False ]
            ]
        , describe "the wire"
            [ test "the list: the skills by name, each with its description (or none), the last sync, no pending request" <|
                \_ ->
                    listing "null"
                        |> Expect.all
                            [ .skills >> List.map (\s -> ( s.name, s.description, s.fileCount )) >> Expect.equal [ ( "db-migrations", Just "Write a migration.", 2 ), ( "release-notes", Nothing, 0 ) ]
                            , .lastSync >> Maybe.map (\s -> ( s.commit, s.at, s.mintedBy )) >> Expect.equal (Just ( "3f2a9c1d5e7b8a6c4d2e0f1a3b5c7d9e1f2a4b6c", 0, Just "ann" ))
                            , .lastSync >> Maybe.andThen .requested >> Expect.equal (Just { by = Just "bo", role = "member", at = 0 })
                            , .lastSync >> Maybe.map (.by >> .kind) >> Expect.equal (Just "deployer")
                            , .pending >> Expect.equal Nothing
                            ]
            , test "a workspace never synced: no skills, no last sync" <|
                \_ ->
                    D.decodeString Skills.listingDecoder """{"ok":true,"skills":[],"last_sync":null,"pending":null}"""
                        |> Expect.equal (Ok { skills = [], lastSync = Nothing, pending = Nothing })
            , test "a pending request: who asked, their role then, when; the asker since gone is nobody" <|
                \_ ->
                    [ """{"by":{"id":"u-bo","name":"bo"},"role":"owner","at_ms":12}""", """{"by":null,"role":"member","at_ms":12}""" ]
                        |> List.map (D.decodeString Skills.requestDecoder)
                        |> Expect.equal [ Ok { by = Just "bo", role = "owner", at = 12 }, Ok { by = Nothing, role = "member", at = 12 } ]
            , test "one skill: its text as sent, where its Markdown starts, its description, its files, its sync" <|
                \_ ->
                    skill
                        |> Expect.all
                            [ .name >> Expect.equal "db-migrations"
                            , .bodyLine >> Expect.equal 5
                            , .description >> Expect.equal (Just "Write a migration.")
                            , .files >> Expect.equal [ { path = "checklist.md", size = 1840 }, { path = "examples/add_column.exs", size = 612 } ]
                            , .sync >> Maybe.map .id >> Expect.equal (Just 7)
                            , .text >> String.startsWith "---\nname: db-migrations" >> Expect.equal True
                            ]
            , test "a skill with no frontmatter and no files is still a skill" <|
                \_ ->
                    D.decodeString Skills.skillDecoder """{"name":"scratch","sha256":"cc","bytes":5,"text":"Notes","body_line":1,"frontmatter":{"name":null,"description":null},"files":[],"sync":null}"""
                        |> Result.map (\s -> ( s.description, s.files, s.sync ))
                        |> Expect.equal (Ok ( Nothing, [], Nothing ))
            ]
        , describe "the Markdown starts after the frontmatter"
            [ test "from body_line on, whatever ends the lines" <|
                \_ ->
                    [ "---\nname: x\n---\n# T\nwords", "---\u{000D}\nname: x\u{000D}\n---\u{000D}\n# T\u{000D}\nwords", "---\u{000D}name: x\u{000D}---\u{000D}# T\u{000D}words" ]
                        |> List.map (\t -> Skills.body { skill | text = t, bodyLine = 4 })
                        |> Expect.equal [ "# T\nwords", "# T\nwords", "# T\nwords" ]
            , test "no frontmatter: the whole text, a leading byte-order mark dropped" <|
                \_ -> Skills.body { skill | text = "\u{FEFF}# T\nwords", bodyLine = 1 } |> Expect.equal "# T\nwords"
            , test "a line past the text's end is no text, never a crash" <|
                \_ -> Skills.body { skill | text = "one\ntwo", bodyLine = 9 } |> Expect.equal ""
            ]
        , describe "words"
            [ test "a size, as a person reads one" <|
                \_ ->
                    List.map Skills.size [ 0, 1, 812, 1024, 1433, 37000, 262144, 2202009 ]
                        |> Expect.equal [ "0 bytes", "1 byte", "812 bytes", "1.0 KB", "1.4 KB", "36 KB", "256 KB", "2.1 MB" ]
            , test "the foot: how many, when, from which commit (its first seven)" <|
                \_ ->
                    [ Skills.footLine (125 * minute) (listing "null")
                    , Skills.footLine now { skills = List.take 1 (listing "null").skills, lastSync = (listing "null").lastSync, pending = Nothing }
                    , Skills.footLine now { skills = [], lastSync = (listing "null").lastSync, pending = Nothing }
                    , Skills.footLine now { skills = [], lastSync = Nothing, pending = Nothing }
                    ]
                        |> Expect.equal [ "2 skills, synced 2 h ago from 3f2a9c1", "1 skill, synced 1 h ago from 3f2a9c1", "No skills, synced 1 h ago from 3f2a9c1", "No skills, never synced" ]
            , test "a skill's quiet line names the commit, when, and the agent by the workspace's name for it" <|
                \_ ->
                    (listing "null").lastSync
                        |> Maybe.map (Skills.syncedLine Config.defaults (125 * minute))
                        |> Expect.equal (Just "Synced from 3f2a9c1, 2 h ago, by the deployer")
            , test "a pending request in words: waiting while it is fresh, no answer yet once it may be asked again" <|
                \_ ->
                    [ Skills.pendingWords Config.defaults (2 * minute) { by = Just "bo", role = "member", at = 0 }
                    , Skills.pendingWords Config.defaults 0 { by = Nothing, role = "member", at = 0 }
                    , Skills.pendingWords Config.defaults (Skills.freshFor - 1) { by = Just "bo", role = "member", at = 0 }
                    , Skills.pendingWords Config.defaults Skills.freshFor { by = Just "bo", role = "member", at = 0 }
                    ]
                        |> Expect.equal
                            [ "Asked 2 min ago by bo: waiting for the deployer"
                            , "Asked just now: waiting for the deployer"
                            , "Asked 9 min ago by bo: waiting for the deployer"
                            , "Asked 10 min ago by bo: no answer yet"
                            ]
            ]
        , describe "no skills yet"
            [ test "the content says what skills are and how they get here; the rail says there are none, and Sync is there" <|
                \_ ->
                    let
                        empty =
                            Skills.init Config.defaults Nothing
                                |> Tuple.first
                                |> Skills.update (Skills.GotList (Ok { skills = [], lastSync = Nothing, pending = Nothing }))
                                |> Tuple.first
                    in
                    Expect.all
                        [ \_ -> content empty |> Query.find [ id "av-skills-empty" ] |> Query.has [ text "No skills yet.", text ".claude/skills/<name>/SKILL.md", text "Sync asks it to." ]
                        , \_ -> rail empty |> Query.has [ id "av-skills-none", id "av-skills-sync" ]
                        , \_ -> rail empty |> Query.find [ id "av-skills-none" ] |> Query.has [ class "av-skills-how" ]
                        , \_ -> rail empty |> Query.find [ id "av-skills-sync" ] |> Query.has [ class "av-btn-secondary" ]
                        , \_ -> rail empty |> Query.find [ id "av-skills-foot" ] |> Query.has [ text "No skills, never synced" ]
                        , \_ -> rail empty |> Query.findAll [ attribute (Html.Attributes.attribute "data-rail-row" "") ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "while the list is on its way: held places, Sync not yet pressable, an empty foot of the same box" <|
                \_ ->
                    Skills.init Config.defaults Nothing
                        |> Tuple.first
                        |> rail
                        |> Expect.all
                            [ Query.findAll [ class "av-skel" ] >> Query.count (Expect.equal 4)
                            , Query.find [ id "av-skills-sync" ] >> Query.has [ attribute (Html.Attributes.disabled True) ]
                            , Query.has [ id "av-skills-foot" ]
                            ]
            , test "a list the server refuses is said in the rail" <|
                \_ ->
                    Skills.init Config.defaults Nothing
                        |> Tuple.first
                        |> Skills.update (Skills.GotList (Err (refusal "rate_limited" "Slow down.")))
                        |> Tuple.first
                        |> rail
                        |> Query.find [ id "av-skills-failed" ]
                        |> Query.has [ text "Slow down." ]
            ]
        , describe "the list"
            [ test "the rail: each skill its name and what it is for, by name, links the arrows move between; the foot" <|
                \_ ->
                    rail (loaded Nothing "null")
                        |> Expect.all
                            [ Query.findAll [ attribute (Html.Attributes.attribute "data-rail-row" "") ] >> Query.count (Expect.equal 2)
                            , Query.findAll [ attribute (Html.Attributes.attribute "data-rail-row" "") ] >> Query.first >> Query.has [ id "av-skill-row-db-migrations", text "db-migrations", text "Write a migration.", attribute (Html.Attributes.href "/w/acme/skills/db-migrations") ]
                            , Query.find [ id "av-skill-row-release-notes" ] >> Query.has [ text "No description" ]
                            , Query.find [ id "av-skills-foot" ] >> Query.has [ text "2 skills, synced 1 h ago from 3f2a9c1" ]
                            , Query.findAll [ class "is-selected" ] >> Query.count (Expect.equal 0)
                            ]
            , test "nothing picked: the content says to pick one" <|
                \_ -> content (loaded Nothing "null") |> Query.has [ id "av-skills-pick", text "Pick a skill to read it." ]
            , test "the head: Sync, a reserved line with nothing said" <|
                \_ ->
                    rail (loaded Nothing "null")
                        |> Expect.all
                            [ Query.find [ id "av-skills-sync" ] >> Query.has [ text "Sync", attribute (Html.Attributes.disabled False) ]
                            , Query.find [ class "av-skills-said" ] >> Query.children [] >> Query.count (Expect.equal 0)
                            , Query.findAll [ id "av-skills-pending" ] >> Query.count (Expect.equal 0)
                            ]
            ]
        , describe "a skill open"
            [ test "its row is lit; its head says its name and the sync that wrote it" <|
                \_ ->
                    Expect.all
                        [ \_ -> rail opened |> Query.find [ id "av-skill-row-db-migrations" ] |> Query.has [ class "is-selected" ]
                        , \_ -> content opened |> Query.find [ id "av-skill-name" ] |> Query.has [ text "db-migrations" ]
                        , \_ -> content opened |> Query.find [ id "av-skill-synced" ] |> Query.has [ text "Synced from 3f2a9c1, 1 h ago, by the deployer" ]
                        , \_ -> content opened |> Query.find [ class "av-head" ] |> Query.find [ id "av-skill-back" ] |> Query.has [ attribute (Html.Attributes.href "/w/acme/skills") ]
                        ]
                        ()
            , test "its Markdown is drawn (a heading, inline code, a code block), its frontmatter is not, its description leads" <|
                \_ ->
                    content opened
                        |> Expect.all
                            [ Query.find [ id "av-skill-body" ] >> Query.find [ tag "h2" ] >> Query.has [ text "Database migrations" ]
                            , Query.find [ id "av-skill-body" ] >> Query.find [ class "av-md-code" ] >> Query.has [ text "mix ecto.migrate" ]
                            , Query.find [ id "av-skill-body" ] >> Query.find [ tag "pre" ] >> Query.has [ text "SELECT 1;" ]
                            , Query.find [ id "av-skill-body" ] >> Query.hasNot [ text "name: db-migrations" ]
                            , Query.find [ id "av-skill-body" ] >> Query.hasNot [ text "---" ]
                            , Query.find [ id "av-skill-lead" ] >> Query.has [ text "Write a migration." ]
                            ]
            , test "its words are text: raw HTML stays characters, and a link is its words and its address, never an anchor" <|
                \_ ->
                    content opened
                        |> Query.find [ id "av-skill-body" ]
                        |> Expect.all
                            [ Query.has [ text "<script>alert(1)</script> and the runbook (https://example.com/run)" ]
                            , Query.findAll [ tag "script" ] >> Query.count (Expect.equal 0)
                            , Query.findAll [ tag "a" ] >> Query.count (Expect.equal 0)
                            ]
            , test "its other files: paths and sizes, said to live in the repository" <|
                \_ ->
                    content opened
                        |> Query.find [ id "av-skill-files" ]
                        |> Expect.all
                            [ Query.has [ text "Other files in this skill", text "checklist.md", text "1.8 KB", text "examples/add_column.exs", text "612 bytes" ]
                            , Query.has [ text "These live in the repository beside SKILL.md, under .claude/skills/db-migrations/. Only their names and sizes are kept here: read them in the repository." ]
                            , Query.findAll [ tag "a" ] >> Query.count (Expect.equal 0)
                            ]
            , test "a skill with no other files has no such list" <|
                \_ ->
                    loaded (Just "db-migrations") "null"
                        |> Skills.update (Skills.GotSkill "db-migrations" (Ok { skill | files = [] }))
                        |> Tuple.first
                        |> content
                        |> Query.findAll [ id "av-skill-files" ]
                        |> Query.count (Expect.equal 0)
            , test "its record: the whole commit, the agent as an AGENT, who made its key, who asked" <|
                \_ ->
                    content opened
                        |> Query.find [ id "av-skill-record" ]
                        |> Query.has [ text "3f2a9c1d5e7b8a6c4d2e0f1a3b5c7d9e1f2a4b6c", text "the deployer", text "AGENT", text " (its key made by ann)", text ", asked for by bo, member then" ]
            , test "while it is on its way: its name in the head, held places" <|
                \_ ->
                    loaded (Just "db-migrations") "null"
                        |> content
                        |> Expect.all [ Query.find [ id "av-skill-name" ] >> Query.has [ text "db-migrations" ], Query.findAll [ class "av-skel" ] >> Query.count (Expect.equal 2) ]
            , test "an answer for a skill the reader has since left changes nothing" <|
                \_ ->
                    loaded (Just "release-notes") "null"
                        |> Skills.update (Skills.GotSkill "db-migrations" (Ok skill))
                        |> Tuple.first
                        |> .skill
                        |> Expect.equal Waiting
            , test "picking another reads it; the same one again reads nothing and keeps what is drawn" <|
                \_ ->
                    Expect.all
                        [ \_ -> Skills.show (Just "release-notes") opened |> Tuple.first |> (\m -> ( m.picked, m.skill )) |> Expect.equal ( Just "release-notes", Waiting )
                        , \_ -> Skills.show (Just "db-migrations") opened |> Expect.equal ( opened, Cmd.none )
                        , \_ -> Skills.show Nothing opened |> Tuple.first |> (\m -> ( m.picked, m.skill )) |> Expect.equal ( Nothing, NonePicked )
                        ]
                        ()
            ]
        , describe "a skill that is not there"
            [ test "a name that names none: the section's own not-found, the rail still there" <|
                \_ ->
                    let
                        missing =
                            loaded (Just "nope") "null"
                                |> Skills.update (Skills.GotSkill "nope" (Err (refusal "not_found" "Not found.")))
                                |> Tuple.first
                    in
                    Expect.all
                        [ \_ -> content missing |> Query.find [ id "av-skill-missing" ] |> Query.has [ text "No skill of that name here.", text "nope" ]
                        , \_ -> content missing |> Query.find [ id "av-skill-missing-back" ] |> Query.has [ attribute (Html.Attributes.href "/w/acme/skills") ]
                        , \_ -> content missing |> Query.findAll [ id "av-skill-body" ] |> Query.count (Expect.equal 0)
                        , \_ -> rail missing |> Query.findAll [ attribute (Html.Attributes.attribute "data-rail-row" "") ] |> Query.count (Expect.equal 2)
                        ]
                        ()
            , test "removed by a sync while it was open: the same, never a crash" <|
                \_ ->
                    opened
                        |> Skills.update (Skills.GotList (Ok { skills = [], lastSync = (listing "null").lastSync, pending = Nothing }))
                        |> Tuple.first
                        |> Skills.update (Skills.GotSkill "db-migrations" (Err (refusal "not_found" "Not found.")))
                        |> Tuple.first
                        |> Expect.all
                            [ .skill >> Expect.equal Missing
                            , content >> Query.has [ id "av-skill-missing" ]
                            , rail >> Query.has [ id "av-skills-none" ]
                            ]
            , test "a reading again that fails for another reason keeps what is on the page" <|
                \_ ->
                    opened
                        |> Skills.update (Skills.GotSkill "db-migrations" (Err Api.NetworkError))
                        |> Tuple.first
                        |> Skills.update (Skills.GotList (Err Api.NetworkError))
                        |> Tuple.first
                        |> Expect.equal opened
            , test "a first read the server refuses is said, in its words" <|
                \_ ->
                    loaded (Just "db-migrations") "null"
                        |> Skills.update (Skills.GotSkill "db-migrations" (Err (refusal "rate_limited" "Slow down.")))
                        |> Tuple.first
                        |> content
                        |> Query.find [ id "av-skill-error" ]
                        |> Query.has [ text "Slow down." ]
            ]
        , describe "Sync"
            [ test "pressing it asks, once: the button waits for the answer" <|
                \_ ->
                    let
                        ( asking, cmd ) =
                            Skills.update Skills.PressedSync (loaded Nothing "null")
                    in
                    Expect.all
                        [ \_ -> rail (loaded Nothing "null") |> Query.find [ id "av-skills-sync" ] |> Event.simulate Event.click |> Event.expect Skills.PressedSync
                        , \_ -> asking.asking |> Expect.equal True
                        , \_ -> cmd |> Expect.notEqual Cmd.none
                        , \_ -> rail asking |> Query.find [ id "av-skills-sync" ] |> Query.has [ attribute (Html.Attributes.disabled True) ]
                        , \_ -> Skills.update Skills.PressedSync asking |> Expect.equal ( asking, Cmd.none )
                        ]
                        ()
            , test "answered: who asked and when take the button's place, in the same head" <|
                \_ ->
                    loaded Nothing "null"
                        |> Skills.update Skills.PressedSync
                        |> Tuple.first
                        |> Skills.update (Skills.Asked (Ok { by = Just "bo", role = "member", at = now - 2 * minute }))
                        |> Tuple.first
                        |> rail
                        |> Expect.all
                            [ Query.find [ class "av-col-head" ] >> Query.find [ id "av-skills-pending" ] >> Query.has [ text "Asked 2 min ago by bo: waiting for the deployer" ]
                            , Query.findAll [ id "av-skills-sync" ] >> Query.count (Expect.equal 0)
                            ]
            , test "a request the list carries (someone else's) shows the same, to an owner and a member alike" <|
                \_ ->
                    rail (loaded Nothing (pendingAt (now - minute)))
                        |> Expect.all
                            [ Query.find [ id "av-skills-pending" ] >> Query.has [ text "Asked 1 min ago by bo: waiting for the deployer" ]
                            , Query.findAll [ id "av-skills-sync" ] >> Query.count (Expect.equal 0)
                            ]
            , test "a request ten minutes old may be asked again: the button is back beside the words" <|
                \_ ->
                    rail (loaded Nothing (pendingAt (now - 10 * minute)))
                        |> Expect.all
                            [ Query.find [ id "av-skills-pending" ] >> Query.has [ text "Asked 10 min ago by bo: no answer yet" ]
                            , Query.has [ id "av-skills-sync" ]
                            ]
            , test "a refusal (too many asks) is said in the head's line, in the server's words, and Sync can be pressed again" <|
                \_ ->
                    loaded Nothing "null"
                        |> Skills.update Skills.PressedSync
                        |> Tuple.first
                        |> Skills.update (Skills.Asked (Err (refusal "rate_limited" "That's a lot at once. Try again in a minute.")))
                        |> Tuple.first
                        |> rail
                        |> Expect.all
                            [ Query.find [ class "av-col-head" ] >> Query.find [ id "av-skills-refused" ] >> Query.has [ text "That's a lot at once. Try again in a minute.", attribute (Html.Attributes.attribute "role" "alert") ]
                            , Query.find [ id "av-skills-sync" ] >> Query.has [ attribute (Html.Attributes.disabled False) ]
                            ]
            , test "pressing again clears what was said" <|
                \_ ->
                    loaded Nothing "null"
                        |> Skills.update (Skills.Asked (Err Api.NetworkError))
                        |> Tuple.first
                        |> Skills.update Skills.PressedSync
                        |> Tuple.first
                        |> .refusal
                        |> Expect.equal Nothing
            , test "a sync landing clears the pending request: the list read again carries none" <|
                \_ ->
                    loaded Nothing (pendingAt (now - minute))
                        |> Skills.update (Skills.GotList (Ok (listing "null")))
                        |> Tuple.first
                        |> rail
                        |> Expect.all [ Query.findAll [ id "av-skills-pending" ] >> Query.count (Expect.equal 0), Query.has [ id "av-skills-sync" ] ]
            ]
        , describe "live (the lobby's skills activity)"
            [ test "synced: the list and the open skill are read again, what is drawn kept meanwhile" <|
                \_ ->
                    Skills.heard "synced" opened
                        |> Expect.all [ Tuple.first >> Expect.equal opened, Tuple.second >> Expect.notEqual Cmd.none ]
            , test "requested: read again too" <|
                \_ -> Skills.heard "requested" opened |> Tuple.second |> Expect.notEqual Cmd.none
            , test "the page hears it only while Skills is open, and never as a thread's line" <|
                \_ ->
                    let
                        onSkills =
                            Page.init Config.defaults (Route.Skill "db-migrations") |> Tuple.first

                        onChat =
                            Page.init Config.defaults Route.Inbox |> Tuple.first
                    in
                    Expect.all
                        [ \_ -> Page.update (Page.Incoming (activity "synced")) onSkills |> (\( m, cmd, out ) -> ( m == onSkills, cmd /= Cmd.none, out )) |> Expect.equal ( True, True, Page.NoOut )
                        , \_ -> Page.update (Page.Incoming (activity "requested")) onSkills |> (\( _, cmd, _ ) -> cmd) |> Expect.notEqual Cmd.none
                        , \_ -> Page.update (Page.Incoming (activity "synced")) onChat |> Expect.equal ( onChat, Cmd.none, Page.NoOut )
                        ]
                        ()
            ]
        , describe "on the page (the shared frame)"
            [ test "Skills draws its rail and its content through the page's one frame" <|
                \_ ->
                    Page.init Config.defaults Route.Skills
                        |> Tuple.first
                        |> Page.update (Page.SkillsMsg (Skills.GotList (Ok (listing "null"))))
                        |> (\( m, _, _ ) -> Page.view m)
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ class "av-list" ] >> Query.has [ id "av-skill-row-db-migrations", id "av-skills-sync", attribute (Html.Attributes.attribute "aria-label" "Skills") ]
                            , Query.find [ class "av-pane" ] >> Query.has [ id "av-skills-pick" ]
                            , Query.hasNot [ class "is-open" ]
                            ]
            , test "a skill picked opens the content (a phone shows it in the list's place) and names the page" <|
                \_ ->
                    let
                        page =
                            Page.init Config.defaults (Route.Skill "db-migrations")
                                |> Tuple.first
                                |> Page.update (Page.SkillsMsg (Skills.GotSkill "db-migrations" (Ok skill)))
                                |> (\( m, _, _ ) -> m)
                    in
                    Expect.all
                        [ \_ -> Page.view page |> Query.fromHtml |> Query.has [ class "is-open", id "av-skill-body" ]
                        , \_ -> Page.title page |> Expect.equal "db-migrations"
                        , \_ -> Page.init Config.defaults Route.Skills |> Tuple.first |> Page.title |> Expect.equal "Skills"
                        ]
                        ()
            , test "leaving for another section drops it; coming back reads it afresh" <|
                \_ ->
                    Page.init Config.defaults Route.Skills
                        |> Tuple.first
                        |> Page.open Route.Inbox
                        |> Tuple.first
                        |> Page.view
                        |> Query.fromHtml
                        |> Query.findAll [ id "av-skills" ]
                        |> Query.count (Expect.equal 0)
            ]
        ]
